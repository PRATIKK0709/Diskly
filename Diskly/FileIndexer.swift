//
//  FileIndexer.swift
//  Diskly
//
//  One walk over a folder that produces:
//   • per-file-type byte + file counts (for ALL files)        → overview bar / category cards
//   • a list of "big enough" files, biggest first             → category lists + All Files tab
//   • total scanned file count + bytes                        → "N items scanned" footer
//
//  Performance notes (measured in Benchmarks/):
//   • Only cheap stat keys are prefetched for every entry. Expensive keys
//     (localizedTypeDescription, contentModificationDate) are fetched lazily for the
//     small subset of files that actually make it into the list.
//   • Each iteration runs in an explicit autoreleasepool so long scans stay flat in memory.
//   • Progress is time-throttled (~10 Hz) instead of firing per-N-files, so fast scans
//     don't flood the main actor and slow ones still animate smoothly.
//

import Foundation

nonisolated struct IndexResult: Sendable {
    var items: [StorageItem] = []                 // files >= minimumBytes (capped), biggest first
    var bytesByKind: [FileKind: Int64] = [:]      // counts every file, even tiny ones
    var countByKind: [FileKind: Int] = [:]
    var scannedCount = 0
    var scannedBytes: Int64 = 0

    func bytes(_ kind: FileKind) -> Int64 { bytesByKind[kind] ?? 0 }
    func count(_ kind: FileKind) -> Int { countByKind[kind] ?? 0 }
    func files(of kind: FileKind) -> [StorageItem] { items.filter { $0.fileKind == kind } }
}

nonisolated enum FileIndexer {

    /// Walks `root` once. Call from a background task; it checks `Task.isCancelled`.
    /// - Parameters:
    ///   - minimumBytes: only files at least this big are kept as list rows (all files still count in totals).
    ///   - maxItems: hard cap on rows kept in memory.
    ///   - progress: called at most ~10 times per second with the running file count.
    static func index(root: URL,
                      minimumBytes: Int64 = 1_000_000,
                      maxItems: Int = 5_000,
                      progress: (@Sendable (Int) -> Void)? = nil) -> IndexResult {
        var result = IndexResult()
        let fm = DiskScanner.fm
        guard fm.fileExists(atPath: root.path) else { return result }

        // Cheap keys only — fetched in bulk by the enumerator for every entry.
        let keys: Set<URLResourceKey> = [
            .isDirectoryKey, .isPackageKey, .isRegularFileKey,
            .totalFileAllocatedSizeKey, .fileAllocatedSizeKey
        ]
        // Only needed for the handful of entries that pass the minimum-size filter.
        let detailKeys: Set<URLResourceKey> = [
            .contentModificationDateKey, .localizedTypeDescriptionKey, .contentAccessDateKey
        ]
        let rootPath = root.path
        let progressInterval: CFAbsoluteTime = 0.1
        var lastProgress = CFAbsoluteTimeGetCurrent()

        guard let en = fm.enumerator(at: root,
                                     includingPropertiesForKeys: Array(keys),
                                     options: [.skipsHiddenFiles, .skipsPackageDescendants],
                                     errorHandler: { url, _ in
                                         if url.path == rootPath { DiskScanner.recordBlocked(url) }
                                         return true
                                     }) else { return result }

        while let obj = en.nextObject() {
            if Task.isCancelled { break }

            autoreleasepool {
                guard let url = obj as? URL,
                      let v = try? url.resourceValues(forKeys: keys) else { return }

                let isPackage = v.isPackage == true
                if v.isDirectory == true && !isPackage {
                    if DiskScanner.skipDirs.contains(url.lastPathComponent) { en.skipDescendants() }
                    return
                }

                let size: Int64
                if isPackage {
                    size = DiskScanner.size(of: url)            // .app etc. → walk the bundle
                } else if v.isRegularFile == true {
                    size = Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? 0)
                } else {
                    return                                      // symlinks, sockets…
                }

                let kind = FileKind.of(url)
                result.scannedCount += 1
                result.scannedBytes += size
                result.bytesByKind[kind, default: 0] += size
                result.countByKind[kind, default: 0] += 1

                if size >= minimumBytes {
                    // Lazy, per-row metadata: dates + kind descriptions cost real time,
                    // and only a tiny fraction of scanned files are ever listed.
                    let detail = try? url.resourceValues(forKeys: detailKeys)
                    result.items.append(StorageItem(url: url,
                                                    name: url.lastPathComponent,
                                                    subtitle: DiskScanner.tidy(url),
                                                    kind: detail?.localizedTypeDescription ?? kind.title,
                                                    size: size,
                                                    modified: detail?.contentModificationDate,
                                                    iconPath: url.path,
                                                    lastOpened: detail?.contentAccessDate))
                }

                let now = CFAbsoluteTimeGetCurrent()
                if now - lastProgress >= progressInterval {
                    lastProgress = now
                    let count = result.scannedCount
                    progress?(count)
                }
            }
        }

        result.items.sort { $0.size > $1.size }
        if result.items.count > maxItems { result.items.removeLast(result.items.count - maxItems) }
        progress?(result.scannedCount)
        return result
    }
}
