//
//  CloudBackground.swift
//  Diskly
//
//  Soft drifting clouds drawn with Canvas + the app icon "hero" used by onboarding.
//

import SwiftUI
import AppKit

struct CloudBackground: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Cloud {
        let y: CGFloat        // 0…1 of the view height
        let width: CGFloat    // fraction of the view width
        let speed: Double     // points per second
        let phase: Double     // 0…1 starting offset along the path
        let opacity: Double
        let blur: CGFloat
    }

    private static let clouds: [Cloud] = [
        .init(y: 0.05, width: 0.30, speed: 6,  phase: 0.05, opacity: 0.95, blur: 5),
        .init(y: 0.18, width: 0.22, speed: 9,  phase: 0.45, opacity: 0.85, blur: 4),
        .init(y: 0.30, width: 0.38, speed: 5,  phase: 0.75, opacity: 0.70, blur: 8),
        .init(y: 0.46, width: 0.26, speed: 11, phase: 0.25, opacity: 0.80, blur: 5),
        .init(y: 0.60, width: 0.42, speed: 7,  phase: 0.60, opacity: 0.85, blur: 7),
        .init(y: 0.74, width: 0.34, speed: 13, phase: 0.90, opacity: 0.90, blur: 6),
        .init(y: 0.86, width: 0.50, speed: 8,  phase: 0.35, opacity: 0.95, blur: 9)
    ]

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.40, green: 0.68, blue: 1.00),
                                    Color(red: 0.70, green: 0.87, blue: 1.00),
                                    Color(red: 0.95, green: 0.98, blue: 1.00)],
                           startPoint: .top, endPoint: .bottom)

            RadialGradient(colors: [Color.white.opacity(0.55), .clear],
                           center: .init(x: 0.82, y: 0.0),
                           startRadius: 0, endRadius: 380)

            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { timeline in
                Canvas { ctx, size in
                    let t = timeline.date.timeIntervalSinceReferenceDate
                    for cloud in Self.clouds { draw(cloud, in: &ctx, size: size, time: t) }
                }
            }
        }
        .overlay(Color.black.opacity(scheme == .dark ? 0.78 : 0))
        .ignoresSafeArea()
    }

    private func draw(_ cloud: Cloud, in ctx: inout GraphicsContext, size: CGSize, time: Double) {
        let w = size.width * cloud.width
        let span = size.width + w * 2
        let travel = (time * cloud.speed + cloud.phase * span).truncatingRemainder(dividingBy: span)
        let x = travel - w
        let y = size.height * cloud.y

        let body = Self.cloudPath(width: w).applying(CGAffineTransform(translationX: x, y: y))
        let shade = body.applying(CGAffineTransform(translationX: 0, y: w * 0.025))

        ctx.drawLayer { layer in
            layer.addFilter(.blur(radius: cloud.blur))
            layer.fill(shade, with: .color(Color(red: 0.72, green: 0.83, blue: 0.97).opacity(cloud.opacity * 0.6)))
            layer.fill(body, with: .color(.white.opacity(cloud.opacity)))
        }
    }

    private static func cloudPath(width w: CGFloat) -> Path {
        let h = w * 0.42
        var p = Path()
        p.addEllipse(in: CGRect(x: 0,        y: h * 0.45, width: w,        height: h * 0.55))
        p.addEllipse(in: CGRect(x: w * 0.10, y: h * 0.20, width: w * 0.38, height: h * 0.62))
        p.addEllipse(in: CGRect(x: w * 0.32, y: 0,        width: w * 0.40, height: h * 0.80))
        p.addEllipse(in: CGRect(x: w * 0.58, y: h * 0.22, width: w * 0.32, height: h * 0.58))
        return p
    }
}

/// The real app icon, springing in and gently floating.
struct AppIconHero: View {
    var size: CGFloat = 128

    @State private var appeared = false
    @State private var floating = false

    var body: some View {
        Image(nsImage: NSApp.applicationIconImage)
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
            .shadow(color: .black.opacity(0.18), radius: 18, y: 12)
            .background(
                Circle()
                    .fill(RadialGradient(colors: [Theme.background.opacity(0.65), .clear],
                                         center: .center, startRadius: 0, endRadius: size * 0.95))
                    .frame(width: size * 2, height: size * 2)
                    .opacity(appeared ? 1 : 0)
            )
            .scaleEffect(appeared ? 1 : 0.55)
            .opacity(appeared ? 1 : 0)
            .offset(y: floating ? -6 : 6)
            .onAppear {
                withAnimation(.spring(response: 0.8, dampingFraction: 0.62)) { appeared = true }
                withAnimation(.easeInOut(duration: 2.4).repeatForever(autoreverses: true)) { floating = true }
            }
    }
}
