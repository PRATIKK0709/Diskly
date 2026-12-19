//
//  OnboardingView.swift
//  Diskly
//
//  Welcome → Downloads → Desktop → Documents → Full Disk Access → Finish.
//  One permission per screen, over the cloud background.
//

import SwiftUI
import AppKit

enum OnboardingStep: Int, CaseIterable {
    case welcome, downloads, desktop, documents, fullDisk, finish

    var permission: PermissionKind? {
        switch self {
        case .downloads: .downloads
        case .desktop: .desktop
        case .documents: .documents
        case .fullDisk: .fullDisk
        case .welcome, .finish: nil
        }
    }
}

// MARK: - Container

struct OnboardingView: View {
    @Environment(\.colorScheme) private var scheme
    let onFinish: () -> Void

    private static let stepKey = "onboarding.step"

    @StateObject private var permissions = PermissionManager()
    @State private var step: OnboardingStep

    init(onFinish: @escaping () -> Void) {
        self.onFinish = onFinish
        // Resume where the user left off (macOS may relaunch the app after Full Disk Access is granted).
        let saved = UserDefaults.standard.integer(forKey: Self.stepKey)
        _step = State(initialValue: OnboardingStep(rawValue: saved) ?? .welcome)
    }

    var body: some View {
        ZStack {
            CloudBackground()

            VStack(spacing: 0) {
                ZStack {
                    stepContent
                        .id(step)
                        .transition(.opacity.combined(with: .scale(scale: 0.96)))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                footer
            }
            .padding(.horizontal, 40)
            .padding(.vertical, Metrics.spacingXL)
        }
        .ignoresSafeArea()
        .frame(minWidth: Layout.minWidth, minHeight: Layout.minHeight)
        .transparentTitleBar(tint: scheme == .dark ? Theme.sidebarFill : Color(red: 0.40, green: 0.68, blue: 1.00))
        .task { await permissions.recheck() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await permissions.recheck() }
        }
        .onChange(of: step) { _, newValue in
            UserDefaults.standard.set(newValue.rawValue, forKey: Self.stepKey)
        }
    }

    // MARK: content

    @ViewBuilder
    private var stepContent: some View {
        switch step {
        case .welcome:
            WelcomeStepView()
        case .finish:
            FinishStepView(permissions: permissions)
        default:
            if let kind = step.permission {
                PermissionStepView(kind: kind,
                                   state: permissions.state(kind),
                                   isWorking: permissions.inFlight == kind)
            }
        }
    }

    // MARK: footer

    private var footer: some View {
        HStack(spacing: Metrics.spacingM) {
            Button("Back") { go(-1) }
                .buttonStyle(SecondaryButtonStyle())
                .opacity(step == .welcome ? 0 : 1)
                .disabled(step == .welcome)

            Spacer()

            if let kind = step.permission, permissions.state(kind) != .granted {
                Button("Skip") { go(1) }
                    .buttonStyle(SecondaryButtonStyle())
            }
            Button(primaryTitle, action: primaryAction)
                .buttonStyle(PrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
                .disabled(permissions.inFlight != nil)
        }
        .overlay { progressDots }
    }

    private var progressDots: some View {
        HStack(spacing: 7) {
            ForEach(OnboardingStep.allCases, id: \.rawValue) { s in
                Capsule()
                    .fill(s == step ? Theme.accent : Theme.accent.opacity(0.25))
                    .frame(width: s == step ? 22 : 7, height: 7)
            }
        }
        .animation(.smooth(duration: 0.35), value: step)
    }

    private var primaryTitle: String {
        switch step {
        case .welcome: return "Get Started"
        case .finish: return "Start Scanning"
        default:
            guard let kind = step.permission else { return "Continue" }
            switch permissions.state(kind) {
            case .granted: return "Continue"
            case .denied where kind != .fullDisk: return "Open Settings"
            default: return kind == .fullDisk ? "Open System Settings" : "Allow Access"
            }
        }
    }

    private func primaryAction() {
        switch step {
        case .welcome:
            go(1)
        case .finish:
            finish()
        default:
            guard let kind = step.permission else { return go(1) }
            switch permissions.state(kind) {
            case .granted: go(1)
            case .denied where kind != .fullDisk: permissions.openSettings(kind)
            default: Task { await permissions.request(kind) }
            }
        }
    }

    private func go(_ delta: Int) {
        let next = min(max(step.rawValue + delta, 0), OnboardingStep.allCases.count - 1)
        withAnimation(.smooth(duration: 0.45)) { step = OnboardingStep(rawValue: next) ?? .welcome }
    }

    private func finish() {
        UserDefaults.standard.removeObject(forKey: Self.stepKey)
        onFinish()
    }
}

// MARK: - Shared bits

private let onboardingSecondaryText = Color.primary.opacity(0.75)

private struct GlassCard<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content
            .background(.ultraThinMaterial,
                        in: RoundedRectangle(cornerRadius: Metrics.radiusM, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Metrics.radiusM, style: .continuous)
                .stroke(Theme.hairline))
    }
}

private struct FeaturePill: View {
    let symbol: String
    let text: String
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).foregroundStyle(Theme.accent)
            Text(text).font(.callout.weight(.medium))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke(Theme.hairline))
    }
}

// MARK: - Welcome

struct WelcomeStepView: View {
    @State private var shown = false

    var body: some View {
        VStack(spacing: 22) {
            AppIconHero(size: 132)

            VStack(spacing: 8) {
                Text("Welcome to Diskly")
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                Text("See what's filling up your Mac and clear it out in a few clicks.")
                    .font(.title3)
                    .foregroundStyle(onboardingSecondaryText)
                    .multilineTextAlignment(.center)
            }
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : 12)

            HStack(spacing: 10) {
                FeaturePill(symbol: "magnifyingglass", text: "Find big files")
                FeaturePill(symbol: "eye", text: "Preview first")
                FeaturePill(symbol: "trash", text: "Review before deleting")
            }
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : 16)
        }
        .frame(maxWidth: 560)
        .onAppear { withAnimation(.smooth(duration: 0.7).delay(0.25)) { shown = true } }
    }
}

// MARK: - One permission

struct PermissionStepView: View {
    let kind: PermissionKind
    let state: PermissionManager.State
    let isWorking: Bool

    var body: some View {
        VStack(spacing: 22) {
            iconTile

            VStack(spacing: 8) {
                Text(kind.title)
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                Text(kind.message)
                    .font(.title3)
                    .foregroundStyle(onboardingSecondaryText)
                    .multilineTextAlignment(.center)
            }

            GlassCard {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "lock.fill").foregroundStyle(.secondary)
                    Text(kind.reason)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(14)
            }

            statusPill
        }
        .frame(maxWidth: 480)
    }

    private var iconTile: some View {
        Image(systemName: kind.symbol)
            .font(.system(size: 38, weight: .semibold))
            .foregroundStyle(.white)
            .symbolEffect(.bounce, value: state == .granted)
            .frame(width: 88, height: 88)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(kind.color.gradient))
            .shadow(color: kind.color.opacity(0.35), radius: 16, y: 8)
            .overlay(alignment: .bottomTrailing) {
                if state == .granted {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 26))
                        .foregroundStyle(Theme.success, .white)
                        .offset(x: 8, y: 8)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .animation(.spring(response: 0.4, dampingFraction: 0.6), value: state)
    }

    @ViewBuilder
    private var statusPill: some View {
        HStack(spacing: 6) {
            if isWorking {
                ProgressView().controlSize(.small)
                Text("Waiting for your answer…")
            } else {
                switch state {
                case .granted:
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.success)
                    Text("Access granted")
                case .denied where kind != .fullDisk:
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.danger)
                    Text("Access denied — you can change this in System Settings")
                default:
                    Image(systemName: "circle.dotted").foregroundStyle(.secondary)
                    Text(kind == .fullDisk ? "Waiting for access" : "Not asked yet")
                }
            }
        }
        .font(.callout)
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke(Theme.hairline))
        .animation(.smooth(duration: 0.3), value: state)
    }
}

// MARK: - Finish

struct FinishStepView: View {
    @ObservedObject var permissions: PermissionManager

    var body: some View {
        VStack(spacing: 22) {
            AppIconHero(size: 96)

            VStack(spacing: 8) {
                Text("You're all set")
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                Text("Diskly will scan your Mac as soon as you continue.")
                    .font(.title3)
                    .foregroundStyle(onboardingSecondaryText)
            }

            GlassCard {
                VStack(spacing: 0) {
                    ForEach(Array(PermissionKind.allCases.enumerated()), id: \.element.id) { idx, kind in
                        HStack(spacing: Metrics.spacingM) {
                            Image(systemName: kind.symbol)
                                .foregroundStyle(kind.color)
                                .frame(width: 24)
                            Text(kind.title)
                            Spacer()
                            status(permissions.state(kind))
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        if idx < PermissionKind.allCases.count - 1 {
                            Divider().padding(.leading, 52)
                        }
                    }
                }
            }

            Text("You can change any of these later in System Settings › Privacy & Security.")
                .font(.caption)
                .foregroundStyle(onboardingSecondaryText)
        }
        .frame(maxWidth: 440)
    }

    @ViewBuilder
    private func status(_ state: PermissionManager.State) -> some View {
        if state == .granted {
            Label("Allowed", systemImage: "checkmark.circle.fill")
                .font(.callout)
                .foregroundStyle(Theme.success)
        } else {
            Text("Skipped").font(.callout).foregroundStyle(.secondary)
        }
    }
}
