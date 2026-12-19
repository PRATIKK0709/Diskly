//
//  OldDownloads.swift
//  Diskly
//
//  Reviews ~/Downloads by age and flags installers whose app is already
//  installed. Purely informational — the user decides what to keep.
//

import SwiftUI
import AppKit
import Combine
import CoreServices

// MARK: - Models

nonisolated enum DownloadAge: String, CaseIterable, Identifiable, Sendable {
    case all, month, quarter, halfYear, year

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: "Any age"
        case .month: "30+ days"
        case .quarter: "90+ days"
        case .halfYear: "6+ months"
        case .year: "1+ year"
        }
    }

    var minimumDays: Int {
        switch self {
        case .all: 0
        case .month: 30
        case .quarter: 90
        case .halfYear: 180
        case .year: 365
        }
    }
}

nonisolated struct DownloadEntry: Identifiable, Sendable {
    let item: StorageItem
    let ageDays: Int
    let lastOpened: Date?
    let isInstaller: Bool
    let matchedApp: String?
    let appInstalled: Bool

    var id: String { item.id }
    var neverOpened: Bool { lastOpened == nil }
    var openedDays: Int? {
        guard let lastOpened else { return nil }
        return max(0, Calendar.current.dateComponents([.day], from: lastOpened, to: Date()).day ?? 0)
    }
    var isOld: Bool { ageDays >= 90 }
    var isVeryOld: Bool { ageDays >= 180 }
}

nonisolated enum DownloadsAnalyzer {

    static func scan(catalog: AppCatalog) -> [DownloadEntry] {
        let fm = DiskScanner.fm
        let root = DiskScanner.downloads
        guard fm.fileExists(atPath: root.path) else { return [] }

        let keys: Set<URLResourceKey> = [
            .contentModificationDateKey, .contentAccessDateKey, .localizedTypeDescriptionKey,
            .isDirectoryKey, .isPackageKey
        ]
        let now = Date()

        return DiskScanner.children(root).compactMap { url -> DownloadEntry? in
            if Task.isCancelled { return nil }
            let values = try? url.resourceValues(forKeys: keys)
            let isDirectory = values?.isDirectory == true && values?.isPackage != true
            let size = DiskScanner.size(of: url)
            guard size > 0 else { return nil }

            let modified = values?.contentModificationDate
            let age = modified.map { max(0, Calendar.current.dateComponents([.day], from: $0, to: now).day ?? 0) } ?? 0
            let opened = lastUsed(url) ?? values?.contentAccessDate
            let ext = url.pathExtension.lowercased()
            let isInstaller = DiskScanner.installerExts.contains(ext)
            let base = url.deletingPathExtension().lastPathComponent
            let matched = isInstaller ? AppGrouper.installerApp(named: base, catalog: catalog) : nil

            let item = StorageItem(url: url,
                                   name: url.lastPathComponent,
                                   subtitle: DiskScanner.tidy(url),
                                   kind: values?.localizedTypeDescription
                                        ?? (isDirectory ? "Folder" : (isInstaller ? "Installer" : "Document")),
                                   size: size,
                                   modified: modified,
                                   iconPath: url.path,
                                   lastOpened: opened)

            return DownloadEntry(item: item,
                                 ageDays: age,
                                 lastOpened: opened,
                                 isInstaller: isInstaller,
                                 matchedApp: matched?.name,
                                 appInstalled: matched != nil)
        }
        .sorted { a, b in
            if a.ageDays != b.ageDays { return a.ageDays > b.ageDays }
            return a.item.size > b.item.size
        }
    }

    /// Spotlight's "last used" date is much closer to "opened" than the raw access date.
    private static func lastUsed(_ url: URL) -> Date? {
        guard let mdItem = MDItemCreateWithURL(nil, url as CFURL) else { return nil }
        return MDItemCopyAttribute(mdItem, kMDItemLastUsedDate) as? Date
    }
}

// MARK: - View model

@MainActor
final class OldDownloadsModel: ObservableObject {
    @Published private(set) var entries: [DownloadEntry] = []
    @Published private(set) var isScanning = false
    @Published private(set) var hasScanned = false
    @Published private(set) var status = ""

    @Published var age: DownloadAge = .all
    @Published var onlyInstalled = false
    @Published var onlyUnopened = false

    private var task: Task<Void, Never>?
    private var scannedCatalogCount = 0

    var filtered: [DownloadEntry] {
        entries.filter { entry in
            if entry.ageDays < age.minimumDays { return false }
            if onlyInstalled && !(entry.isInstaller && entry.appInstalled) { return false }
            if onlyUnopened && !entry.neverOpened { return false }
            return true
        }
    }

    var totalBytes: Int64 { entries.reduce(0) { $0 + $1.item.size } }
    var installerCount: Int { entries.filter(\.isInstaller).count }
    var installedCount: Int { entries.filter { $0.isInstaller && $0.appInstalled }.count }
    var oldCount: Int { entries.filter(\.isOld).count }
    var unopenedCount: Int { entries.filter(\.neverOpened).count }
    var reclaimableBytes: Int64 {
        entries.filter { $0.isInstaller && $0.appInstalled }.reduce(0) { $0 + $1.item.size }
    }

    func scanIfNeeded(catalog: AppCatalog) {
        if !hasScanned || (scannedCatalogCount == 0 && !catalog.byBundleID.isEmpty) {
            scan(catalog: catalog)
        }
    }

    func scan(catalog: AppCatalog) {
        guard !isScanning else { return }
        task?.cancel()
        scannedCatalogCount = catalog.byBundleID.count
        isScanning = true
        status = "Reading Downloads…"
        task = Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                DownloadsAnalyzer.scan(catalog: catalog)
            }.value
            guard !Task.isCancelled else { return }
            self?.entries = result
            self?.hasScanned = true
            self?.isScanning = false
            self?.status = ""
        }
    }

    func remove(_ urls: Set<URL>) {
        let paths = Set(urls.map(\.path))
        withAnimation(.smooth(duration: 0.3)) {
            entries.removeAll { paths.contains($0.item.url.path) }
        }
    }
}

// MARK: - View

struct OldDownloadsView: View {
    @ObservedObject var model: StorageModel
    @StateObject private var vm = OldDownloadsModel()

    @State private var selection = Set<String>()
    @State private var reviewTargets: [StorageItem] = []
    @State private var showReview = false
    @State private var toast: String?
    @State private var toastTask: Task<Void, Never>?
    @StateObject private var quickLook = QuickLookCoordinator()

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: Metrics.spacingL) {
                    header
                    filterRow
                    if vm.filtered.isEmpty {
                        emptyState
                            .frame(maxWidth: .infinity)
                            .padding(.top, 40)
                    } else {
                        LazyVStack(spacing: 6) {
                            ForEach(Array(vm.filtered.enumerated()), id: \.element.id) { index, entry in
                                row(entry, index: index)
                            }
                        }
                    }
                }
                .padding(Metrics.spacingL)
            }
            .scrollBounceBehavior(.basedOnSize)
            statusBar
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
        .filePreview(quickLook)
        .sheet(isPresented: $showReview) {
            ReviewSelectionSheet(items: reviewTargets, onConfirm: trash)
        }
        .overlay(alignment: .bottom) {
            if !selectedItems.isEmpty {
                BatchActionBar(items: selectedItems,
                               onClear: { withAnimation(.smooth(duration: 0.2)) { selection.removeAll() } },
                               onMoved: { urls in
                                   vm.remove(urls)
                                   model.removeTrashed(urls: urls)
                                   selection.removeAll()
                               },
                               onToast: showToast)
                    .padding(.horizontal, 18)
                    .padding(.bottom, Metrics.statusBarHeight + 10)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .overlay(alignment: .top) {
            if let toast {
                ToastBanner(text: toast)
                    .padding(.top, 12)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .onChange(of: vm.filtered.map(\.id)) { _, ids in
            selection.formIntersection(ids)
        }
        .task(id: model.dataVersion) {
            vm.scanIfNeeded(catalog: model.appCatalog)
        }
    }

    private var selectedItems: [StorageItem] {
        vm.filtered.filter { selection.contains($0.id) }.map(\.item)
    }

    // MARK: header

    private var header: some View {
        VStack(alignment: .leading, spacing: Metrics.spacingM) {
            HStack(alignment: .top, spacing: Metrics.spacingM) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 26))
                    .foregroundStyle(Theme.downloads.gradient)
                    .frame(width: 44, height: 44)
                    .background(RoundedRectangle(cornerRadius: Metrics.radiusM, style: .continuous)
                        .fill(Theme.downloads.opacity(0.12)))

                VStack(alignment: .leading, spacing: 3) {
                    Text("Old Downloads")
                        .font(.title3.weight(.semibold))
                    Text("Installers whose app is already installed are safe to remove. Nothing is deleted automatically.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Button {
                    vm.scan(catalog: model.appCatalog)
                } label: {
                    Label(vm.isScanning ? "Scanning…" : "Rescan", systemImage: "arrow.clockwise")
                }
                .buttonStyle(SecondaryButtonStyle(compact: true))
                .disabled(vm.isScanning)
            }

            if vm.isScanning && !vm.hasScanned {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Reading Downloads…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
            } else {
                HStack(spacing: Metrics.spacingS) {
                    statChip(icon: "shippingbox.fill", tint: Theme.installers,
                             value: "\(vm.installerCount)",
                             label: vm.installerCount == 1 ? "installer" : "installers")
                    statChip(icon: "checkmark.seal.fill", tint: Theme.success,
                             value: "\(vm.installedCount)",
                             label: vm.installedCount == 1 ? "app installed" : "apps installed")
                    statChip(icon: "clock.badge.exclamationmark.fill", tint: Theme.caches,
                             value: "\(vm.oldCount)", label: "older than 90 days")
                    statChip(icon: "eye.slash.fill", tint: Theme.documents,
                             value: "\(vm.unopenedCount)", label: "never opened")
                    Spacer(minLength: 0)
                    Text("\(vm.entries.count) item\(vm.entries.count == 1 ? "" : "s") · \(formatBytes(vm.totalBytes))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                }
            }

            if vm.installedCount > 0 {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles")
                    Text("\(vm.installedCount) installer\(vm.installedCount == 1 ? "" : "s") \(vm.installedCount == 1 ? "matches" : "match") an app you already have")
                    Text("· \(formatBytes(vm.reclaimableBytes))")
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .font(.caption)
                .foregroundStyle(Theme.success)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: Metrics.radiusS, style: .continuous)
                    .fill(Theme.success.opacity(0.08)))
            }
        }
        .card(padding: Metrics.spacingL)
    }

    private func statChip(icon: String, tint: Color, value: String, label: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(tint)
            Text(value).font(.caption.weight(.semibold)).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(Capsule().fill(tint.opacity(0.09)))
    }

    // MARK: filters

    private var filterRow: some View {
        HStack(spacing: Metrics.spacingS) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(DownloadAge.allCases) { option in
                        filterPill(option.title, isOn: vm.age == option, tint: Theme.downloads) {
                            withAnimation(.smooth(duration: 0.22)) { vm.age = option }
                        }
                    }
                }
            }
            Spacer(minLength: 4)
            togglePill("App installed", isOn: vm.onlyInstalled, tint: Theme.success) {
                withAnimation(.smooth(duration: 0.22)) { vm.onlyInstalled.toggle() }
            }
            togglePill("Never opened", isOn: vm.onlyUnopened, tint: Theme.documents) {
                withAnimation(.smooth(duration: 0.22)) { vm.onlyUnopened.toggle() }
            }
        }
    }

    private func filterPill(_ title: String, isOn: Bool, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(isOn ? tint : Color.primary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Capsule().fill(isOn ? tint.opacity(0.14) : Color.black.opacity(0.05)))
                .overlay(Capsule().stroke(isOn ? tint.opacity(0.35) : .clear, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func togglePill(_ title: String, isOn: Bool, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 10, weight: .semibold))
                Text(title).font(.caption.weight(.medium))
            }
            .foregroundStyle(isOn ? tint : Color.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Capsule().fill(isOn ? tint.opacity(0.12) : Color.black.opacity(0.05)))
        }
        .buttonStyle(.plain)
    }

    // MARK: rows

    private func row(_ entry: DownloadEntry, index: Int) -> some View {
        let selected = selection.contains(entry.id)
        return HStack(spacing: Metrics.spacingM) {
            FileIcon(path: entry.item.iconPath, size: 30)

            VStack(alignment: .leading, spacing: 2) {
                Text(entry.item.name).lineLimit(1)
                HStack(spacing: 6) {
                    Text(ageText(entry.ageDays))
                    if let opened = entry.openedDays {
                        Text("· opened \(opened)d ago")
                    } else {
                        Text("· never opened")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            HStack(spacing: 5) {
                if entry.isInstaller {
                    badge(entry.appInstalled ? "App installed" : "Installer",
                          tint: entry.appInstalled ? Theme.success : Theme.installers,
                          icon: entry.appInstalled ? "checkmark.seal.fill" : "shippingbox.fill")
                }
                if entry.neverOpened {
                    badge("Never opened", tint: Theme.documents, icon: "eye.slash.fill")
                } else if entry.isVeryOld {
                    badge("Old", tint: Theme.caches, icon: "clock.fill")
                }
            }

            Text(formatBytes(entry.item.size))
                .font(.callout.weight(.medium))
                .monospacedDigit()
                .frame(width: Layout.sizeColumn - 20, alignment: .trailing)
                .padding(.trailing, 8)

            Text(entry.item.modified.map { $0.formatted(date: .abbreviated, time: .omitted) } ?? "—")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: Layout.modifiedColumn, alignment: .leading)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: Metrics.radiusS, style: .continuous)
            .fill(selected ? Theme.accent.opacity(0.14)
                           : (index % 2 == 0 ? Color.black.opacity(0.025) : Color.clear)))
        .overlay(alignment: .leading) {
            if entry.isInstaller && entry.appInstalled {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(Theme.success)
                    .frame(width: 3)
                    .padding(.vertical, 6)
            }
        }
        .contentShape(Rectangle())
        .hoverActions {
            RowActions(onPreview: { quickLook.preview(entry.item) },
                       onReveal: { FileActions.reveal([entry.item.url]) },
                       onTrash: { requestTrash([entry.id]) })
        }
        .onTapGesture(count: 2) { FileActions.reveal([entry.item.url]) }
        .onTapGesture { click(entry) }
        .contextMenu {
            Button("Quick Look") { quickLook.preview(entry.item) }
            Button("Reveal in Finder") { FileActions.reveal(urls(for: selection.contains(entry.id) ? selection : [entry.id])) }
            Button("Copy Path") { FileActions.copyPaths(urls(for: selection.contains(entry.id) ? selection : [entry.id])) }
            Divider()
            Button("Move to Trash…", role: .destructive) {
                requestTrash(selection.contains(entry.id) ? selection : [entry.id])
            }
        }
    }

    private func badge(_ text: String, tint: Color, icon: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon).font(.system(size: 8, weight: .bold))
            Text(text).font(.system(size: 10, weight: .semibold))
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Capsule().fill(tint.opacity(0.10)))
    }

    private func ageText(_ days: Int) -> String {
        if days < 1 { return "Today" }
        if days < 30 { return days == 1 ? "1 day old" : "\(days) days old" }
        if days < 365 {
            let months = days / 30
            return months == 1 ? "1 month old" : "\(months) months old"
        }
        let years = (Double(days) / 365 * 10).rounded() / 10
        return String(format: "%.1f year%@ old", years, years == 1 ? "" : "s")
    }

    // MARK: empty state

    private var emptyState: some View {
        VStack(spacing: 10) {
            if vm.isScanning {
                ProgressView()
                Text("Reading Downloads…").foregroundStyle(.secondary)
            } else {
                Image(systemName: "arrow.down.circle")
                    .font(.system(size: 30))
                    .foregroundStyle(.secondary)
                Text(vm.entries.isEmpty ? "Downloads is empty" : "Nothing matches these filters")
                    .font(.headline)
                Text(vm.entries.isEmpty
                     ? "Files you download will appear here with their age and installer status."
                     : "Try a lower age or turn off a filter.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if !vm.entries.isEmpty {
                    Button("Clear filters") {
                        vm.age = .all
                        vm.onlyInstalled = false
                        vm.onlyUnopened = false
                    }
                }
            }
        }
    }

    // MARK: status bar

    private var statusBar: some View {
        let picked = vm.filtered.filter { selection.contains($0.id) }
        let summary = picked.isEmpty
            ? "\(vm.filtered.count) of \(vm.entries.count) item\(vm.entries.count == 1 ? "" : "s") · \(formatBytes(vm.filtered.reduce(0) { $0 + $1.item.size }))"
            : "\(picked.count) selected · \(formatBytes(picked.reduce(0) { $0 + $1.item.size }))"
        return VStack(spacing: 0) {
            Divider()
            HStack(spacing: 10) {
                Text(summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
                Spacer()
                if !picked.isEmpty {
                    Button("Move \(picked.count) to Trash…") {
                        requestTrash(Set(picked.map(\.id)))
                    }
                    .buttonStyle(SecondaryButtonStyle(compact: true))
                }
            }
            .padding(.horizontal, 14)
            .frame(height: Metrics.statusBarHeight)
        }
    }

    // MARK: actions

    private func urls(for ids: Set<String>) -> [URL] {
        vm.filtered.filter { ids.contains($0.id) }.map(\.item.url)
    }

    private func click(_ entry: DownloadEntry) {
        let flags = NSEvent.modifierFlags
        if flags.contains(.command) || flags.contains(.shift) {
            if selection.contains(entry.id) { selection.remove(entry.id) } else { selection.insert(entry.id) }
        } else {
            selection = [entry.id]
        }
    }

    private func requestTrash(_ ids: Set<String>) {
        reviewTargets = vm.filtered.filter { ids.contains($0.id) }.map(\.item)
        showReview = !reviewTargets.isEmpty
    }

    private func trash(_ items: [StorageItem]) {
        let outcome = TrashService.trash(items)
        if !outcome.trashed.isEmpty {
            vm.remove(outcome.trashed)
            model.removeTrashed(urls: outcome.trashed)
            selection.subtract(outcome.trashed.map(\.path))
            showToast("Moved \(outcome.trashed.count) item\(outcome.trashed.count == 1 ? "" : "s") to Trash")
        }
        if !outcome.failures.isEmpty {
            showToast("Couldn't move \(outcome.failures.count) item\(outcome.failures.count == 1 ? "" : "s")")
        }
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
}
