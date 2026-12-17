//
//  DisklyApp.swift
//  Diskly
//

import SwiftUI
import AppKit

@main
struct DisklyApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup("Diskly") {
            ContentView()
        }
        .defaultSize(width: Layout.defaultWidth, height: Layout.defaultHeight)
        .windowResizability(.contentMinSize)   // window must NOT track the content's ideal size
        .windowToolbarStyle(.unified)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.appearance = NSAppearance(named: .aqua)   // always light / white theme
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
