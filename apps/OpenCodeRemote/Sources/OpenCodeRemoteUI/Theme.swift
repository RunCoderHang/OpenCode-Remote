import SwiftUI
import OpenCodeRemoteCore
#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

public enum OCRTheme {
    // Brand palette from PRD §5.3
    public static let accent = Color(red: 0x6E / 255.0, green: 0x56 / 255.0, blue: 0xCF / 255.0)
    public static let accentLight = Color(red: 0x8B / 255.0, green: 0x7B / 255.0, blue: 0xE8 / 255.0)
    public static let success = Color(red: 0x30 / 255.0, green: 0xA4 / 255.0, blue: 0x6C / 255.0)
    public static let warning = Color(red: 0xF5 / 255.0, green: 0xA5 / 255.0, blue: 0x24 / 255.0)
    public static let danger = Color(red: 0xE5 / 255.0, green: 0x48 / 255.0, blue: 0x4D / 255.0)

    public static var codeBackground: Color {
        Color.primary.opacity(0.055)
    }

    public static var cardBackground: Color {
        #if os(macOS)
        return Color(nsColor: .controlBackgroundColor)
        #else
        return Color(uiColor: .secondarySystemBackground)
        #endif
    }

    public static var diffAddedBackground: Color {
        success.opacity(0.16)
    }

    public static var diffRemovedBackground: Color {
        danger.opacity(0.16)
    }
}

public extension View {
    @ViewBuilder
    func ocrBorderlessMenu() -> some View {
        #if os(macOS)
        self.menuStyle(.borderlessButton)
        #else
        self
        #endif
    }
}

public enum ClipboardHelper {
    public static func copy(_ text: String) {
        #if canImport(AppKit)
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        #elseif canImport(UIKit)
        UIPasteboard.general.string = text
        #endif
    }
}

public struct PulsingDotView: View {
    public let color: Color
    public let isAnimating: Bool
    @State private var pulse = false

    public init(color: Color, isAnimating: Bool = false) {
        self.color = color
        self.isAnimating = isAnimating
    }

    public var body: some View {
        ZStack {
            if isAnimating {
                Circle()
                    .fill(color.opacity(0.35))
                    .frame(width: 14, height: 14)
                    .scaleEffect(pulse ? 1.35 : 0.65)
                    .opacity(pulse ? 0.0 : 0.85)
                    .animation(.easeOut(duration: 1.1).repeatForever(autoreverses: false), value: pulse)
            }
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
        }
        .frame(width: 14, height: 14)
        .onAppear {
            if isAnimating { pulse = true }
        }
        .onChange(of: isAnimating) { active in
            pulse = active
        }
    }
}

public struct StatusPillView: View {
    public let state: SessionRunState

    public init(state: SessionRunState) {
        self.state = state
    }

    private var tint: Color {
        switch state {
        case .idle: return .secondary
        case .running: return OCRTheme.accentLight
        case .waitingApproval: return OCRTheme.warning
        case .failed, .interrupted: return OCRTheme.danger
        }
    }

    public var body: some View {
        HStack(spacing: 5) {
            PulsingDotView(color: tint, isAnimating: state == .running)
            Text(state.label)
                .font(.caption.weight(.medium))
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 3)
        .background(tint.opacity(0.14))
        .foregroundColor(tint)
        .clipShape(Capsule())
    }
}

public struct OCREmptyStateView: View {
    public let systemImage: String
    public let title: String
    public let subtitle: String
    public var actionTitle: String?
    public var action: (() -> Void)?

    public init(
        systemImage: String,
        title: String,
        subtitle: String,
        actionTitle: String? = nil,
        action: (() -> Void)? = nil
    ) {
        self.systemImage = systemImage
        self.title = title
        self.subtitle = subtitle
        self.actionTitle = actionTitle
        self.action = action
    }

    public var body: some View {
        VStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: 36, weight: .light))
                .foregroundColor(.secondary)
            Text(title)
                .font(.headline)
            Text(subtitle)
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)
            if let actionTitle = actionTitle, let action = action {
                Button(action: action) {
                    Text(actionTitle)
                        .fontWeight(.semibold)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                }
                .buttonStyle(.borderedProminent)
                .tint(OCRTheme.accent)
                .padding(.top, 4)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
