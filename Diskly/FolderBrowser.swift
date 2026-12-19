//
//  FolderBrowser.swift
//  Diskly
//
//  Drill-down folder browsing: breadcrumbs, folder sizes that fill in as they're measured,
//  Quick Look, reveal, trash (through the review sheet).
//

import SwiftUI
import AppKit
import Combine

// MARK: - Model types

nonisolated struct FolderEntry: Identifiable, Hashable, Sendable {
    let url: URL
    let name: String
    let isFolder: Bool          // can be opened (a directory that isn't a package like .app)
    let kind: String
    let modified: Date?
    var size: Int64?            // nil while still being measured
    var id: String { url.path }

    var asItem: StorageItem {
        StorageItem(url: url, name: name, subtitle: DiskScanner.tidy(url), kind: kind,
                    size: size ?? 0, modified: modified, iconPath: url.path)
    }
}

nonisolated enum FolderLister {
    /// Fast listing: files get their size immediately, directories get `nil` (measured later).
    static func list(_ folder: URL) -> [FolderEntry] {
        let keys: Set<URLResourceKey> = [
            .isDirectoryKey, .isPackageKey, .contentModificationDateKey, .localizedTypeDescriptionKey,
            .totalFileAllocatedSizeKey, .fileAllocatedSizeKey
        ]
        return DiskScanner.children(folder).map { u in
            let v = try? u.resourceValues(forKeys: keys)
            let isDir = v?.isDirectory == true
            let isPackage = v?.isPackage == true
            let size: Int64? = isDir ? nil : Int64(v?.totalFileAllocatedSize ?? v?.fileAllocatedSize ?? 0)
            return FolderEntry(url: u,
                               name: u.lastPathComponent,
                               isFolder: isDir && !isPackage,
                               kind: v?.localizedTypeDescription ?? (isDir ? "Folder" : "Document"),
                               modified: v?.contentModificationDate,
                               size: size)
        }
    }

    /// Measures directories in parallel and streams `(id, size)` back as each finishes.
    static func measure(_ entries: [FolderEntry]) -> AsyncStream<(String, Int64)> {
        AsyncStream { continuation in
            let work = Task.detached(priority: .utility) {
                DispatchQueue.concurrentPerform(iterations: entries.count) { i in
                    continuation.yield((entries[i].id, DiskScanner.size(of: entries[i].url)))
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in work.cancel() }
        }
    }
}

@MainActor
final class FolderBrowserModel: ObservableObject {
    let root: URL
    @Published private(set) var trail: [URL]
    @Published private(set) var entries: [FolderEntry] = []
    @Published private(set) var isMeasuring = false

    private var task: Task<Void, Never>?

    init(root: URL) {
        self.root = root
        self.trail = [root]
    }

    var current: URL { trail.last ?? root }

    func start() { load(current) }
    func reload() { load(current) }

    func enter(_ url: URL) {
        trail.append(url)
        load(url)
    }

    func jump(to index: Int) {
        guard trail.indices.contains(index), index != trail.count - 1 else { return }
        trail = Array(trail.prefix(index + 1))
        load(current)
    }

    func goUp() { if trail.count > 1 { jump(to: trail.count - 2) } }

    func remove(_ urls: Set<URL>) {
        withAnimation(.smooth(duration: 0.3)) { entries.removeAll { urls.contains($0.url) } }
    }

    private func load(_ url: URL) {
        task?.cancel()
        entries = []
        isMeasuring = true
        task = Task {
            let listing = await Task.detached(priority: .userInitiated) { FolderLister.list(url) }.value
            guard !Task.isCancelled else { return }
            entries = listing

            for await (id, size) in FolderLister.measure(listing.filter { $0.size == nil }) {
                guard !Task.isCancelled else { return }
                if let i = entries.firstIndex(where: { $0.id == id }) {
                    withAnimation(.smooth(duration: 0.35)) { entries[i].size = size }
                }
            }
            if !Task.isCancelled { isMeasuring = false }
        }
    }
}

// MARK: - Row

private struct FolderRow: View {
    @Environment(\.fileColumns) private var columns
    let entry: FolderEntry
    let index: Int
    let maxSize: Double
    let selected: Bool
    let onPreview: (() -> Void)?
    let onReveal: () -> Void
    let onTrash: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: Metrics.spacingS) {
                FileIcon(path: entry.url.path, size: 26)
                Text(entry.name).lineLimit(1).truncationMode(.middle)
                    .help(entry.name)
                if entry.isFolder {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.trailing, 10)
            .frame(maxWidth: .infinity, alignment: .leading)

            Group {
                if let size = entry.size {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(formatBytes(size)).monospacedDigit().lineLimit(1)
                        UsageBar(fraction: Double(size) / maxSize, color: Theme.accent)
                    }
                } else {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini)
                        Text("Calculating…").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .frame(width: columns.size - 20, alignment: .leading)
            .padding(.trailing, 20)

            Text(entry.kind)
                .foregroundStyle(.secondary).lineLimit(1)
                .frame(width: columns.kind, alignment: .leading)

            Text(entry.modified.map { $0.formatted(date: .abbreviated, time: .omitted) } ?? "—")
                .foregroundStyle(.secondary).lineLimit(1)
                .frame(width: columns.modified, alignment: .leading)
        }
        .padding(.trailing, Layout.actionsColumn)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: Metrics.radiusS, style: .continuous)
                .fill(selected ? Theme.accent.opacity(0.18)
                               : (index % 2 == 0 ? Color.primary.opacity(0.035) : Color.clear))
        )
        .contentShape(Rectangle())
        .hoverActions { RowActions(onPreview: onPreview, onReveal: onReveal, onTrash: onTrash) }
    }
}

// MARK: - Browser view

struct FolderBrowserView: View {
    @Environment(\.fileColumns) private var columns
    let diskName: String
    var onTrashed: (Set<URL>) -> Void = { _ in }

    @StateObject private var browser: FolderBrowserModel
    @StateObject private var quickLook = QuickLookCoordinator()

    @State private var selectionAnchor: String?
    @State private var selection = Set<String>()
    @State private var reviewTargets: [StorageItem] = []
    @State private var showReview = false
    @State private var failureText = ""
    @State private var showFailure = false
    @State private var toast: String?
    @State private var toastTask: Task<Void, Never>?

    init(root: URL, diskName: String, onTrashed: @escaping (Set<URL>) -> Void = { _ in }) {
        self.diskName = diskName
        self.onTrashed = onTrashed
        _browser = StateObject(wrappedValue: FolderBrowserModel(root: root))
    }

    private var rows: [FolderEntry] {
        browser.entries.sorted { a, b in
            if a.size != b.size { return (a.size ?? -1) > (b.size ?? -1) }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }

    var body: some View {
        let data = rows
        VStack(spacing: 0) {
            breadcrumbs
            Divider()
            if data.isEmpty && !browser.isMeasuring {
                ContentUnavailableView("This folder is empty", systemImage: "folder")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                columnHeader
                Divider()
                list(data)
            }
            statusBar(data)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
        .onAppear { browser.start() }
        .onChange(of: browser.trail) { _, _ in selection.removeAll() }
        .filePreview(quickLook)
        .sheet(isPresented: $showReview) {
            ReviewSelectionSheet(items: reviewTargets, onConfirm: trash)
        }
        .alert("Couldn't move some items", isPresented: $showFailure) {
            Button("OK", role: .cancel) {}
        } message: { Text(failureText) }
        .overlay(alignment: .bottom) {
            if !selection.isEmpty {
                BatchActionBar(items: selectedItems,
                               onClear: { withAnimation(.smooth(duration: 0.2)) { selection.removeAll() } },
                               onMoved: { urls in
                                   selection.subtract(urls.map(\.path))
                                   browser.remove(urls)
                                   onTrashed(urls)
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
                    .padding(.top, 10)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.smooth(duration: 0.22), value: selection.isEmpty)
    }

    private var selectedItems: [StorageItem] {
        browser.entries.filter { selection.contains($0.id) }.map(\.asItem)
    }

    // MARK: breadcrumbs

    private func title(for url: URL, index: Int) -> String {
        if index == 0 {
            let short = DiskScanner.abbreviate(url.path)
            return short == "~" ? "Home" : url.lastPathComponent
        }
        return url.lastPathComponent
    }

    private var breadcrumbs: some View {
        HStack(spacing: Metrics.spacingS) {
            IconActionButton(symbol: "arrow.up", help: "Enclosing folder") { browser.goUp() }
                .disabled(browser.trail.count < 2)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Metrics.spacingXS) {
                    ForEach(Array(browser.trail.enumerated()), id: \.offset) { idx, url in
                        let isLast = idx == browser.trail.count - 1
                        if idx > 0 {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(.tertiary)
                        }
                        Button(title(for: url, index: idx)) { browser.jump(to: idx) }
                            .buttonStyle(.plain)
                            .font(.callout.weight(isLast ? .semibold : .regular))
                            .foregroundStyle(isLast ? .primary : .secondary)
                    }
                }
            }
            Spacer(minLength: 0)
            if browser.isMeasuring { ProgressView().controlSize(.small) }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    // MARK: list

    private var columnHeader: some View {
        HStack(spacing: 0) {
            headerLabel("Name").frame(maxWidth: .infinity, alignment: .leading)
            headerLabel("Size").frame(width: columns.size, alignment: .leading)
            headerLabel("Kind").frame(width: columns.kind, alignment: .leading)
            headerLabel("Modified").frame(width: columns.modified, alignment: .leading)
        }
        .padding(.trailing, Layout.actionsColumn)
        .padding(.horizontal, 18)
        .padding(.vertical, 6)
    }

    private func headerLabel(_ text: String) -> some View {
        Text(text).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
    }

    private func list(_ data: [FolderEntry]) -> some View {
        let maxSize = Double(max(data.compactMap(\.size).max() ?? 1, 1))
        return ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(Array(data.enumerated()), id: \.element.id) { idx, entry in
                    FolderRow(entry: entry,
                              index: idx,
                              maxSize: maxSize,
                              selected: selection.contains(entry.id),
                              onPreview: entry.isFolder ? nil : { quickLook.preview(entry.url) },
                              onReveal: { FileActions.reveal([entry.url]) },
                              onTrash: { requestTrash([entry.id]) })
                        .onTapGesture(count: 2) { open(entry) }
                        .onTapGesture { click(entry) }
                        .contextMenu {
                            let ids = selection.contains(entry.id) ? selection : [entry.id]
                            if entry.isFolder { Button("Open") { open(entry) } }
                            if !entry.isFolder { Button("Quick Look") { quickLook.preview(entry.url) } }
                            Button("Reveal in Finder") { FileActions.reveal(urls(for: ids)) }
                            Button("Copy Path") { FileActions.copyPaths(urls(for: ids)) }
                            Divider()
                            Button("Move to Trash…", role: .destructive) { requestTrash(ids) }
                        }
                }
            }
            .padding(.horizontal, Metrics.spacingS)
            .padding(.vertical, Metrics.spacingXS)
            .padding(.bottom, selection.isEmpty ? 0 : 54)
        }
        .focusable()
        .focusEffectDisabled()
        .onKeyPress(.space) {
            guard let id = selection.first, let entry = browser.entries.first(where: { $0.id == id }),
                  !entry.isFolder else { return .ignored }
            quickLook.preview(entry.url)
            return .handled
        }
        .onDeleteCommand { if !selection.isEmpty { requestTrash(selection) } }
    }

    private func urls(for ids: Set<String>) -> [URL] {
        browser.entries.filter { ids.contains($0.id) }.map(\.url)
    }

    private func click(_ entry: FolderEntry) {
        selection.select(entry.id, anchor: &selectionAnchor, order: rows.map(\.id))
    }

    private func open(_ entry: FolderEntry) {
        if entry.isFolder { browser.enter(entry.url) } else { FileActions.reveal([entry.url]) }
    }

    // MARK: trash

    private func requestTrash(_ ids: Set<String>) {
        reviewTargets = browser.entries.filter { ids.contains($0.id) }.map(\.asItem)
        showReview = !reviewTargets.isEmpty
    }

    private func trash(_ items: [StorageItem]) {
        let outcome = TrashService.trash(items)
        selection.subtract(outcome.trashed.map(\.path))
        browser.remove(outcome.trashed)
        if !outcome.trashed.isEmpty { onTrashed(outcome.trashed) }
        if !outcome.failures.isEmpty {
            failureText = outcome.failures.joined(separator: "\n")
            showFailure = true
        }
    }

    private func showToast(_ text: String) {
        withAnimation(.easeOut(duration: 0.15)) { toast = text }
        toastTask?.cancel()
        toastTask = Task {
            try? await Task.sleep(for: .seconds(2.6))
            guard !Task.isCancelled else { return }
            withAnimation(.smooth(duration: 0.3)) { toast = nil }
        }
    }

    // MARK: status bar

    private func statusBar(_ data: [FolderEntry]) -> some View {
        let picked = data.filter { selection.contains($0.id) }
        let bytes = { (list: [FolderEntry]) in list.reduce(Int64(0)) { $0 + ($1.size ?? 0) } }
        let summary = picked.isEmpty
            ? "\(data.count) item\(data.count == 1 ? "" : "s"), \(formatBytes(bytes(data)))"
            : "\(picked.count) of \(data.count) selected, \(formatBytes(bytes(picked)))"
        return VStack(spacing: 0) {
            Divider()
            HStack(spacing: 10) {
                Text(summary).font(.caption).foregroundStyle(.secondary).contentTransition(.numericText())
                Spacer()
                if picked.count == 1, let item = picked.first {
                    Text(([diskName] + item.url.pathComponents.dropFirst()).joined(separator: " › "))
                        .font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.head)
                }
            }
            .padding(.horizontal, 14)
            .frame(height: Metrics.statusBarHeight)
        }
    }
}
