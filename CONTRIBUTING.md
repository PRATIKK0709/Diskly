# Contributing to Diskly

Thanks for taking the time to help. Bug reports, fixes and small improvements are welcome.

## Reporting a bug

Open an issue with:

- Your macOS version and Diskly version.
- Steps to reproduce the problem.
- What you expected and what actually happened.
- A screenshot or log excerpt if it helps.

If files or folders are missing from a scan, mention whether Diskly has Full Disk Access enabled in **System Settings › Privacy & Security › Full Disk Access**.

## Development setup

1. Clone the repository and open `Diskly.xcodeproj`.
2. Select your own team under **Signing & Capabilities**. The team ID in the project belongs to the maintainer.
3. Build and run the **Diskly** scheme.

You need macOS 15.6 or later and Xcode 16 or later. There are no third-party dependencies.

## Pull requests

- Keep changes focused. One fix or feature per pull request is easiest to review.
- Test the change on macOS 15.6 or later.
- Include a screenshot or short recording for UI changes.
- Describe what you changed, how you tested it, and anything still open.

## Code notes

- The app uses SwiftUI with AppKit helpers. `ContentView.swift` holds the main UI, `StorageModel` and `DiskScanner`.
- `SWIFT_DEFAULT_ACTOR_ISOLATION` is set to `MainActor`. New background types and functions should be marked `nonisolated` where appropriate, and scanning or file I/O should stay off the main actor.
- Trash actions go through `TrashService`, which uses `FileManager.trashItem`.
- The app sandbox is disabled because Diskly needs to scan folders across the home directory.
- Keep scan progress updates and SwiftUI state changes lightweight; the scanner runs on background tasks and only sends small updates back to the main actor.

## Commits

Use a short, imperative summary. For example:

```text
Handle unreadable folders in the cache scan
```

Small, clear commits are preferred over large mixed ones.
