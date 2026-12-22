import SwiftUI
import SkyRocketCore

#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

enum SkyPalette {
    static var canvas: Color {
        #if os(iOS)
        Color(uiColor: .systemGroupedBackground)
        #else
        Color(nsColor: .windowBackgroundColor)
        #endif
    }

    static var card: Color {
        #if os(iOS)
        Color(uiColor: .secondarySystemGroupedBackground)
        #else
        Color(nsColor: .controlBackgroundColor)
        #endif
    }

    static var subtleFill: Color {
        #if os(iOS)
        Color(uiColor: .tertiarySystemGroupedBackground)
        #else
        Color.primary.opacity(0.055)
        #endif
    }

    static var hairline: Color {
        Color.primary.opacity(0.08)
    }

    static func protocolColor(_ proto: ProxyProtocol) -> Color {
        switch proto {
        case .vless: return .blue
        case .vmess: return .indigo
        case .ss: return .teal
        case .trojan: return .purple
        case .socks5: return .orange
        case .http: return .gray
        }
    }

    static func policyColor(_ policy: RulePolicy) -> Color {
        switch policy {
        case .proxy: return .blue
        case .direct: return .green
        case .reject: return .red
        }
    }

    static func latencyColor(_ status: LatencyStatus) -> Color {
        switch status {
        case .untested, .testing:
            return .secondary
        case let .reachable(ms):
            if ms < 100 { return .green }
            if ms <= 250 { return .orange }
            return .red
        case .timeout, .failed:
            return .red
        }
    }
}

/// Minimalist sky/network constellation brand mark matching the skynet app icon.
struct SkynetBrandIcon: View {
    var size: CGFloat = 24

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.055, green: 0.145, blue: 0.34),
                            Color(red: 0.115, green: 0.36, blue: 0.77),
                            Color(red: 0.28, green: 0.68, blue: 0.96)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            Canvas { context, canvasSize in
                let w = canvasSize.width
                let h = canvasSize.height
                let top = CGPoint(x: w * 0.64, y: h * 0.28)
                let left = CGPoint(x: w * 0.25, y: h * 0.48)
                let mid = CGPoint(x: w * 0.49, y: h * 0.55)
                let bot = CGPoint(x: w * 0.69, y: h * 0.70)

                var lines = Path()
                lines.move(to: left); lines.addLine(to: top)
                lines.move(to: left); lines.addLine(to: mid)
                lines.move(to: mid); lines.addLine(to: top)
                lines.move(to: mid); lines.addLine(to: bot)
                lines.move(to: top); lines.addLine(to: bot)

                context.stroke(
                    lines,
                    with: .color(.white.opacity(0.9)),
                    style: StrokeStyle(lineWidth: max(1.0, w * 0.052), lineCap: .round, lineJoin: .round)
                )

                let points: [(CGPoint, CGFloat)] = [
                    (top, w * 0.105),
                    (mid, w * 0.078),
                    (left, w * 0.072),
                    (bot, w * 0.070)
                ]
                for (pt, r) in points {
                    let rect = CGRect(x: pt.x - r, y: pt.y - r, width: r * 2, height: r * 2)
                    context.fill(Path(ellipseIn: rect), with: .color(.white))
                }
            }
        }
        .frame(width: size, height: size)
        .overlay(
            RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5)
        )
    }
}

struct SkyCard<Content: View>: View {
    let padding: CGFloat
    @ViewBuilder let content: () -> Content

    init(padding: CGFloat = 15, @ViewBuilder content: @escaping () -> Content) {
        self.padding = padding
        self.content = content
    }

    var body: some View {
        content()
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(SkyPalette.card)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(SkyPalette.hairline, lineWidth: 1)
            )
    }
}

struct ProtocolBadge: View {
    let protocolType: ProxyProtocol

    var body: some View {
        let color = SkyPalette.protocolColor(protocolType)
        Text(protocolType.badgeLabel)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.12), in: Capsule())
            .fixedSize()
    }
}

struct PolicyBadge: View {
    let policy: RulePolicy

    var body: some View {
        let color = SkyPalette.policyColor(policy)
        Text(policy.rawValue)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(color.opacity(0.12), in: Capsule())
            .fixedSize()
    }
}

struct LatencyPill: View {
    let status: LatencyStatus

    var body: some View {
        let color = SkyPalette.latencyColor(status)
        HStack(spacing: 4) {
            if status == .testing {
                ProgressView()
                    .controlSize(.mini)
            } else {
                Text(status.displayText)
                    .font(.caption.monospacedDigit().weight(.medium))
                    .foregroundStyle(color)
                    .lineLimit(1)
            }
        }
        .frame(minWidth: 48, alignment: .center)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(color.opacity(status == .untested ? 0.06 : 0.11), in: Capsule())
        .fixedSize()
    }
}

enum ClipboardHelper {
    static func copy(_ text: String) {
        #if os(iOS)
        UIPasteboard.general.string = text
        #elseif os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
    }
}
