//
//  ContentView.swift
//  Diskly
//

import SwiftUI
import AppKit
import Combine
import CoreServices

// MARK: - Layout

enum Layout {
    static let defaultWidth: CGFloat = 900
    static let defaultHeight: CGFloat = 680
    static let minWidth: CGFloat = 760
    static let minHeight: CGFloat = 540
    static let sidebarWidth: CGFloat = 210

    // list columns
    static let actionsColumn: CGFloat = 90
    static let sizeColumn: CGFloat = 110
    static let kindColumn: CGFloat = 130
    static let modifiedColumn: CGFloat = 110
}

// MARK: - Small helpers

nonisolated func formatBytes(_ value: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: value, countStyle: .file)   // same units as Finder
}

/// Tiny thread-safe box used to collect results from concurrent work.
nonisolated final class Locked<T>: @unchecked Sendable {
    private var value: T
    private let lock = NSLock()
    init(_ value: T) { self.value = value }
    func mutate(_ body: (inout T) -> Void) { lock.lock(); body(&value); lock.unlock() }
    func read() -> T { lock.lock(); defer { lock.unlock() }; return value }
}

// MARK: - Theme & animation helpers

enum Theme {
    static let hairline = Color.black.opacity(0.08)
    static let cardFill = Color(white: 0.975)
    static let sidebarFill = Color(white: 0.955)

    static let apps        = Color(red: 0.20, green: 0.52, blue: 1.00)
    static let caches      = Color(red: 1.00, green: 0.60, blue: 0.15)
    static let installers  = Color(red: 0.63, green: 0.40, blue: 0.95)
    static let downloads   = Color(red: 0.20, green: 0.74, blue: 0.45)
    static let screenshots = Color(red: 1.00, green: 0.35, blue: 0.55)
    static let other       = Color(red: 0.62, green: 0.64, blue: 0.70)
    static let overview    = Color(red: 0.36, green: 0.40, blue: 0.48)
    static let warning     = Color(red: 1.00, green: 0.96, blue: 0.88)
}

extension View {
    /// Soft rounded "Finder-ish" card.
    func card(padding: CGFloat = 0) -> some View {
        self.padding(padding)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.cardFill))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Theme.hairline))
    }

    /// Staggered fade / rise / settle-in animation.
    func reveal(_ index: Int) -> some View { modifier(Reveal(index: index)) }
}

struct Reveal: ViewModifier {
    let index: Int
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : 16)
            .scaleEffect(shown ? 1 : 0.97, anchor: .top)
            .onAppear {
                withAnimation(.spring(response: 0.6, dampingFraction: 0.82).delay(Double(index) * 0.06)) {
                    shown = true
                }
            }
    }
}

/// A soft highlight that sweeps across a shape while `active` is true.
struct Shimmer: ViewModifier {
    let active: Bool
    @State private var phase: CGFloat = -0.5

    func body(content: Content) -> some View {
        content
            .overlay {
                if active {
                    GeometryReader { geo in
                        LinearGradient(colors: [.clear, Color.white.opacity(0.55), .clear],
                                       startPoint: .leading, endPoint: .trailing)
                            .frame(width: geo.size.width * 0.4)
                            .offset(x: phase * geo.size.width)
                    }
                    .allowsHitTesting(false)
                    .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.3), value: active)
            .onAppear { if active { start() } }
            .onChange(of: active) { _, isOn in if isOn { start() } }
    }

    private func start() {
        phase = -0.5
        withAnimation(.linear(duration: 1.3).repeatForever(autoreverses: false)) { phase = 1.1 }
    }
}

struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.975 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

// MARK: - Model types

nonisolated enum Category: String, CaseIterable, Identifiable, Sendable {
    case overview, applications, caches, installers, downloads, screenshots
    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: "Overview"
        case .applications: "Applications"
        case .caches: "Caches"
        case .installers: "Installers & Disk Images"
        case .downloads: "Downloads"
        case .screenshots: "Screenshots & Recordings"
        }
    }

    var sidebarTitle: String {
        switch self {
        case .installers: "Installers"
        case .screenshots: "Screenshots"
        default: title
        }
    }

    var symbol: String {
        switch self {
        case .overview: "internaldrive"
        case .applications: "square.grid.2x2"
        case .caches: "tray.full"
        case .installers: "shippingbox"
        case .downloads: "arrow.down.circle"
        case .screenshots: "camera.viewfinder"
        }
    }

    var color: Color {
        switch self {
        case .overview: Theme.overview
        case .applications: Theme.apps
        case .caches: Theme.caches
        case .installers: Theme.installers
        case .downloads: Theme.downloads
        case .screenshots: Theme.screenshots
        }
    }

    var blurb: String {
        switch self {
        case .overview: "Everything on your Mac"
        case .applications: "Apps in /Applications and ~/Applications"
        case .caches: "Temporary data apps keep, grouped by app"
        case .installers: ".dmg, .pkg, .iso and other installer files"
        case .downloads: "Everything in your Downloads folder"
        case .screenshots: "Screenshots and screen recordings"
        }
    }

    var note: String {
        switch self {
        case .overview: ""
        case .applications: "Sizes include each app's full bundle. Double-click an item to reveal it in Finder."
        case .caches: "Caches are rebuilt automatically, so removing them is usually safe, but apps may be slower on next launch."
        case .installers: "Installers are usually safe to delete once the app is installed."
        case .downloads: "Top-level items in ~/Downloads. Installers and screenshots here are also counted in their own categories."
        case .screenshots: "Found through Spotlight and the standard \"Screenshot…\" / \"Screen Recording…\" file names."
        }
    }
}

nonisolated struct StorageItem: Identifiable, Hashable, Codable, Sendable {
    let url: URL
    let name: String
    let subtitle: String
    let kind: String
    let size: Int64
    let modified: Date?
    let iconPath: String
    /// Last time the file was opened (Spotlight / access date when available).
    var lastOpened: Date? = nil
    var id: String { url.path }
    var modifiedSort: Date { modified ?? .distantPast }
    var openedSort: Date { lastOpened ?? modified ?? .distantPast }
}

nonisolated struct Segment: Identifiable, Sendable {
    let id: String
    let title: String
    let bytes: Int64
    let color: Color
}

nonisolated struct DiskInfo: Sendable {
    var name = "Macintosh HD"
    var total: Int64 = 0
    var free: Int64 = 0
    var used: Int64 { max(0, total - free) }

    static func read() -> DiskInfo {
        var info = DiskInfo()
        let url = URL(fileURLWithPath: "/")
        let keys: Set<URLResourceKey> = [
            .volumeNameKey, .volumeTotalCapacityKey,
            .volumeAvailableCapacityKey, .volumeAvailableCapacityForImportantUsageKey
        ]
        if let v = try? url.resourceValues(forKeys: keys) {
            info.name = v.volumeName ?? info.name
            info.total = Int64(v.volumeTotalCapacity ?? 0)
            info.free = v.volumeAvailableCapacityForImportantUsage ?? Int64(v.volumeAvailableCapacity ?? 0)
        }
        return info
    }
}

// MARK: - Scanner (all file-system work lives here)

nonisolated enum DiskScanner {
    static var fm: FileManager { FileManager.default }

    /// True when App Sandbox is on (home would then point into the app container).
    static var isSandboxed: Bool {
        ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil
    }

    /// The user's REAL home folder, even if the app is sandboxed
    /// (`NSHomeDirectory()` would return the private container in that case).
    /// Resolved once — `getpwuid` is not free and this is called during every row build.
    nonisolated static let home: URL = {
        if let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir {
            return URL(fileURLWithPath: String(cString: dir))
        }
        return fm.homeDirectoryForCurrentUser
    }()

    static var downloads: URL { home.appendingPathComponent("Downloads") }
    static var desktop: URL { home.appendingPathComponent("Desktop") }
    static var documents: URL { home.appendingPathComponent("Documents") }
    static var movies: URL { home.appendingPathComponent("Movies") }
    static var pictures: URL { home.appendingPathComponent("Pictures") }

    /// Folders that exist but that macOS refused to let us read.
    static let blocked = Locked<[String]>([])

    static func abbreviate(_ path: String) -> String {
        let h = home.path
        if path == h { return "~" }
        if path.hasPrefix(h + "/") { return "~" + path.dropFirst(h.count) }
        return path
    }

    static func recordBlocked(_ url: URL) {
        let t = abbreviate(url.path)
        blocked.mutate { if !$0.contains(t) { $0.append(t) } }
    }

    struct RawEntry: Sendable {
        var url: URL
        var name: String
        var subtitle: String
        var kind: String? = nil
        var iconPath: String? = nil
    }

    struct CacheName: Sendable {
        let name: String
        let appPath: String
    }

    // MARK: sizes

    static func fileBytes(_ url: URL) -> Int64 {
        let v = try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .fileSizeKey])
        return Int64(v?.totalFileAllocatedSize ?? v?.fileAllocatedSize ?? v?.fileSize ?? 0)
    }

    /// On-disk size of a folder tree (what Finder calls "size on disk").
    /// Assumes `url` is a real directory (symlinks are filtered out by the caller).
    /// Prefers the `getattrlistbulk` walker and falls back to Foundation enumerators.
    static func directorySize(_ url: URL) -> Int64 {
        if let fast = FastDirectorySize.size(ofDirectory: url.path) { return fast }

        let keys: Set<URLResourceKey> = [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey]
        guard let en = fm.enumerator(at: url,
                                     includingPropertiesForKeys: Array(keys),
                                     options: [],
                                     errorHandler: { _, _ in true }) else { return 0 }
        var total: Int64 = 0
        while let obj = en.nextObject() {
            if Task.isCancelled { break }
            autoreleasepool {
                guard let u = obj as? URL,
                      let v = try? u.resourceValues(forKeys: keys),
                      v.isRegularFile == true else { return }
                total += Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? 0)
            }
        }
        return total
    }

    /// On-disk size of a file or a whole folder tree (what Finder calls "size on disk").
    static func size(of url: URL) -> Int64 {
        let keys: Set<URLResourceKey> = [
            .isSymbolicLinkKey, .isDirectoryKey,
            .totalFileAllocatedSizeKey, .fileAllocatedSizeKey
        ]
        guard let v = try? url.resourceValues(forKeys: keys) else { return 0 }
        if v.isSymbolicLink == true { return 0 }
        if v.isDirectory == true { return directorySize(url) }
        return Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? 0)
    }

    // MARK: utilities

    static func children(_ url: URL) -> [URL] {
        do {
            return try fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        } catch {
            if fm.fileExists(atPath: url.path), (error as NSError).code != NSFileReadNoSuchFileError {
                recordBlocked(url)
            }
            return []
        }
    }

    static func tidy(_ url: URL) -> String {
        abbreviate(url.deletingLastPathComponent().path)
    }

    static func prettyName(_ url: URL) -> String {
        let n = fm.displayName(atPath: url.path)
        return n.hasSuffix(".app") ? String(n.dropLast(4)) : n
    }

    static func run(_ launchPath: String, _ args: [String]) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: launchPath)
        p.arguments = args
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return "" }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    static let skipDirs: Set<String> = ["node_modules", ".git", "Pods", "DerivedData", ".Trash", "Library"]

    /// Depth-limited walk that returns every URL for which `match` is true.
    static func walk(_ root: URL, maxDepth: Int, match: (URL) -> Bool) -> [URL] {
        guard fm.fileExists(atPath: root.path) else { return [] }
        let rootPath = root.path
        guard let en = fm.enumerator(at: root,
                                     includingPropertiesForKeys: [.isDirectoryKey],
                                     options: [.skipsHiddenFiles, .skipsPackageDescendants],
                                     errorHandler: { url, _ in
                                         if url.path == rootPath { recordBlocked(url) }
                                         return true
                                      }) else { return [] }
        var found: [URL] = []
        while let obj = en.nextObject() {
            guard let u = obj as? URL else { continue }
            let isDir = (try? u.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
            if match(u) {
                found.append(u)
                if isDir { en.skipDescendants() }
                continue
            }
            if isDir && (skipDirs.contains(u.lastPathComponent) || en.level >= maxDepth) {
                en.skipDescendants()
            }
        }
        return found
    }

    /// Computes sizes for every entry in parallel and returns items sorted biggest first.
    static func build(_ entries: [RawEntry]) -> [StorageItem] {
        guard !entries.isEmpty else { return [] }
        let box = Locked([StorageItem?](repeating: nil, count: entries.count))
        DispatchQueue.concurrentPerform(iterations: entries.count) { i in
            autoreleasepool {
                let e = entries[i]
                let values = try? e.url.resourceValues(forKeys: [.contentModificationDateKey, .localizedTypeDescriptionKey, .contentAccessDateKey])
                let item = StorageItem(url: e.url,
                                       name: e.name,
                                       subtitle: e.subtitle,
                                       kind: e.kind ?? values?.localizedTypeDescription ?? "Document",
                                       size: size(of: e.url),
                                       modified: values?.contentModificationDate,
                                       iconPath: e.iconPath ?? e.url.path,
                                       lastOpened: values?.contentAccessDate)
                box.mutate { $0[i] = item }
            }
        }
        return box.read().compactMap { $0 }.filter { $0.size > 0 }.sorted { $0.size > $1.size }
    }

    // MARK: category scans

    static func scanApplications() -> [StorageItem] {
        var entries: [RawEntry] = []
        for root in [URL(fileURLWithPath: "/Applications"), home.appendingPathComponent("Applications")] {
            for u in children(root) {
                let isApp = u.pathExtension == "app"
                entries.append(RawEntry(url: u,
                                        name: isApp ? prettyName(u) : u.lastPathComponent,
                                        subtitle: tidy(u)))
            }
        }
        return build(entries)
    }

    /// Merges `/Applications`, `/System/Applications` and `~/Applications` into a
    /// bundle-id → app map. Reading the app bundles directly avoids per-cache-folder
    /// LaunchServices queries (`NSWorkspace.urlForApplication`), which used to run on the
    /// main thread before a scan and stall the first frame.
    private static func applicationIndex() -> [String: CacheName] {
        var map: [String: CacheName] = [:]
        let roots = [
            URL(fileURLWithPath: "/Applications"),
            URL(fileURLWithPath: "/System/Applications"),
            home.appendingPathComponent("Applications")
        ]
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isPackageKey]
        for root in roots {
            guard let en = fm.enumerator(at: root,
                                         includingPropertiesForKeys: Array(keys),
                                         options: [.skipsHiddenFiles, .skipsPackageDescendants],
                                         errorHandler: { _, _ in true }) else { continue }
            while let obj = en.nextObject() {
                guard let u = obj as? URL else { continue }
                if u.pathExtension == "app" {
                    if let id = Bundle(url: u)?.bundleIdentifier, map[id] == nil {
                        map[id] = CacheName(name: prettyName(u), appPath: u.path)
                    }
                    en.skipDescendants()
                } else if en.level >= 3 {
                    en.skipDescendants()
                }
            }
        }
        return map
    }

    /// Safe to call from a background task; no NSWorkspace / main-thread work.
    static func resolveCacheNames() -> [String: CacheName] {
        var map: [String: CacheName] = [:]
        let apps = applicationIndex()

        // LaunchServices fallback for system / helper bundles that live outside the
        // standard Applications folders. Results are memoized per bundle id.
        var lsCache: [String: CacheName?] = [:]
        func appFromLaunchServices(_ id: String) -> CacheName? {
            if let hit = lsCache[id] { return hit }
            var found: CacheName?
            if let urls = LSCopyApplicationURLsForBundleIdentifier(id as CFString, nil)?
                .takeRetainedValue() as? [URL],
               let url = urls.first {
                found = CacheName(name: prettyName(url), appPath: url.path)
            }
            lsCache[id] = found
            return found
        }

        let roots = [home.appendingPathComponent("Library/Caches"), URL(fileURLWithPath: "/Library/Caches")]
        for root in roots {
            for u in children(root) {
                let key = u.lastPathComponent
                if map[key] != nil { continue }

                // Folder named like a bundle id, e.g. com.apple.Safari.SafeBrowsing → Safari
                var parts = key.split(separator: ".").map(String.init)
                while parts.count >= 3 {
                    let id = parts.joined(separator: ".")
                    if let hit = apps[id] ?? appFromLaunchServices(id) {
                        map[key] = hit
                        break
                    }
                    parts.removeLast()
                }
                if map[key] != nil { continue }

                // Folder named like an app, e.g. "Spotify", "Firefox"
                for base in ["/Applications", "/System/Applications",
                             home.appendingPathComponent("Applications").path] {
                    let p = "\(base)/\(key).app"
                    if fm.fileExists(atPath: p) {
                        map[key] = CacheName(name: key, appPath: p)
                        break
                    }
                }
            }
        }
        return map
    }

    static func scanCaches(names: [String: CacheName]) -> [StorageItem] {
        var entries: [RawEntry] = []
        let roots: [(URL, String)] = [
            (home.appendingPathComponent("Library/Caches"), "User caches"),
            (URL(fileURLWithPath: "/Library/Caches"), "System caches"),
            (home.appendingPathComponent(".cache"), "~/.cache")
        ]
        for (root, label) in roots {
            for u in children(root) {
                let key = u.lastPathComponent
                if let hit = names[key] {
                    entries.append(RawEntry(url: u, name: hit.name, subtitle: "\(label) · \(key)", iconPath: hit.appPath))
                } else {
                    entries.append(RawEntry(url: u, name: key, subtitle: label))
                }
            }
        }

        let derived = home.appendingPathComponent("Library/Developer/Xcode/DerivedData")
        if fm.fileExists(atPath: derived.path) {
            let xcode = "/Applications/Xcode.app"
            entries.append(RawEntry(url: derived, name: "Xcode DerivedData",
                                    subtitle: "Build cache · ~/Library/Developer/Xcode",
                                    iconPath: fm.fileExists(atPath: xcode) ? xcode : nil))
        }
        let npm = home.appendingPathComponent(".npm")
        if fm.fileExists(atPath: npm.path) {
            entries.append(RawEntry(url: npm, name: "npm", subtitle: "Package cache · ~/.npm"))
        }
        return build(entries)
    }

    static func scanDownloads() -> [StorageItem] {
        build(children(downloads).map { RawEntry(url: $0, name: $0.lastPathComponent, subtitle: "") })
    }

    static let installerExts: Set<String> = ["dmg", "pkg", "mpkg", "iso", "xip", "img", "sparseimage"]

    static func scanInstallers() -> [StorageItem] {
        var seen = Set<String>()
        var urls: [URL] = []
        func add(_ u: URL) {
            let p = u.path
            if p.contains("/Library/") || p.contains("/.Trash/") || p.contains(".app/") { return }
            if seen.insert(p).inserted { urls.append(u) }
        }
        let isInstaller: (URL) -> Bool = { installerExts.contains($0.pathExtension.lowercased()) }

        let roots: [(URL, Int)] = [
            (downloads, 6), (desktop, 4), (documents, 6),
            (URL(fileURLWithPath: "/Users/Shared"), 3), (home, 1)
        ]
        for (root, depth) in roots {
            walk(root, maxDepth: depth, match: isInstaller).forEach(add)
        }

        // Spotlight catches anything else inside the home folder.
        let query = installerExts.sorted().map { "kMDItemFSName == \"*.\($0)\"c" }.joined(separator: " || ")
        for line in run("/usr/bin/mdfind", ["-onlyin", home.path, query]).split(separator: "\n") {
            let u = URL(fileURLWithPath: String(line))
            if isInstaller(u) { add(u) }
        }

        return build(urls.map { RawEntry(url: $0, name: $0.lastPathComponent, subtitle: tidy($0)) })
    }

    static let shotPrefixes = [
        "Screenshot", "Screen Shot", "Screen Recording", "Simulator Screenshot", "Simulator Screen Shot",
        "Bildschirmfoto", "Bildschirmaufnahme", "Captura de pantalla", "Capture d’écran", "Schermafbeelding"
    ]
    static let imageExts: Set<String> = ["png", "jpg", "jpeg", "heic", "tiff", "gif"]
    static let videoExts: Set<String> = ["mov", "mp4", "m4v"]

    static func scanScreenshots() -> [StorageItem] {
        var seen = Set<String>()
        var urls: [URL] = []
        func add(_ u: URL) {
            let p = u.path
            if p.contains("/Library/") || p.contains("/.Trash/") { return }
            let ext = u.pathExtension.lowercased()
            guard imageExts.contains(ext) || videoExts.contains(ext) else { return }
            if seen.insert(p).inserted { urls.append(u) }
        }
        let looksLikeCapture: (URL) -> Bool = { u in
            let name = u.lastPathComponent
            let ext = u.pathExtension.lowercased()
            return (imageExts.contains(ext) || videoExts.contains(ext)) && shotPrefixes.contains { name.hasPrefix($0) }
        }

        var dirs: [URL] = [desktop, downloads, documents, movies, pictures]
        let custom = run("/usr/bin/defaults", ["read", "com.apple.screencapture", "location"])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !custom.isEmpty {
            let expanded = custom.hasPrefix("~") ? home.path + custom.dropFirst() : custom
            dirs.append(URL(fileURLWithPath: expanded))
        }
        for d in dirs {
            walk(d, maxDepth: 2, match: looksLikeCapture).forEach(add)
        }

        // Spotlight flags every macOS screenshot / recording with kMDItemIsScreenCapture.
        for line in run("/usr/bin/mdfind", ["-onlyin", home.path, "kMDItemIsScreenCapture == 1"]).split(separator: "\n") {
            add(URL(fileURLWithPath: String(line)))
        }

        return build(urls.map {
            RawEntry(url: $0,
                     name: $0.lastPathComponent,
                     subtitle: tidy($0),
                     kind: videoExts.contains($0.pathExtension.lowercased()) ? "Screen Recording" : "Screenshot")
        })
    }
}

// MARK: - Navigation

nonisolated enum NavDestination: Hashable, Identifiable, Sendable {
    case overview
    case allFiles
    case folders
    case fileKind(FileKind)
    case caches
    case screenshots
    case duplicates
    case oldDownloads

    var id: String {
        switch self {
        case .overview: "overview"
        case .allFiles: "allFiles"
        case .folders: "folders"
        case .fileKind(let kind): "kind:\(kind.rawValue)"
        case .caches: "caches"
        case .screenshots: "screenshots"
        case .duplicates: "duplicates"
        case .oldDownloads: "oldDownloads"
        }
    }

    var title: String {
        switch self {
        case .overview: "Overview"
        case .allFiles: "All Files"
        case .folders: "Folders"
        case .fileKind(let kind): kind.title
        case .caches: "Caches"
        case .screenshots: "Screenshots & Recordings"
        case .duplicates: "Duplicates"
        case .oldDownloads: "Old Downloads"
        }
    }

    var sidebarTitle: String {
        switch self {
        case .screenshots: "Screenshots"
        default: title
        }
    }

    var symbol: String {
        switch self {
        case .overview: "internaldrive"
        case .allFiles: "doc.on.doc"
        case .folders: "folder"
        case .fileKind(let kind): kind.symbol
        case .caches: "tray.full"
        case .screenshots: "camera.viewfinder"
        case .duplicates: "square.on.square.dashed"
        case .oldDownloads: "clock.badge.exclamationmark"
        }
    }

    var color: Color {
        switch self {
        case .overview: Theme.overview
        case .allFiles: Theme.accent
        case .folders: Theme.documents
        case .fileKind(let kind): kind.color
        case .caches: Theme.caches
        case .screenshots: Theme.screenshots
        case .duplicates: Theme.installers
        case .oldDownloads: Theme.downloads
        }
    }

    var blurb: String {
        switch self {
        case .overview: "Everything in the selected location"
        case .allFiles: "Largest files across the scanned location"
        case .folders: "Browse folders and see sizes live"
        case .fileKind(let kind): "\(kind.title) found in the scanned location"
        case .caches: "Temporary data apps keep, grouped by app"
        case .screenshots: "Screenshots and screen recordings"
        case .duplicates: "Find identical files and visually similar photos"
        case .oldDownloads: "Review installers and files you no longer need"
        }
    }

    var note: String {
        switch self {
        case .overview, .folders, .duplicates, .oldDownloads: ""
        case .allFiles: "Showing files 1 MB and larger, sorted by size. Press Space to Quick Look or click Trash to review before deleting."
        case .fileKind(.applications): "Sizes include each app's full bundle. Double-click an item to reveal it in Finder."
        case .fileKind(let kind): "Showing \(kind.title.lowercased()) 1 MB and larger; smaller files are still included in the total size."
        case .caches: "Caches are rebuilt automatically, so removing them is usually safe, but apps may be slower on next launch."
        case .screenshots: "Found through Spotlight and the standard \"Screenshot…\" / \"Screen Recording…\" file names."
        }
    }

    var showsSearch: Bool {
        switch self {
        case .overview, .folders, .duplicates, .oldDownloads: false
        case .allFiles, .fileKind, .caches, .screenshots: true
        }
    }

    var supportsAppGrouping: Bool {
        switch self {
        case .caches, .allFiles, .fileKind(.installers): true
        case .overview, .folders, .screenshots, .duplicates, .oldDownloads, .fileKind: false
        }
    }
}

// MARK: - View model

@MainActor
final class StorageModel: ObservableObject {
    private static let locationKey = "scan.location"

    @Published var scanLocation: ScanLocation
    @Published var disk = DiskInfo()
    @Published var indexResult = IndexResult()
    @Published var items: [Category: [StorageItem]] = [:]
    @Published var totals: [Category: Int64] = [:]
    @Published var isScanning = false
    @Published var hasScanned = false
    @Published var status = ""
    @Published var liveScannedCount = 0
    @Published var blockedFolders: [String] = []
    @Published var appCatalog = AppCatalog.empty
    @Published private(set) var dataVersion = 0

    let isSandboxed = DiskScanner.isSandboxed
    private var grantedFolder: URL?
    private var scanTask: Task<Void, Never>?
    private var started = false

    // Derived cache so repeated view reads during a scan (sidebar totals, cards, progress ticks)
    // never merge + sort the applications list over and over.
    private var mergedApplications: [StorageItem] = []
    private var mergedApplicationsBytes: Int64 = 0

    init() {
        let saved = UserDefaults.standard.string(forKey: Self.locationKey)
        self.scanLocation = saved.flatMap(ScanLocation.init(rawValue:)) ?? .mac
        restoreCachedSnapshot()
        Task.detached(priority: .utility) { [weak self] in
            let catalog = AppGrouper.buildCatalog()
            await MainActor.run {
                self?.appCatalog = catalog
                self?.dataVersion += 1
            }
        }
    }

    func total(_ c: Category) -> Int64 { totals[c] ?? 0 }

    /// Called once from the root view: paints cached results synchronously, then refreshes.
    func startIfNeeded() {
        guard !started else { return }
        started = true
        scan()
    }

    private func restoreCachedSnapshot() {
        guard let snapshot = ScanSnapshotStore.load(),
              snapshot.location == scanLocation.rawValue else { return }

        let index = snapshot.index.indexResult
        indexResult = index
        liveScannedCount = index.scannedCount
        for entry in snapshot.categories {
            guard let category = Category(rawValue: entry.category) else { continue }
            items[category] = entry.items
            totals[category] = entry.items.reduce(0) { $0 + $1.size }
        }
        disk = DiskInfo(name: snapshot.disk.name, total: snapshot.disk.total, free: snapshot.disk.free)
        rebuildMergedApplications()
        hasScanned = true
        dataVersion += 1
    }

    private func persistSnapshot() {
        guard hasScanned else { return }
        let snapshot = ScanSnapshotStore.make(location: scanLocation,
                                              index: indexResult,
                                              categories: items,
                                              disk: disk)
        Task.detached(priority: .utility) { ScanSnapshotStore.save(snapshot) }
    }

    private func rebuildMergedApplications() {
        guard scanLocation.isWholeMac else {
            mergedApplications = []
            mergedApplicationsBytes = 0
            return
        }
        var merged: [StorageItem] = []
        var seen = Set<String>()
        for item in items[.applications] ?? [] where seen.insert(item.id).inserted {
            merged.append(item)
        }
        for item in indexResult.files(of: .applications) where seen.insert(item.id).inserted {
            merged.append(item)
        }
        merged.sort { $0.size > $1.size }
        mergedApplications = merged
        mergedApplicationsBytes = merged.reduce(0) { $0 + $1.size }
    }

    func selectLocation(_ location: ScanLocation) {
        guard location != scanLocation || !hasScanned else { return }
        scanLocation = location
        UserDefaults.standard.set(location.rawValue, forKey: Self.locationKey)
        rebuildMergedApplications()
        scan()
    }

    func items(for destination: NavDestination) -> [StorageItem] {
        switch destination {
        case .overview, .folders, .duplicates, .oldDownloads:
            return []
        case .allFiles:
            return indexResult.items
        case .fileKind(.applications):
            return scanLocation.isWholeMac ? mergedApplications : indexResult.files(of: .applications)
        case .fileKind(let kind):
            return indexResult.files(of: kind)
        case .caches:
            return items[.caches] ?? []
        case .screenshots:
            return items[.screenshots] ?? []
        }
    }

    func totalBytes(for destination: NavDestination) -> Int64 {
        switch destination {
        case .overview, .folders, .duplicates, .oldDownloads:
            return 0
        case .allFiles:
            return indexResult.scannedBytes
        case .fileKind(.applications):
            return scanLocation.isWholeMac ? mergedApplicationsBytes : indexResult.bytes(.applications)
        case .fileKind(let kind):
            return indexResult.bytes(kind)
        case .caches:
            return total(.caches)
        case .screenshots:
            return total(.screenshots)
        }
    }

    func itemCount(for destination: NavDestination) -> Int {
        switch destination {
        case .overview, .folders, .duplicates, .oldDownloads:
            return 0
        case .allFiles:
            return indexResult.scannedCount
        case .fileKind(.applications):
            return scanLocation.isWholeMac ? mergedApplications.count : indexResult.count(.applications)
        case .fileKind(let kind):
            return indexResult.count(kind)
        case .caches:
            return items[.caches]?.count ?? 0
        case .screenshots:
            return items[.screenshots]?.count ?? 0
        }
    }

    var overviewBarTotal: Int64 {
        scanLocation.isWholeMac ? disk.total : max(indexResult.scannedBytes, 1)
    }

    var segments: [Segment] {
        var result: [Segment] = []
        for kind in FileKind.allCases {
            let bytes = totalBytes(for: .fileKind(kind))
            if bytes > 0 {
                result.append(Segment(id: kind.rawValue, title: kind.title, bytes: bytes, color: kind.color))
            }
        }
        if scanLocation.isWholeMac {
            let caches = total(.caches)
            if caches > 0 {
                result.append(Segment(id: "caches", title: "Caches", bytes: caches, color: Theme.caches))
            }
            let accounted = result.reduce(Int64(0)) { $0 + $1.bytes }
            let otherSystem = max(0, disk.used - accounted)
            result.append(Segment(id: "system", title: "Other & System", bytes: otherSystem, color: Theme.other.opacity(0.65)))
        }
        return result
    }

    func biggestItems(limit: Int = 5) -> [StorageItem] {
        Array(indexResult.items.prefix(limit))
    }

    /// For sandboxed builds: lets the user grant access to their real home folder.
    func chooseHomeFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = DiskScanner.home
        panel.prompt = "Grant Access"
        panel.message = "Choose your home folder so Storage can measure Downloads, Caches, Installers and Screenshots."
        if panel.runModal() == .OK, let url = panel.url {
            grantedFolder?.stopAccessingSecurityScopedResource()
            _ = url.startAccessingSecurityScopedResource()
            grantedFolder = url
            scan()
        }
    }

    func openFullDiskAccessSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }

    func scan() {
        scanTask?.cancel()
        let location = scanLocation
        let hadData = hasScanned
        withAnimation(.smooth(duration: 0.3)) {
            isScanning = true
            liveScannedCount = 0
            status = hadData ? "Refreshing \(location.title)…" : "Scanning \(location.title)…"
            if !location.isWholeMac {
                items[.caches] = []
                items[.screenshots] = []
                totals[.caches] = 0
                totals[.screenshots] = 0
            }
        }
        withAnimation(.smooth(duration: 0.6)) { disk = DiskInfo.read() }
        DiskScanner.blocked.mutate { $0.removeAll() }
        rebuildMergedApplications()

        // Whole-Mac scans resolve app names in parallel with the main index walk.
        let catalogTask = Task.detached(priority: .utility) { AppGrouper.buildCatalog() }
        let namesTask: Task<[String: DiskScanner.CacheName], Never>? = location.isWholeMac
            ? Task.detached(priority: .utility) { DiskScanner.resolveCacheNames() }
            : nil

        scanTask = Task.detached(priority: .userInitiated) { [weak self] in
            let indexed = FileIndexer.index(root: location.url) { count in
                Task { @MainActor [weak self] in
                    guard let self, self.isScanning else { return }
                    self.liveScannedCount = count
                    self.status = "Scanning \(location.title)… \(count.formatted()) item\(count == 1 ? "" : "s")"
                }
            }
            guard !Task.isCancelled else { return }
            await MainActor.run {
                withAnimation(.smooth(duration: 0.45)) {
                    self?.indexResult = indexed
                    self?.liveScannedCount = indexed.scannedCount
                    self?.rebuildMergedApplications()
                    self?.dataVersion += 1
                }
            }

            if location.isWholeMac {
                let names = await namesTask?.value ?? [:]
                if Task.isCancelled { return }
                await MainActor.run {
                    withAnimation(.smooth) { self?.status = "Measuring apps, caches & screenshots…" }
                }
                let extraSteps: [(Category, @Sendable () -> [StorageItem])] = [
                    (.applications, { DiskScanner.scanApplications() }),
                    (.caches,       { DiskScanner.scanCaches(names: names) }),
                    (.screenshots,  { DiskScanner.scanScreenshots() })
                ]
                // The three category scans are independent — run them together and
                // publish each one the moment it finishes instead of waiting in line.
                await withTaskGroup(of: (Category, [StorageItem]).self) { group in
                    for (category, work) in extraSteps {
                        group.addTask(priority: .userInitiated) { (category, work()) }
                    }
                    for await (category, result) in group {
                        if Task.isCancelled { group.cancelAll(); break }
                        await MainActor.run { self?.publish(category, result) }
                    }
                }
            }

            let catalog = await catalogTask.value
            guard !Task.isCancelled else { return }
            await MainActor.run {
                self?.appCatalog = catalog
                self?.dataVersion += 1
                withAnimation(.smooth(duration: 0.4)) {
                    self?.isScanning = false
                    self?.hasScanned = true
                    self?.status = ""
                    self?.blockedFolders = DiskScanner.blocked.read()
                }
                self?.persistSnapshot()
            }
        }
    }

    func removeTrashed(urls: Set<URL>) {
        let paths = Set(urls.map(\.path))
        withAnimation(.smooth(duration: 0.3)) {
            for category in Category.allCases where category != .overview {
                if let existing = items[category] {
                    let updated = existing.filter { !paths.contains($0.url.path) }
                    items[category] = updated
                    totals[category] = updated.reduce(0) { $0 + $1.size }
                }
            }

            let removed = indexResult.items.filter { paths.contains($0.url.path) }
            if !removed.isEmpty {
                indexResult.items.removeAll { paths.contains($0.url.path) }
                for item in removed {
                    let kind = item.fileKind
                    indexResult.bytesByKind[kind] = max(0, (indexResult.bytesByKind[kind] ?? 0) - item.size)
                    indexResult.countByKind[kind] = max(0, (indexResult.countByKind[kind] ?? 0) - 1)
                    indexResult.scannedCount = max(0, indexResult.scannedCount - 1)
                    indexResult.scannedBytes = max(0, indexResult.scannedBytes - item.size)
                }
            }
            disk = DiskInfo.read()
        }
        rebuildMergedApplications()
        dataVersion += 1
        persistSnapshot()
    }

    private func publish(_ category: Category, _ result: [StorageItem]) {
        withAnimation(.smooth(duration: 0.6)) {
            items[category] = result
            totals[category] = result.reduce(0) { $0 + $1.size }
            if category == .applications { rebuildMergedApplications() }
            blockedFolders = DiskScanner.blocked.read()
            dataVersion += 1
        }
    }
}

// MARK: - Reusable views

enum IconCache {
    private static let cache = NSCache<NSString, NSImage>()
    static func icon(for path: String) -> NSImage {
        if let hit = cache.object(forKey: path as NSString) { return hit }
        let img = NSWorkspace.shared.icon(forFile: path)
        cache.setObject(img, forKey: path as NSString)
        return img
    }
}

struct FileIcon: View {
    let path: String
    var size: CGFloat = 20
    var body: some View {
        Image(nsImage: IconCache.icon(for: path))
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
    }
}

struct StorageBar: View {
    let segments: [Segment]
    let total: Int64
    var height: CGFloat = 18
    var shimmer: Bool = false

    @State private var grown = false

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                ForEach(segments) { seg in
                    let w = total > 0 ? geo.size.width * CGFloat(seg.bytes) / CGFloat(total) : 0
                    Rectangle()
                        .fill(seg.color)
                        .frame(width: grown ? max(0, w) : 0)
                        .overlay(alignment: .trailing) {
                            if w > 3 { Rectangle().fill(Color.white).frame(width: 1) }
                        }
                }
                Spacer(minLength: 0)
            }
        }
        .frame(height: height)
        .background(Color.black.opacity(0.07))
        .modifier(Shimmer(active: shimmer))
        .clipShape(Capsule())
        .animation(.smooth(duration: 0.9), value: grown)
        .animation(.smooth(duration: 0.7), value: segments.map(\.bytes))
        .onAppear { grown = true }
    }
}

struct UsageBar: View {
    let fraction: Double
    let color: Color
    @State private var shown = false

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.black.opacity(0.07))
                Capsule().fill(color).frame(width: shown ? max(3, geo.size.width * fraction) : 3)
            }
        }
        .frame(height: 6)
        .onAppear { withAnimation(.smooth(duration: 0.7)) { shown = true } }
    }
}

/// Shown when macOS (or App Sandbox) is hiding folders from the app.
struct AccessBanner: View {
    @ObservedObject var model: StorageModel

    static func isVisible(_ model: StorageModel) -> Bool {
        model.isSandboxed || (!model.blockedFolders.isEmpty && !model.isScanning)
    }

    var body: some View {
        Group {
            if model.isSandboxed {
                banner(
                    icon: "lock.shield",
                    title: "App Sandbox is on",
                    message: "A sandboxed app can't see your personal folders. Remove “App Sandbox” in Signing & Capabilities, or grant access to your home folder.",
                    buttonTitle: "Choose Home…",
                    action: model.chooseHomeFolder
                )
            } else if !model.blockedFolders.isEmpty && !model.isScanning {
                banner(
                    icon: "hand.raised.fill",
                    title: "macOS blocked some folders",
                    message: "Couldn't read: \(model.blockedFolders.prefix(4).joined(separator: ", "))\(model.blockedFolders.count > 4 ? " and more" : ""). Click Allow on any prompts, or grant Full Disk Access (to Terminal if you launched from there), then rescan.",
                    buttonTitle: "Full Disk Access…",
                    action: model.openFullDiskAccessSettings
                )
            }
        }
    }

    private func banner(icon: String, title: String, message: String,
                        buttonTitle: String, action: @escaping () -> Void) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(Theme.caches)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.callout.weight(.semibold))
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            VStack(spacing: 6) {
                Button(buttonTitle, action: action)
                Button("Rescan") { model.scan() }
                    .disabled(model.isScanning)
            }
            .controlSize(.small)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.warning))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Theme.caches.opacity(0.35)))
    }
}

// MARK: - Sidebar (plain stack, no NavigationSplitView / List)

struct SidebarView: View {
    @ObservedObject var model: StorageModel
    let selection: NavDestination
    let onSelect: (NavDestination) -> Void

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    sectionTitle("Storage")
                    row(.overview)
                    row(.allFiles)
                    row(.folders)

                    sectionTitle("File Types").padding(.top, 10)
                    ForEach(FileKind.allCases) { kind in
                        row(.fileKind(kind))
                    }

                    sectionTitle("Clean Up").padding(.top, 10)
                    row(.duplicates)
                    row(.oldDownloads)
                    if model.scanLocation.isWholeMac {
                        row(.caches)
                        row(.screenshots)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.top, 12)
                .padding(.bottom, 12)
            }
            footer
        }
        .background(Theme.sidebarFill)
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.bottom, 2)
    }

    private func row(_ dest: NavDestination) -> some View {
        let selected = dest == selection
        let bytes = model.totalBytes(for: dest)
        return Button { onSelect(dest) } label: {
            HStack(spacing: 8) {
                Image(systemName: dest.symbol)
                    .foregroundStyle(dest.color)
                    .frame(width: 20)
                Text(dest.sidebarTitle).lineLimit(1)
                Spacer(minLength: 4)
                if dest != .overview && dest != .folders && bytes > 0 {
                    Text(formatBytes(bytes))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: Metrics.radiusS, style: .continuous)
                .fill(selected ? Color.black.opacity(0.09) : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider()
            HStack(spacing: 6) {
                Image(systemName: "internaldrive").foregroundStyle(.secondary)
                Text(model.disk.name).font(.caption.weight(.semibold))
            }
            .padding(.horizontal, 14)
            StorageBar(segments: model.segments, total: model.overviewBarTotal, height: 6, shimmer: model.isScanning)
                .padding(.horizontal, 14)
            Text("\(formatBytes(model.disk.used)) of \(formatBytes(model.disk.total)) used")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .contentTransition(.numericText())
                .padding(.horizontal, 14)
        }
        .padding(.bottom, 12)
    }
}

// MARK: - Header bar (replaces the NSToolbar)

struct HeaderBar: View {
    @ObservedObject var model: StorageModel
    let destination: NavDestination
    let subtitle: String
    @Binding var search: String
    let canGoBack: Bool
    let canGoForward: Bool
    let onBack: () -> Void
    let onForward: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 2) {
                Button(action: onBack) { Image(systemName: "chevron.left") }
                    .disabled(!canGoBack)
                    .help("Back")
                Button(action: onForward) { Image(systemName: "chevron.right") }
                    .disabled(!canGoForward)
                    .help("Forward")
            }
            .buttonStyle(.borderless)
            .controlSize(.large)

            VStack(alignment: .leading, spacing: 1) {
                Text(destination.title).font(.headline).lineLimit(1)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .contentTransition(.numericText())
            }

            Spacer(minLength: 8)

            if destination.showsSearch {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search", text: $search)
                        .textFieldStyle(.plain)
                    if !search.isEmpty {
                        Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .frame(width: 190)
                .background(Capsule().fill(Color.black.opacity(0.06)))
            }

            ScanLocationPicker(selection: model.scanLocation, isScanning: model.isScanning) { loc in
                model.selectLocation(loc)
            }

            Button { model.scan() } label: {
                Image(systemName: "arrow.clockwise")
                    .symbolEffect(.pulse, isActive: model.isScanning)
            }
            .buttonStyle(.borderless)
            .controlSize(.large)
            .disabled(model.isScanning)
            .keyboardShortcut("r", modifiers: .command)
            .help("Rescan storage")
        }
        .padding(.horizontal, 14)
        .frame(height: Metrics.headerHeight)
        .background(Theme.background)
    }
}

// MARK: - Overview

struct OverviewView: View {
    @ObservedObject var model: StorageModel
    var onSelect: (NavDestination) -> Void

    @StateObject private var quickLook = QuickLookCoordinator()
    @State private var reviewTargets: [StorageItem] = []
    @State private var showReview = false
    @State private var failureText = ""
    @State private var showFailure = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if AccessBanner.isVisible(model) {
                    AccessBanner(model: model)
                }

                if model.isScanning {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(model.status)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .contentTransition(.opacity)
                    }
                }

                header.reveal(0)

                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 12) {
                    ForEach(Array(FileKind.allCases.enumerated()), id: \.element.id) { idx, kind in
                        let dest = NavDestination.fileKind(kind)
                        CategoryCard(destination: dest,
                                     bytes: model.totalBytes(for: dest),
                                     count: model.itemCount(for: dest)) { onSelect(dest) }
                            .reveal(idx + 1)
                    }
                }

                biggest

                ScanSummaryFooter(
                    itemCount: model.isScanning ? model.liveScannedCount : model.indexResult.scannedCount,
                    bytes: model.indexResult.scannedBytes,
                    isScanning: model.isScanning,
                    onRescan: { model.scan() }
                )
            }
            .padding(Metrics.spacingL)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(Theme.background)
        .filePreview(quickLook)
        .sheet(isPresented: $showReview) {
            ReviewSelectionSheet(items: reviewTargets, onConfirm: trash)
        }
        .alert("Couldn't move some items", isPresented: $showFailure) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(failureText)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Image(systemName: model.scanLocation.isWholeMac ? "internaldrive.fill" : model.scanLocation.symbol)
                    .font(.system(size: 30))
                    .foregroundStyle(LinearGradient(colors: [Color(white: 0.80), Color(white: 0.55)],
                                                    startPoint: .top, endPoint: .bottom))
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.scanLocation.isWholeMac ? model.disk.name : model.scanLocation.title)
                        .font(.title3.weight(.semibold))
                    Text(model.scanLocation.isWholeMac
                         ? "\(formatBytes(model.disk.used)) of \(formatBytes(model.disk.total)) used"
                         : "\(formatBytes(model.indexResult.scannedBytes)) across \(model.indexResult.scannedCount.formatted()) item\(model.indexResult.scannedCount == 1 ? "" : "s")")
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(formatBytes(model.disk.free))
                        .font(.title3.weight(.semibold))
                        .contentTransition(.numericText())
                    Text("available").foregroundStyle(.secondary)
                }
            }
            StorageBar(segments: model.segments, total: model.overviewBarTotal, height: 18, shimmer: model.isScanning)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .topLeading), count: 4),
                      alignment: .leading, spacing: 10) {
                ForEach(model.segments) { s in
                    legendItem(color: s.color, title: s.title, bytes: s.bytes)
                }
                if model.scanLocation.isWholeMac {
                    legendItem(color: Color.black.opacity(0.10), title: "Available", bytes: model.disk.free)
                }
            }
        }
        .card(padding: 14)
    }

    private func legendItem(color: Color, title: String, bytes: Int64) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Circle().fill(color).frame(width: 8, height: 8).padding(.top, 4)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.caption).lineLimit(1)
                Text(formatBytes(bytes))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var biggest: some View {
        let list = model.biggestItems(limit: 5)
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Largest files").font(.headline)
                VStack(spacing: 0) {
                    ForEach(list) { item in
                        BiggestRow(
                            item: item,
                            showDivider: true,
                            onPreview: { quickLook.preview(item) },
                            onReveal: { FileActions.reveal([item.url]) },
                            onTrash: {
                                reviewTargets = [item]
                                showReview = true
                            },
                            onOpen: { onSelect(.fileKind(item.fileKind)) }
                        )
                    }
                    Button { onSelect(.allFiles) } label: {
                        HStack {
                            Text("View all files").font(.callout.weight(.medium))
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .card()
            }
            .reveal(7)
        }
    }

    private func trash(_ items: [StorageItem]) {
        let outcome = TrashService.trash(items)
        if !outcome.trashed.isEmpty {
            model.removeTrashed(urls: outcome.trashed)
        }
        if !outcome.failures.isEmpty {
            failureText = outcome.failures.joined(separator: "\n")
            showFailure = true
        }
    }
}

struct BiggestRow: View {
    let item: StorageItem
    let showDivider: Bool
    let onPreview: () -> Void
    let onReveal: () -> Void
    let onTrash: () -> Void
    let onOpen: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                FileIcon(path: item.iconPath, size: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.name).lineLimit(1)
                    Text(item.subtitle.isEmpty ? item.fileKind.title : item.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Text(formatBytes(item.size))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
            }
            .padding(.trailing, Layout.actionsColumn)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
            .onTapGesture(perform: onOpen)
            .hoverActions { RowActions(onPreview: onPreview, onReveal: onReveal, onTrash: onTrash) }
            if showDivider { Divider().padding(.leading, 52) }
        }
    }
}

struct CategoryCard: View {
    let destination: NavDestination
    let bytes: Int64
    let count: Int
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: destination.symbol)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 32, height: 32)
                        .background(RoundedRectangle(cornerRadius: Metrics.radiusS, style: .continuous)
                            .fill(destination.color.gradient))
                        .scaleEffect(hovering ? 1.08 : 1)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .offset(x: hovering ? 3 : 0)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(destination.sidebarTitle)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Text(formatBytes(bytes))
                        .font(.title3.weight(.semibold))
                        .contentTransition(.numericText())
                    Text("\(count.formatted()) item\(count == 1 ? "" : "s")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                }
            }
            .padding(Metrics.spacingM)
            .frame(maxWidth: .infinity, alignment: .leading)
            .card()
            .shadow(color: .black.opacity(hovering ? 0.10 : 0), radius: hovering ? 12 : 0, y: hovering ? 5 : 0)
            .scaleEffect(hovering ? 1.015 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .help(destination.blurb)
        .onHover { h in withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) { hovering = h } }
    }
}

// MARK: - File list detail (All Files, FileKind, Caches, Screenshots)

enum SortKey { case name, size, kind, modified }

struct ItemRow: View {
    let item: StorageItem
    let index: Int
    let maxSize: Double
    let color: Color
    let selected: Bool
    var onPreview: (() -> Void)? = nil
    var onReveal: () -> Void
    var onTrash: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: Metrics.spacingS) {
                FileIcon(path: item.iconPath, size: 26)
                VStack(alignment: .leading, spacing: 0) {
                    Text(item.name).lineLimit(1)
                    if !item.subtitle.isEmpty {
                        Text(item.subtitle)
                            .font(.caption)
                            .foregroundStyle(selected ? .primary : .secondary)
                            .lineLimit(1)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .leading, spacing: 3) {
                Text(formatBytes(item.size)).monospacedDigit().lineLimit(1)
                UsageBar(fraction: Double(item.size) / maxSize, color: color)
            }
            .frame(width: Layout.sizeColumn - 20, alignment: .leading)
            .padding(.trailing, 20)

            Text(item.kind)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(width: Layout.kindColumn, alignment: .leading)

            Text(item.modified.map { $0.formatted(date: .abbreviated, time: .omitted) } ?? "—")
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(width: Layout.modifiedColumn, alignment: .leading)
        }
        .padding(.trailing, Layout.actionsColumn)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: Metrics.radiusS, style: .continuous)
                .fill(selected ? Theme.accent.opacity(0.18)
                               : (index % 2 == 0 ? Color.black.opacity(0.035) : Color.clear))
        )
        .contentShape(Rectangle())
        .hoverActions { RowActions(onPreview: onPreview, onReveal: onReveal, onTrash: onTrash) }
    }
}

struct FileListView: View {
    let destination: NavDestination
    @ObservedObject var model: StorageModel
    let search: String

    @AppStorage("fileList.groupByApp") private var groupByApp = false
    @StateObject private var quickLook = QuickLookCoordinator()
    @State private var selectionAnchor: String?
    @State private var selection = Set<StorageItem.ID>()
    @State private var collapsedGroups = Set<String>()
    @State private var cachedGroups: [AppGroup] = []
    @State private var groupedFor: GroupingTrigger?
    @State private var sortKey: SortKey = .size
    @State private var ascending = false
    @State private var reviewTargets: [StorageItem] = []
    @State private var showReview = false
    @State private var showError = false
    @State private var errorText = ""
    @State private var filter = AdvancedFilter()
    @State private var toast: String?
    @State private var toastTask: Task<Void, Never>?

    private struct GroupingTrigger: Equatable {
        let active: Bool
        let destination: NavDestination
        let search: String
        let sortKey: SortKey
        let ascending: Bool
        let dataVersion: Int
        let filter: AdvancedFilter
    }

    private var isGrouped: Bool {
        groupByApp && destination.supportsAppGrouping
    }

    private var groupingTrigger: GroupingTrigger {
        GroupingTrigger(active: isGrouped,
                        destination: destination,
                        search: search,
                        sortKey: sortKey,
                        ascending: ascending,
                        dataVersion: model.dataVersion,
                        filter: filter)
    }

    private var allItems: [StorageItem] { model.items(for: destination) }

    private var filteredItems: [StorageItem] {
        var list = allItems
        let q = search.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty {
            list = list.filter {
                $0.name.localizedCaseInsensitiveContains(q) ||
                $0.subtitle.localizedCaseInsensitiveContains(q) ||
                $0.kind.localizedCaseInsensitiveContains(q)
            }
        }
        if filter.isActive {
            list = list.filter { filter.matches($0) }
        }
        return list
    }

    private var rows: [StorageItem] {
        var list = filteredItems
        list.sort { AppGrouper.compareItems($0, $1, key: sortKey, ascending: ascending) }
        return list
    }

    var body: some View {
        let data = rows
        let ready = !isGrouped || groupedFor == groupingTrigger
        let selected = ready && !selection.isEmpty ? data.filter { selection.contains($0.id) } : []
        let maxItemSize = Double(max(data.map(\.size).max() ?? 1, 1))
        VStack(spacing: 0) {
            if AccessBanner.isVisible(model) {
                AccessBanner(model: model)
                    .padding(.horizontal, 14)
                    .padding(.top, 10)
                    .padding(.bottom, 4)
            }

            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: Metrics.spacingM) {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "info.circle")
                        Text(destination.note).fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    if destination.supportsAppGrouping {
                        GroupByAppToggle(isOn: $groupByApp)
                    }
                }
                FilterBar(filter: $filter)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            Divider()

            if data.isEmpty {
                emptyState
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                columnHeader
                Divider()
                if isGrouped {
                    if !ready {
                        VStack(spacing: 8) {
                            ProgressView()
                            Text("Grouping by app…")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        groupedList(cachedGroups, maxItemSize: maxItemSize)
                    }
                } else {
                    list(data, maxItemSize: maxItemSize)
                }
            }

            statusBar(data, selected: selected, groupCount: isGrouped ? cachedGroups.count : 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
        .onChange(of: data.map(\.id)) { _, ids in
            selection.formIntersection(ids)
        }
        .task(id: groupingTrigger) {
            let trigger = groupingTrigger
            guard isGrouped else {
                cachedGroups = []
                groupedFor = nil
                return
            }
            let itemsSnapshot = data
            let catalog = model.appCatalog
            let key = sortKey
            let asc = ascending
            let inspectQuarantine = destination != .caches
            let result = await Task.detached(priority: .userInitiated) {
                AppGrouper.group(itemsSnapshot,
                                 catalog: catalog,
                                 sortKey: key,
                                 ascending: asc,
                                 inspectQuarantine: inspectQuarantine)
            }.value
            guard !Task.isCancelled else { return }
            withAnimation(.smooth(duration: 0.2)) {
                cachedGroups = result
                groupedFor = trigger
                for group in result where collapsedGroups.contains(group.id) {
                    selection.subtract(group.items.map(\.id))
                }
            }
        }
        .filePreview(quickLook)
        .sheet(isPresented: $showReview) {
            ReviewSelectionSheet(items: reviewTargets, onConfirm: trash)
        }
        .alert("Couldn't move some items", isPresented: $showError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorText)
        }
        .overlay(alignment: .bottom) {
            if !selected.isEmpty {
                BatchActionBar(items: selected,
                               onClear: { withAnimation(.smooth(duration: 0.2)) { selection.removeAll() } },
                               onMoved: { urls in
                                   selection.subtract(urls.map(\.path))
                                   model.removeTrashed(urls: urls)
                               },
                               onToast: showToast)
                    .padding(.horizontal, 16)
                    .padding(.bottom, Metrics.statusBarHeight + 10)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .overlay(alignment: .top) {
            if let toast {
                ToastBanner(text: toast)
                    .padding(.top, 10)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.smooth(duration: 0.22), value: selection.isEmpty)
    }

    // MARK: column header

    private var columnHeader: some View {
        HStack(spacing: 0) {
            headerButton("Name", .name)
                .frame(maxWidth: .infinity, alignment: .leading)
            headerButton("Size", .size)
                .frame(width: Layout.sizeColumn, alignment: .leading)
            headerButton("Kind", .kind)
                .frame(width: Layout.kindColumn, alignment: .leading)
            headerButton("Modified", .modified)
                .frame(width: Layout.modifiedColumn, alignment: .leading)
        }
        .padding(.trailing, Layout.actionsColumn)
        .padding(.horizontal, 18)
        .padding(.vertical, 6)
        .background(Theme.background)
    }

    private func headerButton(_ title: String, _ key: SortKey) -> some View {
        Button {
            if sortKey == key { ascending.toggle() }
            else { sortKey = key; ascending = (key == .name || key == .kind) }
        } label: {
            HStack(spacing: 3) {
                Text(title).font(.caption.weight(.semibold))
                if sortKey == key {
                    Image(systemName: ascending ? "chevron.up" : "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                }
            }
            .foregroundStyle(sortKey == key ? Color.primary : Color.secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: flat & app-grouped lists

    private func list(_ data: [StorageItem], maxItemSize: Double) -> some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(Array(data.enumerated()), id: \.element.id) { idx, item in
                    itemRow(item, index: idx, maxSize: maxItemSize)
                }
            }
            .padding(.horizontal, Metrics.spacingS)
            .padding(.vertical, Metrics.spacingXS)
            .padding(.bottom, selection.isEmpty ? 0 : 54)
        }
        .focusable()
        .focusEffectDisabled()
        .onKeyPress(.space) { previewFirstSelected() }
        .onDeleteCommand {
            guard !selection.isEmpty else { return }
            requestTrash(selection)
        }
    }

    private func groupedList(_ groups: [AppGroup], maxItemSize: Double) -> some View {
        let maxGroupSize = Double(max(groups.map(\.totalSize).max() ?? 1, 1))
        return ScrollView {
            LazyVStack(spacing: Metrics.spacingM) {
                ForEach(groups) { group in
                    let collapsed = collapsedGroups.contains(group.id)
                    VStack(spacing: 0) {
                        appGroupHeader(group, maxGroupSize: maxGroupSize, collapsed: collapsed)
                        if !collapsed {
                            Divider()
                            VStack(spacing: 0) {
                                ForEach(Array(group.items.enumerated()), id: \.element.id) { idx, item in
                                    itemRow(item, index: idx, maxSize: maxItemSize)
                                }
                            }
                            .padding(.vertical, Metrics.spacingXS)
                        }
                    }
                    .card()
                }
            }
            .padding(.horizontal, Metrics.spacingS)
            .padding(.vertical, Metrics.spacingS)
            .padding(.bottom, selection.isEmpty ? 0 : 54)
        }
        .focusable()
        .focusEffectDisabled()
        .onKeyPress(.space) { previewFirstSelected() }
        .onDeleteCommand {
            guard !selection.isEmpty else { return }
            requestTrash(selection)
        }
    }

    private func appGroupHeader(_ group: AppGroup, maxGroupSize: Double, collapsed: Bool) -> some View {
        Button {
            withAnimation(.smooth(duration: 0.22)) {
                if collapsed {
                    collapsedGroups.remove(group.id)
                } else {
                    collapsedGroups.insert(group.id)
                    selection.subtract(group.items.map(\.id))
                }
            }
        } label: {
            HStack(spacing: 0) {
                HStack(spacing: Metrics.spacingS) {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(collapsed ? -90 : 0))
                        .frame(width: 14)

                    if let iconPath = group.iconPath {
                        FileIcon(path: iconPath, size: 22)
                    } else {
                        Image(systemName: group.fallbackSymbol)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(group.isUnassigned ? .secondary : destination.color)
                            .frame(width: 22, height: 22)
                            .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.black.opacity(0.06)))
                    }

                    Text(group.name)
                        .font(.callout.weight(.semibold))
                        .lineLimit(1)

                    Text("\(group.items.count) item\(group.items.count == 1 ? "" : "s")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.black.opacity(0.05)))
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .leading, spacing: 3) {
                    Text(formatBytes(group.totalSize))
                        .font(.callout.weight(.semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                    UsageBar(fraction: Double(group.totalSize) / maxGroupSize, color: destination.color)
                }
                .frame(width: Layout.sizeColumn - 20, alignment: .leading)
                .padding(.trailing, 20)

                Text(group.kindLabel)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .frame(width: Layout.kindColumn, alignment: .leading)

                Text(group.latestModified > .distantPast
                     ? group.latestModified.formatted(date: .abbreviated, time: .omitted)
                     : "—")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .frame(width: Layout.modifiedColumn, alignment: .leading)
            }
            .padding(.trailing, Layout.actionsColumn)
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Select All in \(group.name)") {
                collapsedGroups.remove(group.id)
                selection.formUnion(group.items.map(\.id))
            }
            Button("Reveal All in Finder") {
                FileActions.reveal(group.items.map(\.url))
            }
            Divider()
            Button("Move All to Trash…", role: .destructive) {
                reviewTargets = group.items
                showReview = !reviewTargets.isEmpty
            }
        }
    }

    private func itemRow(_ item: StorageItem, index: Int, maxSize: Double) -> some View {
        ItemRow(item: item,
                index: index,
                maxSize: maxSize,
                color: destination.color,
                selected: selection.contains(item.id),
                onPreview: destination == .caches ? nil : { quickLook.preview(item) },
                onReveal: { FileActions.reveal([item.url]) },
                onTrash: { requestTrash([item.id]) })
            .onTapGesture(count: 2) { FileActions.reveal([item.url]) }
            .onTapGesture { click(item) }
            .contextMenu {
                let ids = selection.contains(item.id) ? selection : [item.id]
                if destination != .caches {
                    Button("Quick Look") { quickLook.preview(item) }
                }
                Button("Reveal in Finder") { FileActions.reveal(urls(for: ids)) }
                Button("Copy Path") { FileActions.copyPaths(urls(for: ids)) }
                Divider()
                Button("Move to Trash…", role: .destructive) { requestTrash(ids) }
            }
    }

    private func previewFirstSelected() -> KeyPress.Result {
        guard destination != .caches,
              let id = selection.first,
              let item = allItems.first(where: { $0.id == id }) else { return .ignored }
        quickLook.preview(item)
        return .handled
    }

    private func urls(for ids: Set<StorageItem.ID>) -> [URL] {
        filteredItems.filter { ids.contains($0.id) }.map(\.url)
    }

    private func click(_ item: StorageItem) {
        var order: [String] {
            guard isGrouped else { return rows.map(\.id) }
            return cachedGroups.filter { !collapsedGroups.contains($0.id) }.flatMap { $0.items.map(\.id) }
        }
        selection.select(item.id, anchor: &selectionAnchor, order: order)
    }

    // MARK: empty state

    @ViewBuilder
    private var emptyState: some View {
        if model.isScanning && allItems.isEmpty {
            VStack(spacing: 10) {
                ProgressView()
                Text(model.status)
                    .foregroundStyle(.secondary)
                    .contentTransition(.opacity)
            }
        } else if filter.isActive {
            ContentUnavailableView {
                Label("No matching files", systemImage: "line.3.horizontal.decrease.circle")
            } description: {
                Text("Try a broader search or clear your filters.")
            } actions: {
                Button("Clear filters") { filter.reset() }
            }
        } else if !search.trimmingCharacters(in: .whitespaces).isEmpty {
            ContentUnavailableView.search(text: search)
        } else {
            ContentUnavailableView {
                Label("Nothing found", systemImage: destination.symbol)
            } description: {
                Text("No items were found for \(destination.title) in this location.")
            }
        }
    }

    // MARK: status / path bar

    private func statusBar(_ data: [StorageItem], selected: [StorageItem], groupCount: Int) -> some View {
        let filterSuffix = filter.isActive ? " · filtered from \(allItems.count)" : ""
        let itemWord = data.count == 1 ? "item" : "items"
        let summary: String
        if selected.isEmpty {
            let totalText = formatBytes(data.reduce(0) { $0 + $1.size })
            if isGrouped && groupCount > 0 {
                summary = "\(groupCount) group\(groupCount == 1 ? "" : "s") · \(data.count) \(itemWord), \(totalText)\(filterSuffix)"
            } else {
                summary = "\(data.count) \(itemWord), \(totalText)\(filterSuffix)"
            }
        } else {
            summary = "\(selected.count) of \(data.count) selected, \(formatBytes(selected.reduce(0) { $0 + $1.size }))"
        }
        return VStack(spacing: 0) {
            Divider()
            HStack(spacing: 10) {
                Text(summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
                Spacer()
                if selected.count == 1, let item = selected.first {
                    HStack(spacing: 5) {
                        Image(systemName: "internaldrive").font(.caption)
                        Text(pathString(item.url))
                            .font(.caption)
                            .lineLimit(1)
                            .truncationMode(.head)
                    }
                    .foregroundStyle(.secondary)
                }
                if !selected.isEmpty {
                    Button("Move \(selected.count) to Trash…") { requestTrash(Set(selected.map(\.id))) }
                        .buttonStyle(SecondaryButtonStyle(compact: true))
                }
            }
            .padding(.horizontal, 14)
            .frame(height: Metrics.statusBarHeight)
            .background(Theme.background)
        }
    }

    private func pathString(_ url: URL) -> String {
        ([model.disk.name] + url.pathComponents.dropFirst()).joined(separator: " › ")
    }

    private func showToast(_ text: String) {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { toast = text }
        toastTask?.cancel()
        toastTask = Task {
            try? await Task.sleep(for: .seconds(2.6))
            guard !Task.isCancelled else { return }
            withAnimation(.smooth(duration: 0.3)) { toast = nil }
        }
    }

    // MARK: actions

    private func requestTrash(_ ids: Set<StorageItem.ID>) {
        reviewTargets = filteredItems.filter { ids.contains($0.id) }
        showReview = !reviewTargets.isEmpty
    }

    private func trash(_ items: [StorageItem]) {
        let outcome = TrashService.trash(items)
        selection.subtract(outcome.trashed.map(\.path))
        if !outcome.trashed.isEmpty {
            model.removeTrashed(urls: outcome.trashed)
        }
        if !outcome.failures.isEmpty {
            errorText = outcome.failures.joined(separator: "\n")
            showError = true
        }
    }
}

// MARK: - Root view

struct ContentView: View {
    @AppStorage("onboarding.completed") private var onboardingCompleted = false

    @StateObject private var model = StorageModel()
    @State private var selection: NavDestination = .overview
    @State private var search = ""
    @State private var back: [NavDestination] = []
    @State private var forward: [NavDestination] = []

    var body: some View {
        Group {
            if !onboardingCompleted {
                OnboardingView {
                    withAnimation(.smooth(duration: 0.4)) {
                        onboardingCompleted = true
                    }
                }
            } else {
                mainWorkspace
                    .onAppear {
                        model.startIfNeeded()
                    }
            }
        }
        .frame(minWidth: Layout.minWidth, idealWidth: Layout.defaultWidth,
               minHeight: Layout.minHeight, idealHeight: Layout.defaultHeight)
        .background(Theme.background)
        .navigationTitle("Diskly")
        .preferredColorScheme(.light)
    }

    private var mainWorkspace: some View {
        HStack(spacing: 0) {
            SidebarView(model: model, selection: selection, onSelect: select)
                .frame(width: Layout.sidebarWidth)
                .frame(maxHeight: .infinity)

            Divider()

            VStack(spacing: 0) {
                HeaderBar(model: model,
                          destination: selection,
                          subtitle: subtitle,
                          search: $search,
                          canGoBack: !back.isEmpty,
                          canGoForward: !forward.isEmpty,
                          onBack: goBack,
                          onForward: goForward)
                Divider()
                detail
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onChange(of: model.scanLocation) { _, loc in
            if !loc.isWholeMac && (selection == .caches || selection == .screenshots) {
                selection = .overview
            }
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch selection {
        case .overview:
            OverviewView(model: model, onSelect: select)
        case .folders:
            FolderBrowserView(root: model.scanLocation.url, diskName: model.disk.name) { trashed in
                model.removeTrashed(urls: trashed)
            }
            .id(model.scanLocation)
        case .duplicates:
            DuplicatesView(model: model)
        case .oldDownloads:
            OldDownloadsView(model: model)
        default:
            FileListView(destination: selection, model: model, search: search)
                .id(selection)
        }
    }

    private var subtitle: String {
        switch selection {
        case .overview:
            if model.scanLocation.isWholeMac {
                return "\(formatBytes(model.disk.used)) of \(formatBytes(model.disk.total)) used"
            }
            return "\(model.scanLocation.title) · \(formatBytes(model.indexResult.scannedBytes))"
        case .folders:
            return DiskScanner.abbreviate(model.scanLocation.url.path)
        case .duplicates:
            return "Find identical files and similar photos"
        case .oldDownloads:
            return "Review what's been sitting in Downloads"
        default:
            let count = model.itemCount(for: selection)
            return "\(count.formatted()) item\(count == 1 ? "" : "s") · \(formatBytes(model.totalBytes(for: selection)))"
        }
    }

    // MARK: navigation

    private func select(_ dest: NavDestination) {
        guard dest != selection else { return }
        back.append(selection)
        forward.removeAll()
        move(to: dest)
    }

    private func goBack() {
        guard let prev = back.popLast() else { return }
        forward.append(selection)
        move(to: prev)
    }

    private func goForward() {
        guard let next = forward.popLast() else { return }
        back.append(selection)
        move(to: next)
    }

    private func move(to dest: NavDestination) {
        search = ""
        selection = dest
    }
}
