<p align="center">
  <img src="Diskly/Assets.xcassets/AppIcon.appiconset/icon_512x512@2x.png" width="128" height="128" alt="Diskly app icon">
</p>

<h1 align="center">Diskly</h1>

<p align="center">A small macOS app for finding what's taking up space and clearing it out.</p>

<p align="center">
  <a href="https://github.com/PRATIKK0709/Diskly/releases/latest"><img src="https://img.shields.io/github/v/release/PRATIKK0709/Diskly?style=flat-square&color=4F7DF3" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/macOS-15.6%2B-111111?style=flat-square&logo=apple&logoColor=white" alt="macOS 15.6 or later">
  <img src="https://img.shields.io/badge/SwiftUI-AppKit-F05138?style=flat-square&logo=swift&logoColor=white" alt="SwiftUI and AppKit">
</p>

---

Diskly scans your home folder or the whole Mac and shows where the storage goes: a breakdown by category, the largest files, and items you can clear without digging through Finder. Anything you remove goes to the Trash, so you can still get it back.

## Features

- **Disk overview** — used and free space, plus a bar showing what takes up the most room.
- **Largest files** — files 1 MB and larger with search, sorting, Quick Look preview and Reveal in Finder.
- **Categories** — separate views for Applications, Caches, Installers & Disk Images, Downloads, and Screenshots & Recordings.
- **Move to Trash** — review a selection before moving it to the Trash.
- **Permissions walkthrough** — first-run steps for Downloads, Desktop, Documents and Full Disk Access.
- **Fast relaunch** — the last scan is cached locally and shown immediately while a fresh scan runs in the background.

## Download

Get the latest build from [Releases](https://github.com/PRATIKK0709/Diskly/releases/latest).

1. Open `Diskly-1.0.dmg`.
2. Drag **Diskly** into **Applications**.
3. Launch Diskly and follow the permission prompts.

**Requirements:** macOS 15.6 or later, Apple silicon.

Release files include a `.sha256` checksum. To verify a download:

```sh
shasum -a 256 -c Diskly-1.0.dmg.sha256
```

## Permissions

Diskly needs access to folders such as Downloads, Desktop and Documents. Some locations also require Full Disk Access, which you can enable in **System Settings › Privacy & Security › Full Disk Access**. The app works on-device; scan data stays on your Mac.

## Build from source

Requires Xcode 16 or later.

```sh
git clone https://github.com/PRATIKK0709/Diskly.git
cd Diskly
open Diskly.xcodeproj
```

Select the **Diskly** scheme and run. To build from the command line:

```sh
xcodebuild -project Diskly.xcodeproj -scheme Diskly \
  -configuration Release -destination 'platform=macOS' build
```

For your own builds, select your signing team under **Signing & Capabilities**.

## Project layout

- `Diskly/` — app source and assets.
- `Diskly/ContentView.swift` — main UI, `StorageModel` and `DiskScanner`.
- `Diskly/FileIndexer.swift` — home-folder indexing.
- `Diskly/FastDirectorySize.swift` — directory sizing with `getattrlistbulk`.
- `Diskly/ScanSnapshot.swift` — local last-scan cache.
- `Diskly/Assets.xcassets/` — app icon and accent color.

## Contributing

Contributions are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md) for setup notes and pull request guidelines.
