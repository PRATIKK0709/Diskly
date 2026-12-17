//
//  Permissions.swift
//  Diskly
//
//  Each protected location Diskly needs, how to ask for it, and how to check it.
//

import SwiftUI
import AppKit
import Combine
import Darwin

enum PermissionKind: String, CaseIterable, Identifiable {
    case downloads, desktop, documents, fullDisk
    var id: String { rawValue }

    var title: String {
        switch self {
        case .downloads: "Downloads Folder"
        case .desktop: "Desktop Folder"
        case .documents: "Documents Folder"
        case .fullDisk: "Full Disk Access"
        }
    }

    var symbol: String {
        switch self {
        case .downloads: "arrow.down.circle.fill"
        case .desktop: "desktopcomputer"
        case .documents: "doc.fill"
        case .fullDisk: "lock.shield.fill"
        }
    }

    var color: Color {
        switch self {
        case .downloads: Theme.downloads
        case .desktop: Theme.apps
        case .documents: Theme.documents
        case .fullDisk: Theme.installers
        }
    }

    var message: String {
        switch self {
        case .downloads: "Old installers and big downloads are some of the easiest space to win back."
        case .desktop: "Screenshots and screen recordings love to pile up on the Desktop."
        case .documents: "Find large videos, archives and disk images hiding in your Documents."
        case .fullDisk: "Lets Diskly see caches and other protected folders so your totals are accurate."
        }
    }

    var reason: String {
        switch self {
        case .downloads, .desktop, .documents:
            "macOS will ask you to allow access. Diskly only reads file names and sizes — nothing leaves your Mac."
        case .fullDisk:
            "Switch Diskly on under Privacy & Security › Full Disk Access. macOS may ask you to reopen the app."
        }
    }

    var folderURL: URL? {
        switch self {
        case .downloads: DiskScanner.downloads
        case .desktop: DiskScanner.desktop
        case .documents: DiskScanner.documents
        case .fullDisk: nil
        }
    }

    var settingsURL: URL {
        let pane = self == .fullDisk ? "Privacy_AllFiles" : "Privacy_FilesAndFolders"
        return URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!
    }
}

nonisolated enum PermissionProbe {
    /// Reading a protected folder triggers the macOS prompt the first time. Blocks until answered,
    /// so always call it off the main thread.
    static func canRead(_ url: URL) -> Bool {
        do {
            _ = try FileManager.default.contentsOfDirectory(atPath: url.path)
            return true
        } catch {
            // A missing folder isn't a permission problem.
            return (error as NSError).code == NSFileReadNoSuchFileError
        }
    }

    /// The TCC database can only be opened when Full Disk Access is on. No prompt is shown.
    static func hasFullDiskAccess() -> Bool {
        let fd = open("/Library/Application Support/com.apple.TCC/TCC.db", O_RDONLY)
        if fd >= 0 { close(fd); return true }
        return false
    }
}

@MainActor
final class PermissionManager: ObservableObject {
    enum State { case unknown, granted, denied }

    @Published private(set) var states: [PermissionKind: State] = [:]
    @Published private(set) var inFlight: PermissionKind?

    func state(_ kind: PermissionKind) -> State { states[kind] ?? .unknown }

    /// Folders: triggers the system prompt and records the answer.
    /// Full Disk Access: can't be prompted for, so we open System Settings.
    func request(_ kind: PermissionKind) async {
        if kind == .fullDisk {
            openSettings(kind)
            return
        }
        guard let url = kind.folderURL else { return }
        inFlight = kind
        defer { inFlight = nil }
        let ok = await Task.detached(priority: .userInitiated) { PermissionProbe.canRead(url) }.value
        states[kind] = ok ? .granted : .denied
    }

    /// Silent re-check (never prompts). Run on launch and whenever the app becomes active again.
    func recheck() async {
        let fda = await Task.detached { PermissionProbe.hasFullDiskAccess() }.value
        if fda { states[.fullDisk] = .granted }

        for kind in PermissionKind.allCases where kind != .fullDisk && state(kind) == .denied {
            guard let url = kind.folderURL else { continue }
            let ok = await Task.detached { PermissionProbe.canRead(url) }.value
            if ok { states[kind] = .granted }
        }
    }

    func openSettings(_ kind: PermissionKind) {
        NSWorkspace.shared.open(kind.settingsURL)
    }
}
