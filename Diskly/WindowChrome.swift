//
//  WindowChrome.swift
//  Diskly
//
//  Lets a screen draw underneath the title bar: clear title bar, no title text,
//  no separator line, window tinted to the sky colour. Everything is restored
//  when the view goes away.
//

import SwiftUI
import AppKit

struct WindowChrome: NSViewRepresentable {
    var transparent: Bool
    var tint: Color? = nil

    final class Coordinator {
        weak var window: NSWindow?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { apply(view.window, context.coordinator) }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        DispatchQueue.main.async { apply(view.window, context.coordinator) }
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        guard let window = coordinator.window else { return }
        Self.style(window, transparent: false, tint: nil)
    }

    private func apply(_ window: NSWindow?, _ coordinator: Coordinator) {
        guard let window else { return }
        coordinator.window = window
        Self.style(window, transparent: transparent, tint: tint)
    }

    private static func style(_ window: NSWindow, transparent: Bool, tint: Color?) {
        window.titlebarAppearsTransparent = transparent
        window.titleVisibility = transparent ? .hidden : .visible
        window.titlebarSeparatorStyle = transparent ? .none : .automatic
        window.isMovableByWindowBackground = transparent

        if transparent {
            window.styleMask.insert(.fullSizeContentView)
            window.backgroundColor = tint.map { NSColor($0) } ?? .clear
        } else {
            window.styleMask.remove(.fullSizeContentView)
            window.backgroundColor = .windowBackgroundColor
        }

        // Make the hosting view pick up the new full-size layout straight away.
        window.contentView?.needsLayout = true
        window.contentView?.layoutSubtreeIfNeeded()
    }
}

extension View {
    /// Content (e.g. the cloud sky) extends behind the title bar; the traffic lights float on top.
    func transparentTitleBar(_ on: Bool = true, tint: Color? = nil) -> some View {
        background(WindowChrome(transparent: on, tint: tint))
    }
}
