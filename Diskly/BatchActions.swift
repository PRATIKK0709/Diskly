//
//  BatchActions.swift
//  Diskly
//
//  Batch operations for a selection: compress, move, copy paths and reveal.
//  Everything runs off the main thread and reports a single, short result.
//

import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: - Services

nonisolated enum BatchService {

    struct MoveOutcome: Sendable {
        var moved: Set<URL> = []
        var failures: [String] = []
    }

    static func compress(_ urls: [URL], to zipURL: URL) -> String? {
        guard !urls.isEmpty else { return "Nothing selected" }
        let fm = FileManager.default
        try? fm.removeItem(at: zipURL)

        let parents = Set(urls.map { $0.deletingLastPathComponent().path })
        if parents.count == 1, let parent = parents.first {
            return runZip(urls: urls,
                          zipURL: zipURL,
                          workingDirectory: URL(fileURLWithPath: parent))
        }

        // Items from different folders: stage them in a temp folder so the
        // archive keeps a flat, predictable layout.
        let staging = fm.temporaryDirectory
            .appendingPathComponent("DisklyZip-\(UUID().uuidString)", isDirectory: true)
        do {
            try fm.createDirectory(at: staging, withIntermediateDirectories: true)
            var used = Set<String>()
            for url in urls {
                var name = url.lastPathComponent
                var counter = 2
                while used.contains(name.lowercased()) {
                    let base = url.deletingPathExtension().lastPathComponent
                    let ext = url.pathExtension
                    name = "\(base) \(counter)" + (ext.isEmpty ? "" : ".\(ext)")
                    counter += 1
                }
                used.insert(name.lowercased())
                try fm.copyItem(at: url, to: staging.appendingPathComponent(name))
            }
            let result = runDitto(source: staging, zipURL: zipURL)
            try? fm.removeItem(at: staging)
            return result
        } catch {
            try? fm.removeItem(at: staging)
            return error.localizedDescription
        }
    }

    static func move(_ urls: [URL], to folder: URL) -> MoveOutcome {
        var outcome = MoveOutcome()
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            outcome.failures.append("Destination folder is unavailable")
            return outcome
        }

        for url in urls {
            var destination = folder.appendingPathComponent(url.lastPathComponent)
            var counter = 2
            while fm.fileExists(atPath: destination.path) {
                let base = url.deletingPathExtension().lastPathComponent
                let ext = url.pathExtension
                destination = folder.appendingPathComponent(
                    "\(base) \(counter)" + (ext.isEmpty ? "" : ".\(ext)")
                )
                counter += 1
            }
            do {
                try fm.moveItem(at: url, to: destination)
                outcome.moved.insert(url)
            } catch {
                outcome.failures.append("\(url.lastPathComponent): \(error.localizedDescription)")
            }
        }
        return outcome
    }

    // MARK: Process helpers

    private static func runZip(urls: [URL], zipURL: URL, workingDirectory: URL) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        process.currentDirectoryURL = workingDirectory
        process.arguments = ["-r", "-y", "-q", zipURL.path] + urls.map(\.lastPathComponent)
        return run(process)
    }

    private static func runDitto(source: URL, zipURL: URL) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-c", "-k", "--sequesterRsrc", source.path, zipURL.path]
        return run(process)
    }

    private static func run(_ process: Process) -> String? {
        let errors = Pipe()
        process.standardError = errors
        process.standardOutput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return error.localizedDescription
        }
        let data = errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let message = String(decoding: data, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return message.isEmpty ? "The archive couldn't be created" : message
        }
        return nil
    }
}

// MARK: - Floating action bar

struct BatchActionBar: View {
    let items: [StorageItem]
    let onClear: () -> Void
    let onMoved: (Set<URL>) -> Void
    let onToast: (String) -> Void

    @State private var busy: String?

    var body: some View {
        HStack(spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                Text("\(items.count) selected")
                    .font(.caption.weight(.semibold))
                    .contentTransition(.numericText())
            }
            .padding(.leading, 4)

            Divider().frame(height: 16)

            if let busy {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(busy)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 6)
            } else {
                BatchBarButton(icon: "archivebox", title: "Compress", tint: Theme.installers) { compress() }
                BatchBarButton(icon: "folder.badge.plus", title: "Move", tint: Theme.documents) { move() }
                BatchBarButton(icon: "doc.on.doc", title: "Copy Paths", tint: Theme.caches) {
                    FileActions.copyPaths(items.map(\.url))
                    onToast("Copied \(items.count) path\(items.count == 1 ? "" : "s")")
                }
                BatchBarButton(icon: "folder", title: "Reveal", tint: Theme.downloads) {
                    FileActions.reveal(items.map(\.url))
                }
            }

            Divider().frame(height: 16)

            IconActionButton(symbol: "xmark", help: "Clear selection", action: onClear)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Capsule().fill(.regularMaterial))
        .overlay(Capsule().stroke(Color.primary.opacity(0.09)))
        .shadow(color: .black.opacity(0.18), radius: 18, y: 8)
    }

    // MARK: actions

    private func compress() {
        let panel = NSSavePanel()
        panel.title = "Compress Selection"
        panel.prompt = "Compress"
        panel.allowedContentTypes = [.zip]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = items.count == 1
            ? "\(items[0].name).zip"
            : "Diskly Archive.zip"
        guard panel.runModal() == .OK, let destination = panel.url else { return }

        let urls = items.map(\.url)
        busy = "Compressing…"
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                BatchService.compress(urls, to: destination)
            }.value
            busy = nil
            if let message = result {
                onToast("Couldn't compress: \(message)")
            } else {
                onToast("Created \(destination.lastPathComponent)")
            }
        }
    }

    private func move() {
        let panel = NSOpenPanel()
        panel.title = "Move Selection"
        panel.prompt = "Move Here"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let folder = panel.url else { return }

        let urls = items.map(\.url)
        busy = "Moving…"
        Task {
            let outcome = await Task.detached(priority: .userInitiated) {
                BatchService.move(urls, to: folder)
            }.value
            busy = nil
            if !outcome.moved.isEmpty {
                onMoved(outcome.moved)
                onToast("Moved \(outcome.moved.count) item\(outcome.moved.count == 1 ? "" : "s") to \(folder.lastPathComponent)")
            }
            if !outcome.failures.isEmpty {
                onToast("Couldn't move \(outcome.failures.count) item\(outcome.failures.count == 1 ? "" : "s")")
            }
        }
    }
}

private struct BatchBarButton: View {
    let icon: String
    let title: String
    let tint: Color
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                Text(title)
                    .font(.caption.weight(.medium))
                    .fixedSize()
            }
            .foregroundStyle(hovering ? tint : Color.primary)
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .background(Capsule().fill(tint.opacity(hovering ? 0.15 : 0.06)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { value in
            withAnimation(.easeOut(duration: 0.12)) { hovering = value }
        }
    }
}

// MARK: - Toast

struct ToastBanner: View {
    let text: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(Theme.success)
            Text(text)
                .font(.caption.weight(.medium))
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Capsule().fill(.regularMaterial))
        .overlay(Capsule().stroke(Color.primary.opacity(0.08)))
        .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
    }
}
