//
//  AppGrouping.swift
//  Diskly
//
//  Resolves real app attribution (installed apps, caches, containers, matched installers,
//  screenshots, and macOS quarantine download sources) and groups/sorts items off the main thread.
//

import Foundation
import SwiftUI
import Darwin

// MARK: - App catalog & group models

nonisolated struct AppInfo: Hashable, Sendable {
    let name: String
    let path: String
    let bundleID: String?
}

nonisolated struct AppCatalog: Sendable {
    let byBundleID: [String: AppInfo]
    let byLowercasedName: [String: AppInfo]
    let byNormalizedName: [String: AppInfo]
    let sortedNameTokens: [(token: String, normalized: String, info: AppInfo)]

    static let empty = AppCatalog(byBundleID: [:],
                                  byLowercasedName: [:],
                                  byNormalizedName: [:],
                                  sortedNameTokens: [])
}

nonisolated struct AppGroup: Identifiable, Sendable {
    let id: String
    let name: String
    let kindLabel: String
    let iconPath: String?
    let fallbackSymbol: String
    let isUnassigned: Bool
    let items: [StorageItem]
    let totalSize: Int64
    let latestModified: Date
}

nonisolated enum AppGrouper {

    private static let genericTLDPrefixes: Set<String> = [
        "com", "org", "net", "io", "app", "co", "de", "uk", "me", "dev", "ai", "tv", "edu", "gov"
    ]

    private static let knownVendors: [String: String] = [
        "apple": "Apple",
        "google": "Google",
        "microsoft": "Microsoft",
        "adobe": "Adobe",
        "jetbrains": "JetBrains",
        "docker": "Docker",
        "spotify": "Spotify",
        "mozilla": "Mozilla",
        "valve": "Steam",
        "epicgames": "Epic Games",
        "figma": "Figma",
        "notion": "Notion",
        "tinyspeck": "Slack",
        "slack": "Slack",
        "discord": "Discord",
        "openai": "OpenAI",
        "anthropic": "Anthropic"
    ]

    private static let appAliases: [String: String] = [
        "vscode": "visual studio code",
        "zoom": "zoom.us",
        "chrome": "google chrome",
        "word": "microsoft word",
        "excel": "microsoft excel",
        "powerpoint": "microsoft powerpoint",
        "outlook": "microsoft outlook",
        "teams": "microsoft teams"
    ]

    private static let packageExtensions: Set<String> = [
        "dmg", "pkg", "mpkg", "xip", "zip", "tar", "gz", "tgz", "7z", "rar", "iso"
    ]

    private static let ignoredQuarantineAgents: Set<String> = [
        "finder", "loginwindow", "launchd", "archive utility"
    ]

    nonisolated static func normalize(_ text: String) -> String {
        String(text.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }

    static func buildCatalog() -> AppCatalog {
        let fm = DiskScanner.fm
        let roots = [
            URL(fileURLWithPath: "/Applications"),
            URL(fileURLWithPath: "/System/Applications"),
            URL(fileURLWithPath: "/System/Applications/Utilities"),
            URL(fileURLWithPath: "/System/Cryptexes/App/System/Applications"),
            URL(fileURLWithPath: "/System/Volumes/Preboot/Cryptexes/App/System/Applications"),
            DiskScanner.home.appendingPathComponent("Applications")
        ]
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isPackageKey]
        var byBundleID: [String: AppInfo] = [:]
        var byName: [String: AppInfo] = [:]
        var byNormalized: [String: AppInfo] = [:]

        for root in roots {
            guard let en = fm.enumerator(at: root,
                                         includingPropertiesForKeys: Array(keys),
                                         options: [.skipsHiddenFiles, .skipsPackageDescendants],
                                         errorHandler: { _, _ in true }) else { continue }
            while let obj = en.nextObject() {
                guard let u = obj as? URL else { continue }
                if u.pathExtension == "app" {
                    let name = DiskScanner.prettyName(u)
                    let bundleID = Bundle(url: u)?.bundleIdentifier
                    let info = AppInfo(name: name, path: u.path, bundleID: bundleID)
                    if let bundleID, byBundleID[bundleID] == nil {
                        byBundleID[bundleID] = info
                    }
                    let lowered = name.lowercased()
                    if byName[lowered] == nil {
                        byName[lowered] = info
                    }
                    let norm = normalize(name)
                    if norm.count >= 4, byNormalized[norm] == nil {
                        byNormalized[norm] = info
                    }
                    en.skipDescendants()
                } else if en.level >= 3 {
                    en.skipDescendants()
                }
            }
        }

        let tokens = byName
            .filter { $0.key.count >= 4 }
            .map { (token: $0.key, normalized: normalize($0.key), info: $0.value) }
            .sorted { $0.normalized.count > $1.normalized.count }

        return AppCatalog(byBundleID: byBundleID,
                          byLowercasedName: byName,
                          byNormalizedName: byNormalized,
                          sortedNameTokens: tokens)
    }

    private struct ResolvedKey {
        let id: String
        let name: String
        let kindLabel: String
        let iconPath: String?
        let fallbackSymbol: String
        let isUnassigned: Bool
    }

    /// Groups and sorts `items` by real app attribution. Safe to call from a background task.
    static func group(_ items: [StorageItem],
                      catalog: AppCatalog,
                      sortKey: SortKey,
                      ascending: Bool,
                      inspectQuarantine: Bool = true) -> [AppGroup] {
        var buckets: [String: (meta: ResolvedKey, items: [StorageItem])] = [:]

        for item in items {
            if Task.isCancelled { return [] }
            let meta = resolve(item, catalog: catalog, inspectQuarantine: inspectQuarantine)
            if var existing = buckets[meta.id] {
                existing.items.append(item)
                buckets[meta.id] = existing
            } else {
                buckets[meta.id] = (meta, [item])
            }
        }

        let groups: [AppGroup] = buckets.values.map { bucket in
            let sortedItems = bucket.items.sorted { a, b in
                compareItems(a, b, key: sortKey, ascending: ascending)
            }
            let totalSize = sortedItems.reduce(Int64(0)) { $0 + $1.size }
            let latest = sortedItems.map(\.modifiedSort).max() ?? .distantPast
            return AppGroup(
                id: bucket.meta.id,
                name: bucket.meta.name,
                kindLabel: bucket.meta.kindLabel,
                iconPath: bucket.meta.iconPath,
                fallbackSymbol: bucket.meta.fallbackSymbol,
                isUnassigned: bucket.meta.isUnassigned,
                items: sortedItems,
                totalSize: totalSize,
                latestModified: latest
            )
        }

        return groups.sorted { a, b in
            if a.isUnassigned != b.isUnassigned {
                return !a.isUnassigned
            }
            let result: Bool
            switch sortKey {
            case .name:
                result = a.name.localizedStandardCompare(b.name) == .orderedAscending
            case .kind:
                let cmp = a.kindLabel.localizedStandardCompare(b.kindLabel)
                result = cmp == .orderedAscending
                    || (cmp == .orderedSame && a.name.localizedStandardCompare(b.name) == .orderedAscending)
            case .size:
                if a.totalSize != b.totalSize {
                    result = a.totalSize < b.totalSize
                } else {
                    return a.name.localizedStandardCompare(b.name) == .orderedAscending
                }
            case .modified:
                if a.latestModified != b.latestModified {
                    result = a.latestModified < b.latestModified
                } else {
                    return a.name.localizedStandardCompare(b.name) == .orderedAscending
                }
            }
            return ascending ? result : !result
        }
    }

    static func compareItems(_ a: StorageItem, _ b: StorageItem, key: SortKey, ascending: Bool) -> Bool {
        let result: Bool
        switch key {
        case .name:     result = a.name.localizedStandardCompare(b.name) == .orderedAscending
        case .size:     result = a.size < b.size
        case .kind:     result = a.kind.localizedStandardCompare(b.kind) == .orderedAscending
        case .modified: result = a.modifiedSort < b.modifiedSort
        }
        return ascending ? result : !result
    }

    // MARK: - Real app attribution (no extension-opener guessing)

    private static func resolve(_ item: StorageItem,
                                catalog: AppCatalog,
                                inspectQuarantine: Bool) -> ResolvedKey {
        let ext = item.url.pathExtension.lowercased()

        // 1. Item itself is an .app bundle
        if ext == "app" {
            let name = DiskScanner.prettyName(item.url)
            return ResolvedKey(id: "app:\(item.url.path)",
                               name: name,
                               kindLabel: "Application",
                               iconPath: item.url.path,
                               fallbackSymbol: "app.fill",
                               isUnassigned: false)
        }

        // 2. Item already carries a resolved .app icon (e.g. Caches, Xcode DerivedData)
        if item.iconPath.hasSuffix(".app") {
            let appURL = URL(fileURLWithPath: item.iconPath)
            let name = DiskScanner.prettyName(appURL)
            let isCache = item.subtitle.localizedCaseInsensitiveContains("cache")
            return ResolvedKey(id: "app:\(appURL.path)",
                               name: name,
                               kindLabel: isCache ? "App Cache" : "App Data",
                               iconPath: appURL.path,
                               fallbackSymbol: "app.fill",
                               isUnassigned: false)
        }

        // 3. Screenshots & Screen Recordings
        let isShotPrefix = DiskScanner.shotPrefixes.contains { item.name.hasPrefix($0) }
        if item.kind == "Screenshot" || item.kind == "Screen Recording" || isShotPrefix {
            if item.name.hasPrefix("Simulator") {
                let simPath = "/Applications/Xcode.app/Contents/Developer/Applications/Simulator.app"
                let hasSim = DiskScanner.fm.fileExists(atPath: simPath)
                return ResolvedKey(id: "tool:simulator",
                                   name: "Simulator",
                                   kindLabel: "Captures",
                                   iconPath: hasSim ? simPath : nil,
                                   fallbackSymbol: "iphone",
                                   isUnassigned: false)
            }
            let screenshotApp = "/System/Applications/Utilities/Screenshot.app"
            let hasApp = DiskScanner.fm.fileExists(atPath: screenshotApp)
            return ResolvedKey(id: "tool:screenshot",
                               name: "Screenshots",
                               kindLabel: "Captures",
                               iconPath: hasApp ? screenshotApp : nil,
                               fallbackSymbol: "camera.viewfinder",
                               isUnassigned: false)
        }

        // 4. App-scoped folders in path (Containers, Group Containers, Application Support, Caches, or ~/.../AppName/)
        if let hit = resolveFromPathComponents(item.url.pathComponents, catalog: catalog) {
            return hit
        }

        // 5. Installers & archives matched against installed app names (e.g. GoogleChrome.dmg, Slack-4.40.dmg)
        if packageExtensions.contains(ext) {
            let base = item.url.deletingPathExtension().lastPathComponent
            if let hit = matchAppToken(in: base, catalog: catalog) {
                return ResolvedKey(id: "app:\(hit.path)",
                                   name: hit.name,
                                   kindLabel: "Installer / Archive",
                                   iconPath: hit.path,
                                   fallbackSymbol: "app.fill",
                                   isUnassigned: false)
            }
        }

        // 6. Cache & developer tool folders (unresolved Caches entries like Homebrew, npm, pip, etc.)
        if item.subtitle.localizedCaseInsensitiveContains("cache") {
            let folderName = item.url.lastPathComponent
            if let hit = resolveBundleOrFolderName(folderName, catalog: catalog, kindLabel: "App Cache") {
                return hit
            }
            return ResolvedKey(id: "cache:\(folderName.lowercased())",
                               name: item.name,
                               kindLabel: "Cache",
                               iconPath: nil,
                               fallbackSymbol: "tray.full",
                               isUnassigned: false)
        }

        // 7. Real macOS download source from com.apple.quarantine (e.g. Safari, Chrome, Slack, AirDrop)
        if inspectQuarantine, let agent = quarantineAgent(for: item.url) {
            let lowered = agent.lowercased()
            if lowered == "sharingd" {
                return ResolvedKey(id: "source:airdrop",
                                   name: "AirDrop",
                                   kindLabel: "Received via",
                                   iconPath: nil,
                                   fallbackSymbol: "antenna.radiowaves.left.and.right",
                                   isUnassigned: false)
            }
            if !ignoredQuarantineAgents.contains(lowered) {
                if let hit = lookupInstalledApp(named: agent, catalog: catalog) {
                    return ResolvedKey(id: "app:\(hit.path)",
                                       name: hit.name,
                                       kindLabel: "Downloaded via",
                                       iconPath: hit.path,
                                       fallbackSymbol: "app.fill",
                                       isUnassigned: false)
                }
                return ResolvedKey(id: "source:\(lowered)",
                                   name: agent,
                                   kindLabel: "Downloaded via",
                                   iconPath: nil,
                                   fallbackSymbol: "arrow.down.app",
                                   isUnassigned: false)
            }
        }

        // 8. Standalone file with no app ownership or download source
        return ResolvedKey(id: "__other__",
                           name: "Other Files",
                           kindLabel: "Unassigned",
                           iconPath: nil,
                           fallbackSymbol: "doc.on.doc",
                           isUnassigned: true)
    }

    private static func quarantineAgent(for url: URL) -> String? {
        let attr = "com.apple.quarantine"
        return url.withUnsafeFileSystemRepresentation { fsPath in
            guard let fsPath else { return nil }
            let size = getxattr(fsPath, attr, nil, 0, 0, XATTR_NOFOLLOW)
            guard size > 0, size < 4096 else { return nil }
            var buffer = [UInt8](repeating: 0, count: size)
            let read = getxattr(fsPath, attr, &buffer, size, 0, XATTR_NOFOLLOW)
            guard read > 0 else { return nil }
            let raw = String(decoding: buffer.prefix(read), as: UTF8.self)
            let parts = raw.split(separator: ";", omittingEmptySubsequences: false)
            guard parts.count >= 3 else { return nil }
            let agent = String(parts[2]).trimmingCharacters(in: .whitespacesAndNewlines)
            return agent.isEmpty ? nil : agent
        }
    }

    private static func resolveFromPathComponents(_ components: [String], catalog: AppCatalog) -> ResolvedKey? {
        let ignoredTopFolders: Set<String> = [
            "/", "Users", "Downloads", "Desktop", "Documents", "Movies", "Pictures", "Music", "Public", "Library", "Shared"
        ]
        for (idx, comp) in components.enumerated() {
            let nextIdx = idx + 1
            if nextIdx < components.count {
                let target = components[nextIdx]
                if comp == "Containers" || comp == "Caches" {
                    if let hit = resolveBundleOrFolderName(target, catalog: catalog, kindLabel: comp == "Caches" ? "App Cache" : "App Data") {
                        return hit
                    }
                } else if comp == "Group Containers" {
                    let stripped = target.split(separator: ".", maxSplits: 1).dropFirst().first.map(String.init) ?? target
                    if let hit = resolveBundleOrFolderName(stripped, catalog: catalog, kindLabel: "App Data") {
                        return hit
                    }
                } else if comp == "Application Support" {
                    if let hit = lookupInstalledApp(named: target, catalog: catalog) {
                        return ResolvedKey(id: "app:\(hit.path)",
                                           name: hit.name,
                                           kindLabel: "App Data",
                                           iconPath: hit.path,
                                           fallbackSymbol: "app.fill",
                                           isUnassigned: false)
                    }
                }
            }

            // Parent directory inside user space named after an installed app (e.g. ~/Documents/Zoom/, ~/Movies/OBS/)
            if idx < components.count - 1, !ignoredTopFolders.contains(comp) {
                if let hit = lookupInstalledApp(named: comp, catalog: catalog) {
                    return ResolvedKey(id: "app:\(hit.path)",
                                       name: hit.name,
                                       kindLabel: "App Folder",
                                       iconPath: hit.path,
                                       fallbackSymbol: "app.fill",
                                       isUnassigned: false)
                }
            }
        }
        return nil
    }

    /// Public helpers for other analyzers (e.g. old-installer detection).
    static func installedApp(named raw: String, catalog: AppCatalog) -> AppInfo? {
        lookupInstalledApp(named: raw, catalog: catalog)
    }

    static func installerApp(named raw: String, catalog: AppCatalog) -> AppInfo? {
        matchAppToken(in: raw, catalog: catalog)
    }

    private static func lookupInstalledApp(named raw: String, catalog: AppCatalog) -> AppInfo? {
        let lowered = raw.lowercased()
        if let direct = catalog.byLowercasedName[lowered] { return direct }
        if let aliasTarget = appAliases[lowered], let aliased = catalog.byLowercasedName[aliasTarget] {
            return aliased
        }
        let norm = normalize(raw)
        if norm.count >= 4, let hit = catalog.byNormalizedName[norm] { return hit }
        return nil
    }

    private static func resolveBundleOrFolderName(_ raw: String,
                                                  catalog: AppCatalog,
                                                  kindLabel: String) -> ResolvedKey? {
        var parts = raw.split(separator: ".").map(String.init)
        while parts.count >= 3 {
            let id = parts.joined(separator: ".")
            if let hit = catalog.byBundleID[id] {
                return ResolvedKey(id: "app:\(hit.path)",
                                   name: hit.name,
                                   kindLabel: kindLabel,
                                   iconPath: hit.path,
                                   fallbackSymbol: "app.fill",
                                   isUnassigned: false)
            }
            parts.removeLast()
        }

        if let hit = lookupInstalledApp(named: raw, catalog: catalog) {
            return ResolvedKey(id: "app:\(hit.path)",
                               name: hit.name,
                               kindLabel: kindLabel,
                               iconPath: hit.path,
                               fallbackSymbol: "app.fill",
                               isUnassigned: false)
        }

        let segments = raw.split(separator: ".").map(String.init)
        if segments.count >= 3, genericTLDPrefixes.contains(segments[0].lowercased()) {
            let vendorKey = segments[1].lowercased()
            if let vendor = knownVendors[vendorKey] {
                return ResolvedKey(id: "vendor:\(vendorKey)",
                                   name: vendor,
                                   kindLabel: kindLabel,
                                   iconPath: nil,
                                   fallbackSymbol: "app.dashed",
                                   isUnassigned: false)
            }
            let product = segments[2]
            return ResolvedKey(id: "bundle:\(segments[0]).\(segments[1]).\(product)".lowercased(),
                               name: product.prefix(1).uppercased() + product.dropFirst(),
                               kindLabel: kindLabel,
                               iconPath: nil,
                               fallbackSymbol: "app.dashed",
                               isUnassigned: false)
        }

        return nil
    }

    private static func matchAppToken(in baseName: String, catalog: AppCatalog) -> AppInfo? {
        let lowered = baseName.lowercased()
        let normalizedBase = normalize(baseName)

        for (alias, appName) in appAliases {
            if lowered.hasPrefix(alias), let hit = catalog.byLowercasedName[appName] {
                return hit
            }
        }

        for entry in catalog.sortedNameTokens {
            if lowered == entry.token || normalizedBase == entry.normalized {
                return entry.info
            }
            if lowered.hasPrefix(entry.token) {
                let nextIdx = lowered.index(lowered.startIndex, offsetBy: entry.token.count)
                let nextChar = lowered[nextIdx]
                if !nextChar.isLetter && !nextChar.isNumber {
                    return entry.info
                }
            }
            if entry.normalized.count >= 5 && normalizedBase.hasPrefix(entry.normalized) {
                return entry.info
            }
        }
        return nil
    }
}

// MARK: - Toggle pill UI

struct GroupByAppToggle: View {
    @Binding var isOn: Bool
    @State private var hovering = false

    var body: some View {
        Button {
            withAnimation(.smooth(duration: 0.25)) { isOn.toggle() }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "square.stack.3d.up")
                    .font(.system(size: 11, weight: .semibold))
                Text("By App")
                    .font(.caption.weight(.medium))
            }
            .foregroundStyle(isOn ? Theme.accent : Color.primary)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(
                Capsule().fill(
                    isOn ? Theme.accent.opacity(hovering ? 0.18 : 0.13)
                         : Color.primary.opacity(hovering ? 0.10 : 0.06)
                )
            )
            .overlay(
                Capsule().stroke(isOn ? Theme.accent.opacity(0.35) : Color.clear, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hovering = h } }
        .help(isOn ? "Switch to flat list" : "Group and sort items by app")
    }
}
