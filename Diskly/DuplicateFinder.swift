//
//  DuplicateFinder.swift
//  Diskly
//
//  Finds byte-identical files (size + content hash) and visually similar photos
//  (Vision feature prints). Nothing is ever deleted here — the UI only flags
//  which copy to keep and which ones look redundant.
//

import Foundation
import CryptoKit
import Vision
import ImageIO
import CoreGraphics
import AppKit

// MARK: - Models

nonisolated enum DuplicateKind: String, Sendable {
    case identical
    case photos

    var title: String {
        switch self {
        case .identical: "Identical files"
        case .photos: "Similar photos"
        }
    }
}

nonisolated struct DuplicateFile: Identifiable, Sendable {
    let item: StorageItem
    let isKeep: Bool
    let reason: String
    var id: String { item.id }
}

nonisolated struct DuplicateGroup: Identifiable, Sendable {
    let id: String
    let kind: DuplicateKind
    let title: String
    let files: [DuplicateFile]
    let totalSize: Int64
    let reclaimable: Int64
    let similarity: Double?

    var keep: DuplicateFile? { files.first(where: \.isKeep) }
    var duplicates: [DuplicateFile] { files.filter { !$0.isKeep } }
}

// MARK: - Engine

nonisolated enum DuplicateEngine {

    typealias Progress = @Sendable (Double, String) -> Void

    private static let quickChunk: Int64 = 262_144          // 256 KB
    private static let fullChunk = 1_048_576                // 1 MB
    private static let photoExtensions: Set<String> = [
        "jpg", "jpeg", "png", "heic", "heif", "tiff", "tif", "gif", "bmp", "webp"
    ]

    // MARK: Exact duplicates

    static func findExactDuplicates(in items: [StorageItem],
                                    minimumSize: Int64 = 32 * 1024,
                                    onProgress: Progress? = nil) -> [DuplicateGroup] {
        onProgress?(0, "Comparing file sizes…")

        var bySize: [Int64: [StorageItem]] = [:]
        var seen = Set<String>()
        for item in items {
            if Task.isCancelled { return [] }
            guard item.size >= minimumSize, item.fileKind != .applications else { continue }
            guard seen.insert(item.url.path).inserted else { continue }
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: item.url.path, isDirectory: &isDirectory),
                  !isDirectory.boolValue else { continue }
            bySize[item.size, default: []].append(item)
        }

        let candidates = bySize.values.filter { $0.count > 1 }.flatMap { $0 }
        guard candidates.count >= 2 else {
            onProgress?(1, "No duplicate files found")
            return []
        }

        onProgress?(0.08, "Reading \(candidates.count) candidates…")

        // Cheap fingerprint: size + first/last 256 KB. Only matching fingerprints
        // are worth a full SHA-256 pass.
        var quickBuckets: [String: [StorageItem]] = [:]
        for (index, item) in candidates.enumerated() {
            if Task.isCancelled { return [] }
            if let signature = quickSignature(item) {
                quickBuckets[signature, default: []].append(item)
            }
            if index % 6 == 0 {
                let fraction = 0.08 + 0.52 * Double(index) / Double(candidates.count)
                onProgress?(fraction, "Checking candidate \(index + 1) of \(candidates.count)…")
            }
        }

        let likely = quickBuckets.values.filter { $0.count > 1 }.flatMap { $0 }
        guard likely.count >= 2 else {
            onProgress?(1, "No duplicate files found")
            return []
        }

        onProgress?(0.62, "Verifying \(likely.count) matching files…")

        var byHash: [String: [StorageItem]] = [:]
        for (index, item) in likely.enumerated() {
            if Task.isCancelled { return [] }
            if let hash = fullHash(item.url) {
                byHash[hash, default: []].append(item)
            }
            if index % 4 == 0 {
                let fraction = 0.62 + 0.34 * Double(index) / Double(likely.count)
                onProgress?(fraction, "Verifying file \(index + 1) of \(likely.count)…")
            }
        }

        var groups: [DuplicateGroup] = []
        for (hash, files) in byHash where files.count > 1 {
            let ordered = orderForKeep(files)
            let keep = ordered[0]
            let total = ordered.reduce(Int64(0)) { $0 + $1.size }
            let flagged = ordered.map { item in
                DuplicateFile(item: item,
                              isKeep: item.id == keep.id,
                              reason: keepReason(for: item, chosen: keep))
            }
            groups.append(DuplicateGroup(id: "exact:\(hash)",
                                         kind: .identical,
                                         title: keep.name,
                                         files: flagged,
                                         totalSize: total,
                                         reclaimable: total - keep.size,
                                         similarity: nil))
        }

        groups.sort { $0.reclaimable > $1.reclaimable }
        onProgress?(1, groups.isEmpty ? "No duplicate files found"
                                      : "Found \(groups.count) duplicate group\(groups.count == 1 ? "" : "s")")
        return groups
    }

    // MARK: Similar photos

    static func findSimilarPhotos(in items: [StorageItem],
                                  maxImages: Int = 320,
                                  threshold: Float = 0.15,
                                  onProgress: Progress? = nil) -> [DuplicateGroup] {
        onProgress?(0, "Collecting photos…")

        var seen = Set<String>()
        var candidates: [StorageItem] = []
        for item in items {
            guard isPhoto(item.url), item.size >= 24_000 else { continue }
            guard seen.insert(item.url.path).inserted else { continue }
            candidates.append(item)
        }
        candidates.sort { $0.size > $1.size }
        if candidates.count > maxImages { candidates.removeLast(candidates.count - maxImages) }

        guard candidates.count >= 2 else {
            onProgress?(1, "Not enough photos to compare")
            return []
        }

        onProgress?(0.02, "Reading \(candidates.count) photos…")

        let prints = Locked<[PhotoPrint?]>(Array(repeating: nil, count: candidates.count))
        let completed = Locked(0)

        DispatchQueue.concurrentPerform(iterations: candidates.count) { index in
            if Task.isCancelled { return }
            if let print = featurePrint(for: candidates[index]) {
                prints.mutate { $0[index] = print }
            }
            var done = 0
            completed.mutate { $0 += 1; done = $0 }
            if done % 4 == 0 {
                let fraction = 0.02 + 0.68 * Double(done) / Double(candidates.count)
                onProgress?(fraction, "Reading photo \(done) of \(candidates.count)…")
            }
        }

        let valid = prints.read().compactMap { $0 }
        guard valid.count >= 2 else {
            onProgress?(1, "Couldn't read enough photos")
            return []
        }

        onProgress?(0.72, "Comparing \(valid.count) photos…")

        var parent = Array(0..<valid.count)
        func find(_ value: Int) -> Int {
            var value = value
            while parent[value] != value {
                parent[value] = parent[parent[value]]
                value = parent[value]
            }
            return value
        }
        func union(_ a: Int, _ b: Int) {
            let ra = find(a), rb = find(b)
            if ra != rb { parent[rb] = ra }
        }

        for i in 0..<valid.count {
            if Task.isCancelled { return [] }
            for j in (i + 1)..<valid.count {
                var distance: Float = 0
                do {
                    try valid[i].observation.computeDistance(&distance, to: valid[j].observation)
                } catch {
                    continue
                }
                if distance <= threshold { union(i, j) }
            }
            if i % 16 == 0 {
                let fraction = 0.72 + 0.26 * Double(i) / Double(valid.count)
                onProgress?(fraction, "Comparing photo \(i + 1) of \(valid.count)…")
            }
        }

        var components: [Int: [Int]] = [:]
        for index in valid.indices {
            components[find(index), default: []].append(index)
        }

        var groups: [DuplicateGroup] = []
        for indices in components.values where indices.count > 1 {
            let members = indices.map { valid[$0] }
            let keep = members.max { a, b in
                if a.pixelCount != b.pixelCount { return a.pixelCount < b.pixelCount }
                if a.item.size != b.item.size { return a.item.size < b.item.size }
                return a.item.modifiedSort > b.item.modifiedSort
            } ?? members[0]

            var total: Int64 = 0
            var distances: [Float] = []
            for i in members.indices {
                total += members[i].item.size
                for j in members.indices where j > i {
                    var distance: Float = 0
                    if (try? members[i].observation.computeDistance(&distance, to: members[j].observation)) != nil {
                        distances.append(distance)
                    }
                }
            }
            let average = distances.isEmpty ? nil : distances.reduce(0, +) / Float(distances.count)
            let similarity = average.map { Double(max(0, min(1, 1 - $0))) }

            let ordered = members.sorted { a, b in
                if a.item.id == keep.item.id { return true }
                if b.item.id == keep.item.id { return false }
                if a.item.size != b.item.size { return a.item.size > b.item.size }
                return a.item.name.localizedStandardCompare(b.item.name) == .orderedAscending
            }
            let flagged = ordered.map { member in
                DuplicateFile(item: member.item,
                              isKeep: member.item.id == keep.item.id,
                              reason: member.item.id == keep.item.id ? "Highest resolution" : "Similar photo")
            }

            let title = keep.item.name
            groups.append(DuplicateGroup(id: "photo:\(keep.item.id)",
                                         kind: .photos,
                                         title: title,
                                         files: flagged,
                                         totalSize: total,
                                         reclaimable: total - keep.item.size,
                                         similarity: similarity))
        }

        groups.sort { $0.reclaimable > $1.reclaimable }
        onProgress?(1, groups.isEmpty ? "No similar photos found"
                                      : "Found \(groups.count) similar group\(groups.count == 1 ? "" : "s")")
        return groups
    }

    // MARK: Keep heuristics

    private static func orderForKeep(_ files: [StorageItem]) -> [StorageItem] {
        files.sorted { a, b in
            let aCopy = looksLikeCopy(a.name)
            let bCopy = looksLikeCopy(b.name)
            if aCopy != bCopy { return !aCopy }
            if a.modifiedSort != b.modifiedSort { return a.modifiedSort < b.modifiedSort }
            if a.url.path.count != b.url.path.count { return a.url.path.count < b.url.path.count }
            return a.url.path.localizedStandardCompare(b.url.path) == .orderedAscending
        }
    }

    private static func keepReason(for item: StorageItem, chosen: StorageItem) -> String {
        guard item.id != chosen.id else {
            return looksLikeCopy(chosen.name) ? "Earliest copy" : "Original name"
        }
        return "Duplicate"
    }

    private static func looksLikeCopy(_ name: String) -> Bool {
        let lowered = name.lowercased()
        return lowered.contains(" copy") || lowered.contains("copy ") ||
               lowered.contains("duplicate") || lowered.contains("(1)") ||
               lowered.contains("(2)") || lowered.contains(" 2.")
    }

    // MARK: Hashing

    private static func quickSignature(_ item: StorageItem) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: item.url) else { return nil }
        defer { try? handle.close() }

        var hasher = SHA256()
        if item.size <= quickChunk * 2 {
            while true {
                if Task.isCancelled { return nil }
                guard let data = try? handle.read(upToCount: fullChunk), !data.isEmpty else { break }
                hasher.update(data: data)
            }
        } else {
            if let first = try? handle.read(upToCount: Int(quickChunk)), !first.isEmpty {
                hasher.update(data: first)
            }
            if (try? handle.seek(toOffset: UInt64(item.size - quickChunk))) != nil,
               let last = try? handle.read(upToCount: Int(quickChunk)), !last.isEmpty {
                hasher.update(data: last)
            }
        }
        hasher.update(data: Data(String(item.size).utf8))
        return hex(hasher.finalize())
    }

    private static func fullHash(_ url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            if Task.isCancelled { return nil }
            guard let data = try? handle.read(upToCount: fullChunk), !data.isEmpty else { break }
            hasher.update(data: data)
        }
        return hex(hasher.finalize())
    }

    private static func hex(_ digest: SHA256.Digest) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Vision

    private struct PhotoPrint {
        let item: StorageItem
        let observation: VNFeaturePrintObservation
        let pixelCount: Int
    }

    private static func isPhoto(_ url: URL) -> Bool {
        photoExtensions.contains(url.pathExtension.lowercased())
    }

    private static func featurePrint(for item: StorageItem) -> PhotoPrint? {
        guard let source = CGImageSourceCreateWithURL(item.url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 512
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        let request = VNGenerateImageFeaturePrintRequest()
        request.imageCropAndScaleOption = .scaleFill
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do { try handler.perform([request]) } catch { return nil }
        guard let observation = request.results?.first else { return nil }
        return PhotoPrint(item: item,
                          observation: observation,
                          pixelCount: image.width * image.height)
    }
}

// MARK: - Thumbnails

nonisolated enum ThumbnailLoader {
    private static let cache = NSCache<NSString, NSImage>()

    static func cached(_ url: URL) -> NSImage? {
        cache.object(forKey: url.path as NSString)
    }

    static func load(_ url: URL, maxPixel: CGFloat = 360) async -> NSImage? {
        if let hit = cached(url) { return hit }
        return await Task.detached(priority: .utility) { () -> NSImage? in
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: Int(maxPixel)
            ]
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
                return nil
            }
            let nsImage = NSImage(cgImage: image, size: .zero)
            cache.setObject(nsImage, forKey: url.path as NSString)
            return nsImage
        }.value
    }
}
