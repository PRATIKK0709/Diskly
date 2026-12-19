//
//  ScanLocationAndFileKind.swift
//  Diskly
//

import SwiftUI
import AppKit

// MARK: - Scan location

nonisolated enum ScanLocation: Hashable, Identifiable, Sendable {
    case mac
    case downloads
    case desktop
    case documents
    case custom(URL)

    static let presets: [ScanLocation] = [.mac, .downloads, .desktop, .documents]

    var id: String { rawValue }

    /// Stable string for saving the choice in UserDefaults / @AppStorage.
    var rawValue: String {
        switch self {
        case .mac: "mac"
        case .downloads: "downloads"
        case .desktop: "desktop"
        case .documents: "documents"
        case .custom(let url): "custom:" + url.path
        }
    }

    init?(rawValue: String) {
        switch rawValue {
        case "mac": self = .mac
        case "downloads": self = .downloads
        case "desktop": self = .desktop
        case "documents": self = .documents
        default:
            guard rawValue.hasPrefix("custom:") else { return nil }
            self = .custom(URL(fileURLWithPath: String(rawValue.dropFirst("custom:".count))))
        }
    }

    var title: String {
        switch self {
        case .mac: "Scan my Mac"
        case .downloads: "Downloads"
        case .desktop: "Desktop"
        case .documents: "Documents"
        case .custom(let url): url.lastPathComponent
        }
    }

    var symbol: String {
        switch self {
        case .mac: "laptopcomputer"
        case .downloads: "arrow.down.circle"
        case .desktop: "menubar.dock.rectangle"
        case .documents: "doc"
        case .custom: "folder"
        }
    }

    /// Folder that gets walked.
    var url: URL {
        switch self {
        case .mac: DiskScanner.home
        case .downloads: DiskScanner.downloads
        case .desktop: DiskScanner.desktop
        case .documents: DiskScanner.documents
        case .custom(let url): url
        }
    }

    var isWholeMac: Bool { self == .mac }
}

// MARK: - Picker (goes in the header, top-right)

struct ScanLocationPicker: View {
    let selection: ScanLocation
    let isScanning: Bool
    let onSelect: (ScanLocation) -> Void

    var body: some View {
        Menu {
            ForEach(ScanLocation.presets) { loc in
                Button { onSelect(loc) } label: {
                    Label(loc.title, systemImage: loc == selection ? "checkmark" : loc.symbol)
                }
            }
            if case .custom = selection {
                Button { onSelect(selection) } label: {
                    Label(selection.title, systemImage: "checkmark")
                }
            }
            Divider()
            Button { chooseFolder() } label: {
                Label("Choose Folder…", systemImage: "folder.badge.plus")
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: selection.symbol).foregroundStyle(Theme.accent)
                Text(selection.title).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .font(.callout)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Capsule().fill(Color.primary.opacity(0.06)))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .frame(maxWidth: 156)
        .disabled(isScanning)
        .help("Choose what to scan · \(selection.title)")
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = DiskScanner.home
        panel.prompt = "Scan Folder"
        panel.message = "Choose a folder to analyse."
        if panel.runModal() == .OK, let url = panel.url { onSelect(.custom(url)) }
    }
}

// MARK: - File-type categories

nonisolated enum FileKind: String, CaseIterable, Identifiable, Sendable {
    case videos, archives, installers, documents, images, audio, diskImages, applications, other
    var id: String { rawValue }

    var title: String {
        switch self {
        case .videos: "Videos"
        case .archives: "Archives"
        case .installers: "Installers"
        case .documents: "Documents"
        case .images: "Images"
        case .audio: "Audio"
        case .diskImages: "Disk & VM Images"
        case .applications: "Applications"
        case .other: "Other"
        }
    }

    var symbol: String {
        switch self {
        case .videos: "film"
        case .archives: "doc.zipper"
        case .installers: "shippingbox"
        case .documents: "doc.text"
        case .images: "photo"
        case .audio: "waveform"
        case .diskImages: "opticaldiscdrive"
        case .applications: "square.grid.2x2"
        case .other: "ellipsis.circle"
        }
    }

    var color: Color {
        switch self {
        case .videos: Theme.videos
        case .archives: Theme.archives
        case .installers: Theme.installers
        case .documents: Theme.documents
        case .images: Theme.images
        case .audio: Theme.audio
        case .diskImages: Theme.diskImages
        case .applications: Theme.apps
        case .other: Theme.other
        }
    }

    var extensions: Set<String> {
        switch self {
        case .videos:       ["mov", "mp4", "m4v", "avi", "mkv", "webm", "wmv", "flv", "mpg", "mpeg"]
        case .archives:     ["zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "xz", "zst"]
        case .installers:   ["dmg", "pkg", "mpkg", "xip"]
        case .documents:    ["pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "key", "pages", "numbers",
                             "txt", "rtf", "md", "csv", "epub", "odt"]
        case .images:       ["png", "jpg", "jpeg", "heic", "heif", "gif", "tiff", "tif", "bmp", "webp",
                             "raw", "cr2", "nef", "dng", "psd", "svg", "ai"]
        case .audio:        ["mp3", "m4a", "aac", "wav", "aiff", "flac", "ogg", "opus", "caf"]
        case .diskImages:   ["iso", "img", "sparseimage", "sparsebundle", "vmdk", "vdi", "qcow2", "vhd", "vhdx", "hdd"]
        case .applications: ["app"]
        case .other:        []
        }
    }

    private static let lookup: [String: FileKind] = {
        var table: [String: FileKind] = [:]
        for kind in FileKind.allCases { for ext in kind.extensions { table[ext] = kind } }
        return table
    }()

    static func of(ext: String) -> FileKind { lookup[ext.lowercased()] ?? .other }
    static func of(_ url: URL) -> FileKind { of(ext: url.pathExtension) }
}

extension StorageItem {
    nonisolated var fileKind: FileKind { FileKind.of(url) }
}
