//
//  DuplicatesView.swift
//  Diskly
//
//  Duplicate review UI: byte-identical files and visually similar photos.
//  Files are only flagged — the app never deletes a duplicate on its own.
//

import SwiftUI
import AppKit
import Combine

// MARK: - Mode

nonisolated enum DuplicateMode: String, CaseIterable, Identifiable, Sendable {
    case identical, photos

    var id: String { rawValue }

    var title: String {
        switch self {
        case .identical: "Identical files"
        case .photos: "Similar photos"
        }
    }

    var icon: String {
        switch self {
        case .identical: "doc.on.doc"
        case .photos: "photo.on.rectangle.angled"
        }
    }
}

// MARK: - View model

@MainActor
final class DuplicatesViewModel: ObservableObject {
    @Published var mode: DuplicateMode = .identical
    @Published private(set) var identicalGroups: [DuplicateGroup] = []
    @Published private(set) var photoGroups: [DuplicateGroup] = []
    @Published private(set) var isScanning = false
    @Published private(set) var progress: Double = 0
    @Published private(set) var status = ""
    @Published private(set) var scannedModes = Set<DuplicateMode>()

    private var task: Task<Void, Never>?
    private var token = UUID()

    var groups: [DuplicateGroup] {
        mode == .identical ? identicalGroups : photoGroups
    }

    var totalReclaimable: Int64 {
        groups.reduce(0) { $0 + $1.reclaimable }
    }

    var totalFiles: Int {
        groups.reduce(0) { $0 + $1.files.count }
    }

    func scan(mode: DuplicateMode, items: [StorageItem], photos: [StorageItem]) {
        task?.cancel()
        let token = UUID()
        self.token = token
        isScanning = true
        progress = 0
        status = mode == .identical ? "Comparing file sizes…" : "Reading photos…"

        let source = mode == .identical ? items : photos
        let model = self
        let onProgress: DuplicateEngine.Progress = { value, text in
            Task { @MainActor in
                guard model.token == token, model.isScanning else { return }
                model.progress = value
                model.status = text
            }
        }

        task = Task {
            let result = await Task.detached(priority: .userInitiated) {
                switch mode {
                case .identical:
                    return DuplicateEngine.findExactDuplicates(in: source, onProgress: onProgress)
                case .photos:
                    return DuplicateEngine.findSimilarPhotos(in: source, onProgress: onProgress)
                }
            }.value

            guard !Task.isCancelled, self.token == token else { return }
            withAnimation(.smooth(duration: 0.35)) {
                switch mode {
                case .identical: self.identicalGroups = result
                case .photos: self.photoGroups = result
                }
                self.scannedModes.insert(mode)
                self.progress = 1
                self.status = result.isEmpty
                    ? "No matches found"
                    : "\(result.count) group\(result.count == 1 ? "" : "s")"
                self.isScanning = false
            }
        }
    }
}

// MARK: - View

struct DuplicatesView: View {
    @ObservedObject var model: StorageModel
    @StateObject private var vm = DuplicatesViewModel()
    @StateObject private var quickLook = QuickLookCoordinator()

    @State private var collapsed = Set<String>()
    @State private var compare: DuplicateComparePair?
    @State private var toast: String?
    @State private var toastTask: Task<Void, Never>?

    private var exactCandidates: [StorageItem] {
        var seen = Set<String>()
        var result: [StorageItem] = []
        for item in model.indexResult.items + (model.items[.screenshots] ?? []) {
            if seen.insert(item.url.path).inserted { result.append(item) }
        }
        return result
    }

    private var photoCandidates: [StorageItem] {
        var seen = Set<String>()
        var result: [StorageItem] = []
        for item in model.indexResult.items + (model.items[.screenshots] ?? []) {
            guard item.fileKind == .images else { continue }
            if seen.insert(item.url.path).inserted { result.append(item) }
        }
        return result
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: Metrics.spacingL) {
                        header
                            .id("duplicates-top")
                        if vm.isScanning {
                            progressCard
                        } else if vm.groups.isEmpty {
                            emptyState
                        } else {
                            ForEach(vm.groups) { group in
                                groupCard(group)
                            }
                        }
                    }
                    .padding(Metrics.spacingL)
                }
                .scrollBounceBehavior(.basedOnSize)
                .onAppear {
                    proxy.scrollTo("duplicates-top", anchor: .top)
                }
                .onChange(of: vm.mode) { _, _ in
                    proxy.scrollTo("duplicates-top", anchor: .top)
                }
                .onChange(of: vm.isScanning) { _, _ in
                    withAnimation(.smooth(duration: 0.25)) {
                        proxy.scrollTo("duplicates-top", anchor: .top)
                    }
                }
            }
            statusBar
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
        .filePreview(quickLook)
        .sheet(item: $compare) { pair in
            DuplicateCompareView(pair: pair)
        }
        .overlay(alignment: .top) {
            if let toast {
                ToastBanner(text: toast)
                    .padding(.top, 12)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .task(id: model.dataVersion) {
            guard !vm.scannedModes.contains(.identical),
                  !vm.isScanning,
                  exactCandidates.count > 1 else { return }
            vm.scan(mode: .identical, items: exactCandidates, photos: photoCandidates)
        }
        .onChange(of: vm.mode) { _, mode in
            guard mode == .photos,
                  !vm.scannedModes.contains(.photos),
                  !vm.isScanning,
                  photoCandidates.count > 1 else { return }
            vm.scan(mode: .photos, items: exactCandidates, photos: photoCandidates)
        }
    }

    // MARK: header

    private var header: some View {
        VStack(alignment: .leading, spacing: Metrics.spacingM) {
            HStack(alignment: .top, spacing: Metrics.spacingM) {
                Image(systemName: "square.on.square.dashed")
                    .font(.system(size: 26))
                    .foregroundStyle(Theme.installers.gradient)
                    .frame(width: 44, height: 44)
                    .background(RoundedRectangle(cornerRadius: Metrics.radiusM, style: .continuous)
                        .fill(Theme.installers.opacity(0.12)))

                VStack(alignment: .leading, spacing: 3) {
                    Text("Duplicates")
                        .font(.title3.weight(.semibold))
                    Text("Exact copies are matched by size and content hash. Photos are compared with Vision, so resized or lightly edited shots can match too.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 8)

                Button {
                    vm.scan(mode: vm.mode, items: exactCandidates, photos: photoCandidates)
                } label: {
                    Label("Rescan", systemImage: "arrow.clockwise")
                }
                .buttonStyle(SecondaryButtonStyle(compact: true))
                .disabled(vm.isScanning || (vm.mode == .photos ? photoCandidates.count < 2 : exactCandidates.count < 2))
            }

            HStack(spacing: Metrics.spacingM) {
                DuplicateModePicker(mode: $vm.mode)

                Spacer(minLength: 8)

                if !vm.isScanning && !vm.groups.isEmpty {
                    stat(icon: "square.stack.3d.up.fill", tint: Theme.installers,
                         value: "\(vm.groups.count)",
                         label: vm.groups.count == 1 ? "group" : "groups")
                    stat(icon: "doc.on.doc.fill", tint: Theme.accent,
                         value: "\(vm.totalFiles)",
                         label: vm.totalFiles == 1 ? "file" : "files")
                    stat(icon: "externaldrive.badge.minus", tint: Theme.success,
                         value: formatBytes(vm.totalReclaimable), label: "reclaimable")
                }
            }
        }
        .card(padding: Metrics.spacingL)
    }

    private func stat(icon: String, tint: Color, value: String, label: String) -> some View {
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

    // MARK: progress

    private var progressCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(vm.status)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .contentTransition(.opacity)
                Spacer()
                Text("\(Int(vm.progress * 100))%")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
            }
            ProgressView(value: vm.progress)
                .progressViewStyle(.linear)
                .tint(Theme.installers)
        }
        .card(padding: Metrics.spacingL)
        .transition(.opacity)
    }

    // MARK: group card

    private func groupCard(_ group: DuplicateGroup) -> some View {
        let isCollapsed = collapsed.contains(group.id)
        return VStack(spacing: 0) {
            HStack(spacing: Metrics.spacingM) {
                Button {
                    withAnimation(.smooth(duration: 0.24)) {
                        if isCollapsed { collapsed.remove(group.id) } else { collapsed.insert(group.id) }
                    }
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isCollapsed ? -90 : 0))
                        .frame(width: 14, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if let keep = group.keep {
                    FileIcon(path: keep.item.iconPath, size: 24)
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text(group.title)
                        .font(.callout.weight(.semibold))
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        Text("\(group.files.count) cop\(group.files.count == 1 ? "y" : "ies")")
                        Text("·")
                        Text(formatBytes(group.totalSize))
                        if let similarity = group.similarity {
                            Text("·")
                            Text("\(Int(similarity * 100))% similar")
                                .foregroundStyle(Theme.installers)
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }

                Spacer(minLength: 8)

                Text("\(formatBytes(group.reclaimable)) reclaimable")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Theme.success)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Theme.success.opacity(0.10)))

                Button {
                    if let keep = group.keep, let other = group.duplicates.first {
                        compare = DuplicateComparePair(keep: keep, other: other, kind: group.kind)
                    }
                } label: {
                    Label("Compare", systemImage: "rectangle.split.2x1")
                }
                .buttonStyle(SecondaryButtonStyle(compact: true))
            }
            .padding(.horizontal, Metrics.spacingM)
            .padding(.vertical, 10)

            if !isCollapsed {
                Divider()
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 10) {
                        ForEach(group.files) { file in
                            DuplicateTile(file: file,
                                          kind: group.kind,
                                          onCompare: {
                                              if let keep = group.keep, keep.id != file.id {
                                                  compare = DuplicateComparePair(keep: keep, other: file, kind: group.kind)
                                              } else if let other = group.duplicates.first {
                                                  compare = DuplicateComparePair(keep: file, other: other, kind: group.kind)
                                              }
                                          },
                                          onPreview: { quickLook.preview(file.item) },
                                          onReveal: { FileActions.reveal([file.item.url]) })
                        }
                    }
                    .padding(Metrics.spacingM)
                }
            }
        }
        .card()
    }

    // MARK: empty state

    private var emptyState: some View {
        VStack(spacing: 12) {
            if exactCandidates.isEmpty {
                Image(systemName: "internaldrive")
                    .font(.system(size: 34))
                    .foregroundStyle(.secondary)
                Text("Scan your Mac first")
                    .font(.headline)
                Text("Duplicates are found inside the scanned location. Run a scan, then come back here.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 34))
                    .foregroundStyle(Theme.success)
                Text(vm.scannedModes.contains(vm.mode) ? "No \(vm.mode == .photos ? "similar photos" : "duplicates") found" : "Ready to check")
                    .font(.headline)
                Text(vm.mode == .photos
                     ? "Photos are compared by visual content, not just file names."
                     : "Every file in the scan was compared by size and content hash.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Scan for \(vm.mode.title)") {
                    vm.scan(mode: vm.mode, items: exactCandidates, photos: photoCandidates)
                }
                .buttonStyle(PrimaryButtonStyle())
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 56)
        .card()
    }

    // MARK: status bar

    private var statusBar: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 10) {
                Text(vm.isScanning
                     ? vm.status
                     : "\(vm.groups.count) group\(vm.groups.count == 1 ? "" : "s") · \(vm.totalFiles) file\(vm.totalFiles == 1 ? "" : "s") · \(formatBytes(vm.totalReclaimable)) reclaimable")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
                Spacer()
                Text("Nothing is deleted — review the flags, then decide.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14)
            .frame(height: Metrics.statusBarHeight)
        }
    }
}

// MARK: - Mode picker

private struct DuplicateModePicker: View {
    @Binding var mode: DuplicateMode
    @Namespace private var namespace

    var body: some View {
        HStack(spacing: 2) {
            ForEach(DuplicateMode.allCases) { option in
                Button {
                    withAnimation(.smooth(duration: 0.28)) { mode = option }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: option.icon)
                            .font(.system(size: 10, weight: .semibold))
                        Text(option.title)
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(mode == option ? Color.primary : Color.secondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background {
                        if mode == option {
                            Capsule()
                                .fill(Theme.background)
                                .shadow(color: .black.opacity(0.10), radius: 4, y: 1)
                                .matchedGeometryEffect(id: "duplicate-mode", in: namespace)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(Capsule().fill(Color.primary.opacity(0.06)))
    }
}

// MARK: - Tiles

private struct DuplicateTile: View {
    let file: DuplicateFile
    let kind: DuplicateKind
    let onCompare: () -> Void
    let onPreview: () -> Void
    let onReveal: () -> Void

    @State private var hovering = false

    private var tint: Color {
        file.isKeep ? Theme.success : (kind == .photos ? Theme.installers : Theme.caches)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ZStack(alignment: .topLeading) {
                DuplicateThumbnail(url: file.item.url, iconPath: file.item.iconPath, height: 108)

                HStack(spacing: 4) {
                    badge
                    Spacer(minLength: 0)
                }
                .padding(6)
            }

            Text(file.item.name)
                .font(.caption.weight(.medium))
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 4) {
                Text(formatBytes(file.item.size))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 2)
                Text(file.item.modified.map { $0.formatted(date: .abbreviated, time: .omitted) } ?? "—")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Text(file.isKeep ? file.reason : (kind == .photos ? "Similar photo" : "Exact duplicate"))
                .font(.caption2.weight(.medium))
                .foregroundStyle(file.isKeep ? Theme.success : tint)
                .lineLimit(1)
        }
        .padding(8)
        .frame(width: 178)
        .background(RoundedRectangle(cornerRadius: Metrics.radiusM, style: .continuous)
            .fill(tint.opacity(hovering ? 0.10 : 0.045)))
        .overlay(RoundedRectangle(cornerRadius: Metrics.radiusM, style: .continuous)
            .stroke(tint.opacity(hovering ? 0.55 : 0.22), lineWidth: file.isKeep ? 1.5 : 1))
        .contentShape(RoundedRectangle(cornerRadius: Metrics.radiusM, style: .continuous))
        .onHover { value in
            withAnimation(.easeOut(duration: 0.14)) { hovering = value }
        }
        .onTapGesture(perform: onCompare)
        .contextMenu {
            Button("Compare Side by Side", action: onCompare)
            Button("Quick Look", action: onPreview)
            Button("Reveal in Finder", action: onReveal)
            Button("Copy Path") { FileActions.copyPaths([file.item.url]) }
        }
    }

    private var badge: some View {
        HStack(spacing: 3) {
            Image(systemName: file.isKeep ? "checkmark.seal.fill" : "flag.fill")
                .font(.system(size: 8, weight: .bold))
            Text(file.isKeep ? "Keep" : (kind == .photos ? "Similar" : "Duplicate"))
                .font(.system(size: 9, weight: .bold))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(Capsule().fill(tint.gradient))
    }
}

private struct DuplicateThumbnail: View {
    let url: URL
    let iconPath: String
    var height: CGFloat = 108

    @State private var image: NSImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: Metrics.radiusS, style: .continuous)
                .fill(Color.primary.opacity(0.04))
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                FileIcon(path: iconPath, size: 42)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .clipShape(RoundedRectangle(cornerRadius: Metrics.radiusS, style: .continuous))
        .task(id: url.path) {
            image = await ThumbnailLoader.load(url)
        }
    }
}

// MARK: - Compare sheet

private struct DuplicateComparePair: Identifiable {
    let keep: DuplicateFile
    let other: DuplicateFile
    let kind: DuplicateKind
    var id: String { keep.id + "|" + other.id }
}

private struct DuplicateCompareView: View {
    let pair: DuplicateComparePair

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Metrics.spacingM) {
                Image(systemName: "rectangle.split.2x1")
                    .font(.system(size: 22))
                    .foregroundStyle(Theme.installers)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Compare copies")
                        .font(.headline)
                    Text(pair.kind == .photos
                         ? "Compared by visual content. Nothing is deleted."
                         : "Compared byte for byte. Nothing is deleted.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Close") { dismiss() }
                    .buttonStyle(SecondaryButtonStyle(compact: true))
                    .keyboardShortcut(.cancelAction)
            }
            .padding(Metrics.spacingL)

            Divider()

            HStack(alignment: .top, spacing: Metrics.spacingL) {
                column(pair.keep, label: "Keep", tint: Theme.success)
                column(pair.other,
                       label: pair.kind == .photos ? "Similar" : "Duplicate",
                       tint: pair.kind == .photos ? Theme.installers : Theme.caches)
            }
            .padding(Metrics.spacingL)

            Divider()

            HStack(spacing: 8) {
                Image(systemName: "info.circle")
                Text("Diskly only flags copies. Use Reveal in Finder if you want to move one yourself.")
                Spacer()
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, Metrics.spacingL)
            .padding(.vertical, 10)
        }
        .frame(width: 780, height: 570)
        .background(Theme.background)
    }

    private func column(_ file: DuplicateFile, label: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text(label)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(tint.gradient))
                Spacer()
                Text(formatBytes(file.item.size))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            DuplicateThumbnail(url: file.item.url, iconPath: file.item.iconPath, height: 250)
                .overlay(RoundedRectangle(cornerRadius: Metrics.radiusS, style: .continuous)
                    .stroke(tint.opacity(0.35), lineWidth: 1))

            VStack(alignment: .leading, spacing: 4) {
                Text(file.item.name)
                    .font(.callout.weight(.semibold))
                    .lineLimit(2)
                Text(DiskScanner.abbreviate(file.item.url.path))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .truncationMode(.middle)
                HStack(spacing: 12) {
                    Label(file.item.modified.map { $0.formatted(date: .abbreviated, time: .omitted) } ?? "—",
                          systemImage: "calendar")
                    Label(file.item.kind, systemImage: "doc")
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                Button {
                    FileActions.reveal([file.item.url])
                } label: {
                    Label("Reveal", systemImage: "folder")
                }
                .buttonStyle(SecondaryButtonStyle(compact: true))
                Button {
                    FileActions.copyPaths([file.item.url])
                } label: {
                    Label("Copy Path", systemImage: "doc.on.doc")
                }
                .buttonStyle(SecondaryButtonStyle(compact: true))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
