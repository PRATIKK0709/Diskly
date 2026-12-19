//
//  FileActions.swift
//  Diskly
//
//  Everything you can DO to a file: Quick Look, reveal, copy path, review + trash.
//

import SwiftUI
import AppKit
import Combine
import QuickLook

// MARK: - Trash / reveal / copy

nonisolated enum TrashService {
    nonisolated struct Outcome: Sendable {
        var trashed: Set<URL> = []
        var failures: [String] = []
    }

    static func trash(_ items: [StorageItem]) -> Outcome {
        var outcome = Outcome()
        for item in items {
            do {
                try FileManager.default.trashItem(at: item.url, resultingItemURL: nil)
                outcome.trashed.insert(item.url)
            } catch {
                outcome.failures.append("\(item.name): \(error.localizedDescription)")
            }
        }
        return outcome
    }
}

@MainActor
enum FileActions {
    static func reveal(_ urls: [URL]) {
        if !urls.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(urls) }
    }

    static func copyPaths(_ urls: [URL]) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(urls.map(\.path).joined(separator: "\n"), forType: .string)
    }
}

// MARK: - iCloud awareness

nonisolated enum CloudState {
    /// True when the file lives in iCloud and is NOT downloaded on this Mac.
    static func isCloudOnly(_ url: URL) -> Bool {
        let v = try? url.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey])
        guard v?.isUbiquitousItem == true else { return false }
        return v?.ubiquitousItemDownloadingStatus == .notDownloaded
    }
}

// MARK: - Quick Look

@MainActor
final class QuickLookCoordinator: ObservableObject {
    @Published var url: URL?          // non-nil → Quick Look panel is open
    @Published var cloudURL: URL?     // non-nil → asking before downloading from iCloud

    func preview(_ item: StorageItem) { preview(item.url) }

    func preview(_ url: URL) {
        if CloudState.isCloudOnly(url) { cloudURL = url } else { self.url = url }
    }

    func confirmCloudDownload() {
        url = cloudURL
        cloudURL = nil
    }
}

struct FilePreviewModifier: ViewModifier {
    @ObservedObject var coordinator: QuickLookCoordinator

    func body(content: Content) -> some View {
        content
            .quickLookPreview($coordinator.url)
            .alert("This file is stored in iCloud",
                   isPresented: Binding(get: { coordinator.cloudURL != nil },
                                        set: { if !$0 { coordinator.cloudURL = nil } })) {
                Button("Download & Preview") { coordinator.confirmCloudDownload() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("“\(coordinator.cloudURL?.lastPathComponent ?? "This file")” isn't on this Mac yet. Previewing it will download it first.")
            }
    }
}

extension View {
    /// Attach once per screen; call `coordinator.preview(item)` from rows or the space bar.
    func filePreview(_ coordinator: QuickLookCoordinator) -> some View {
        modifier(FilePreviewModifier(coordinator: coordinator))
    }
}

// MARK: - Review selection sheet

struct ReviewSelectionSheet: View {
    let onConfirm: ([StorageItem]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var remaining: [StorageItem]

    init(items: [StorageItem], onConfirm: @escaping ([StorageItem]) -> Void) {
        self.onConfirm = onConfirm
        _remaining = State(initialValue: items)
    }

    private var totalBytes: Int64 { remaining.reduce(0) { $0 + $1.size } }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if remaining.isEmpty {
                ContentUnavailableView("Nothing selected", systemImage: "tray",
                                       description: Text("Everything was deselected."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(remaining.enumerated()), id: \.element.id) { idx, item in
                            row(item, index: idx)
                        }
                    }
                    .padding(.horizontal, Metrics.spacingS)
                    .padding(.vertical, Metrics.spacingXS)
                }
            }
            Divider()
            footer
        }
        .frame(width: 580, height: 500)
        .background(Theme.background)
    }

    private var header: some View {
        HStack(spacing: Metrics.spacingM) {
            Image(systemName: "trash.circle.fill")
                .font(.system(size: 30))
                .foregroundStyle(Theme.danger)
            VStack(alignment: .leading, spacing: 2) {
                Text("Review selection").font(.headline)
                Text("\(remaining.count) item\(remaining.count == 1 ? "" : "s") · \(formatBytes(totalBytes)) will be freed once you empty the Trash")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
            }
            Spacer()
        }
        .padding(Metrics.spacingL)
    }

    private func row(_ item: StorageItem, index: Int) -> some View {
        HStack(spacing: Metrics.spacingM) {
            FileIcon(path: item.iconPath, size: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name).lineLimit(1)
                Text(DiskScanner.abbreviate(item.url.path))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: Metrics.spacingS)
            Text(formatBytes(item.size)).monospacedDigit().foregroundStyle(.secondary)
            Button("Deselect") {
                withAnimation(.smooth(duration: 0.25)) { remaining.removeAll { $0.id == item.id } }
            }
            .buttonStyle(SecondaryButtonStyle(compact: true))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: Metrics.radiusS, style: .continuous)
            .fill(index % 2 == 0 ? Color.primary.opacity(0.035) : Color.clear))
    }

    private var footer: some View {
        HStack(spacing: Metrics.spacingM) {
            Text("Items go to the Trash — you can still put them back.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Button("Cancel") { dismiss() }
                .buttonStyle(SecondaryButtonStyle())
                .keyboardShortcut(.cancelAction)
            Button("Move \(remaining.count) to Trash") {
                onConfirm(remaining)
                dismiss()
            }
            .buttonStyle(PrimaryButtonStyle(tint: Theme.danger))
            .disabled(remaining.isEmpty)
        }
        .padding(Metrics.spacingL)
    }
}
