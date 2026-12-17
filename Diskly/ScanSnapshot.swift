//
//  ScanSnapshot.swift
//  Diskly
//
//  Small on-disk cache of the last finished scan. On launch the UI paints the
//  previous result immediately and refreshes in the background, instead of
//  showing empty cards for the ~15–25 s a full Mac scan takes.
//

import Foundation

nonisolated struct DiskSnapshot: Codable, Sendable {
    var name: String
    var total: Int64
    var free: Int64
}

nonisolated struct ScanSnapshot: Codable, Sendable {
    struct IndexSnapshot: Codable, Sendable {
        var items: [StorageItem]
        var bytesByKind: [String: Int64]
        var countByKind: [String: Int]
        var scannedCount: Int
        var scannedBytes: Int64
    }

    struct CategorySnapshot: Codable, Sendable {
        var category: String
        var items: [StorageItem]
    }

    var version: Int
    var location: String
    var index: IndexSnapshot
    var categories: [CategorySnapshot]
    var disk: DiskSnapshot
    var savedAt: Date
}

nonisolated enum ScanSnapshotStore {
    static let currentVersion = 1

    static var fileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? DiskScanner.home.appendingPathComponent("Library/Application Support")
        return base
            .appendingPathComponent("Diskly", isDirectory: true)
            .appendingPathComponent("last-scan.plist")
    }

    static func make(location: ScanLocation,
                     index: IndexResult,
                     categories: [Category: [StorageItem]],
                     disk: DiskInfo) -> ScanSnapshot {
        var bytesByKind: [String: Int64] = [:]
        for (kind, bytes) in index.bytesByKind { bytesByKind[kind.rawValue] = bytes }
        var countByKind: [String: Int] = [:]
        for (kind, count) in index.countByKind { countByKind[kind.rawValue] = count }

        let categorySnapshots = Category.allCases.compactMap { category -> ScanSnapshot.CategorySnapshot? in
            guard let items = categories[category] else { return nil }
            return .init(category: category.rawValue, items: items)
        }

        return ScanSnapshot(
            version: currentVersion,
            location: location.rawValue,
            index: .init(items: index.items,
                         bytesByKind: bytesByKind,
                         countByKind: countByKind,
                         scannedCount: index.scannedCount,
                         scannedBytes: index.scannedBytes),
            categories: categorySnapshots,
            disk: .init(name: disk.name, total: disk.total, free: disk.free),
            savedAt: Date()
        )
    }

    /// Best-effort cache write; failures are intentionally ignored.
    static func save(_ snapshot: ScanSnapshot) {
        do {
            let dir = fileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            let data = try encoder.encode(snapshot)
            try data.write(to: fileURL, options: .atomic)
        } catch {}
    }

    static func load() -> ScanSnapshot? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        let decoder = PropertyListDecoder()
        guard let snapshot = try? decoder.decode(ScanSnapshot.self, from: data),
              snapshot.version == currentVersion else { return nil }
        return snapshot
    }
}

nonisolated extension ScanSnapshot.IndexSnapshot {
    var indexResult: IndexResult {
        var bytes: [FileKind: Int64] = [:]
        for (key, value) in bytesByKind {
            if let kind = FileKind(rawValue: key) { bytes[kind] = value }
        }
        var counts: [FileKind: Int] = [:]
        for (key, value) in countByKind {
            if let kind = FileKind(rawValue: key) { counts[kind] = value }
        }
        return IndexResult(items: items,
                           bytesByKind: bytes,
                           countByKind: counts,
                           scannedCount: scannedCount,
                           scannedBytes: scannedBytes)
    }
}
