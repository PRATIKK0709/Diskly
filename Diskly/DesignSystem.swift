//
//  DesignSystem.swift
//  Diskly
//
//  Shared tokens + components so every screen (lists, sheets, onboarding)
//  uses the same spacing, radii, colours, buttons and hover behaviour.
//

import SwiftUI

// MARK: - Metrics

enum Metrics {
    static let spacingXS: CGFloat = 4
    static let spacingS: CGFloat = 8
    static let spacingM: CGFloat = 12
    static let spacingL: CGFloat = 18
    static let spacingXL: CGFloat = 28

    static let radiusS: CGFloat = 8
    static let radiusM: CGFloat = 12
    static let radiusL: CGFloat = 22

    static let headerHeight: CGFloat = 52
    static let statusBarHeight: CGFloat = 28
}

// MARK: - Extra theme colours (extends `Theme`)

extension Theme {
    static let background = Color.white
    static let accent     = Color(red: 0.20, green: 0.52, blue: 1.00)
    static let danger     = Color(red: 0.93, green: 0.27, blue: 0.27)
    static let success    = Color(red: 0.20, green: 0.74, blue: 0.45)

    // File-type colours
    static let videos     = Color(red: 0.55, green: 0.36, blue: 0.96)
    static let archives   = Color(red: 0.76, green: 0.56, blue: 0.30)
    static let documents  = Color(red: 0.25, green: 0.60, blue: 0.95)
    static let images     = Color(red: 0.15, green: 0.70, blue: 0.75)
    static let audio      = Color(red: 0.95, green: 0.38, blue: 0.38)
    static let diskImages = Color(red: 0.40, green: 0.46, blue: 0.90)
}

// MARK: - Buttons

struct PrimaryButtonStyle: ButtonStyle {
    var tint: Color = Theme.accent
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 18)
            .padding(.vertical, 8)
            .background(Capsule().fill(tint.gradient))
            .opacity(isEnabled ? 1 : 0.45)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    var compact = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font((compact ? Font.caption : Font.callout).weight(.medium))
            .foregroundStyle(.primary)
            .padding(.horizontal, compact ? 10 : 16)
            .padding(.vertical, compact ? 4 : 8)
            .background(Capsule().fill(Color.black.opacity(configuration.isPressed ? 0.12 : 0.06)))
            .opacity(isEnabled ? 1 : 0.45)
    }
}

// MARK: - Icon button + row actions

/// Small circular icon button that tints on hover.
struct IconActionButton: View {
    let symbol: String
    let help: String
    var tint: Color = .secondary
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(hovering ? tint : Color.secondary)
                .frame(width: 26, height: 26)
                .background(Circle().fill(tint.opacity(hovering ? 0.14 : 0)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hovering = h } }
    }
}

/// The standard trio shown on every file row: Quick Look · Reveal · Trash.
struct RowActions: View {
    var onPreview: (() -> Void)? = nil
    let onReveal: () -> Void
    let onTrash: () -> Void

    var body: some View {
        HStack(spacing: 2) {
            if let onPreview {
                IconActionButton(symbol: "eye", help: "Quick Look", action: onPreview)
            }
            IconActionButton(symbol: "folder", help: "Reveal in Finder", action: onReveal)
            IconActionButton(symbol: "trash", help: "Move to Trash…", tint: Theme.danger, action: onTrash)
        }
    }
}

/// Adds a soft hover tint and floats `actions` at the trailing edge while the pointer is over the row.
struct HoverActions<Actions: View>: ViewModifier {
    let actions: Actions
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .overlay {
                RoundedRectangle(cornerRadius: Metrics.radiusS, style: .continuous)
                    .fill(Color.black.opacity(hovering ? 0.035 : 0))
                    .allowsHitTesting(false)
            }
            .overlay(alignment: .trailing) {
                actions
                    .padding(.horizontal, 4)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Theme.background)
                        .shadow(color: .black.opacity(0.14), radius: 5, y: 1))
                    .padding(.trailing, 8)
                    .opacity(hovering ? 1 : 0)
                    .allowsHitTesting(hovering)
            }
            .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hovering = h } }
    }
}

extension View {
    func hoverActions<A: View>(@ViewBuilder _ actions: () -> A) -> some View {
        modifier(HoverActions(actions: actions()))
    }
}

// MARK: - Overview footer: "N items scanned · Scan Again"

struct ScanSummaryFooter: View {
    let itemCount: Int
    let bytes: Int64
    let isScanning: Bool
    let onRescan: () -> Void

    var body: some View {
        HStack(spacing: Metrics.spacingM) {
            Image(systemName: isScanning ? "waveform" : "checkmark.seal.fill")
                .foregroundStyle(isScanning ? Theme.accent : Theme.success)
                .symbolEffect(.pulse, isActive: isScanning)
            Text(isScanning
                 ? "Scanning… \(itemCount.formatted()) items so far"
                 : "\(itemCount.formatted()) items scanned · \(formatBytes(bytes))")
                .contentTransition(.numericText())
            Spacer()
            Button("Scan Again", action: onRescan)
                .buttonStyle(SecondaryButtonStyle(compact: true))
                .disabled(isScanning)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .card(padding: Metrics.spacingM)
    }
}
