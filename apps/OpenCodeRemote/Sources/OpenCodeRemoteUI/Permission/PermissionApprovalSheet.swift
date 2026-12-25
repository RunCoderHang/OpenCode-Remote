import SwiftUI
import OpenCodeRemoteCore

public struct PermissionApprovalSheet: View {
    @EnvironmentObject private var store: AppStore
    public let request: PermissionRequestItem

    @State private var isSubmitting = false

    public init(request: PermissionRequestItem) {
        self.request = request
    }

    private var risk: RiskAssessment {
        RiskClassifier.assess(request: request)
    }

    private var sessionTitle: String {
        store.sessions.first(where: { $0.id == request.sessionID })?.displayTitle ?? request.sessionID
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Image(systemName: risk.level == .high ? "exclamationmark.octagon.fill" : "hand.raised.fill")
                    .font(.title2)
                    .foregroundColor(riskColor)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text("需要你的权限批准")
                            .font(.headline)
                        Text(risk.level.label)
                            .font(.caption.weight(.bold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(riskColor.opacity(0.16))
                            .foregroundColor(riskColor)
                            .clipShape(Capsule())
                    }
                    Text("会话：\(sessionTitle)")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Spacer()
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("请求操作：\(request.action)")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.secondary)

                ScrollView {
                    Text(request.displayTarget)
                        .font(.system(.callout, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding(12)
                }
                .frame(minHeight: 72, maxHeight: 160)
                .background(risk.level == .high ? OCRTheme.danger.opacity(0.08) : OCRTheme.codeBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(risk.level == .high ? OCRTheme.danger : Color.secondary.opacity(0.25), lineWidth: 1)
                )
                .cornerRadius(8)
            }

            if let matched = risk.matchedRule {
                HStack(spacing: 6) {
                    Image(systemName: "shield.lefthalf.filled.trianglebadge.exclamationmark")
                        .foregroundColor(OCRTheme.danger)
                    Text("命中高危规则「\(matched)」，已禁用“总是允许”，需长按 1 秒确认。")
                        .font(.caption)
                        .foregroundColor(OCRTheme.danger)
                }
            }

            HStack(spacing: 10) {
                Button(role: .destructive) {
                    reply(.reject)
                } label: {
                    Text("拒绝")
                        .fontWeight(.semibold)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.bordered)
                .keyboardShortcut("d", modifiers: [.command, .shift])
                .disabled(isSubmitting)

                Spacer()

                Button {
                    reply(.always)
                } label: {
                    Text("总是允许")
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.bordered)
                .disabled(!risk.allowsAlwaysDecision || isSubmitting)

                if risk.requiresHoldConfirmation {
                    LongPressApproveButton(isDisabled: isSubmitting) {
                        reply(.once)
                    }
                } else {
                    Button {
                        reply(.once)
                    } label: {
                        Text("允许一次")
                            .fontWeight(.semibold)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(OCRTheme.success)
                    .keyboardShortcut("a", modifiers: [.command, .shift])
                    .disabled(isSubmitting)
                }
            }
        }
        .padding(22)
        .frame(minWidth: 340, idealWidth: 500, maxWidth: 560)
    }

    private var riskColor: Color {
        switch risk.level {
        case .normal: return OCRTheme.accentLight
        case .elevated: return OCRTheme.warning
        case .high: return OCRTheme.danger
        }
    }

    private func reply(_ decision: PermissionDecision) {
        isSubmitting = true
        Task {
            await store.respondToPermission(request, decision: decision)
            isSubmitting = false
        }
    }
}

private struct LongPressApproveButton: View {
    let isDisabled: Bool
    let onConfirmed: () -> Void

    @State private var progress: CGFloat = 0
    @State private var holdTask: Task<Void, Never>?

    var body: some View {
        Text(progress > 0 ? "继续按住… \(Int(progress * 100))%" : "长按 1 秒允许一次")
            .font(.subheadline.weight(.semibold))
            .foregroundColor(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        OCRTheme.danger.opacity(0.85)
                        OCRTheme.success
                            .frame(width: geo.size.width * progress)
                    }
                }
            )
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .opacity(isDisabled ? 0.5 : 1.0)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        guard !isDisabled, holdTask == nil else { return }
                        startHold()
                    }
                    .onEnded { _ in
                        cancelHold()
                    }
            )
    }

    private func startHold() {
        let start = Date()
        holdTask = Task { @MainActor in
            while !Task.isCancelled {
                let elapsed = Date().timeIntervalSince(start)
                progress = min(1.0, CGFloat(elapsed / 1.0))
                if elapsed >= 1.0 {
                    holdTask = nil
                    progress = 0
                    onConfirmed()
                    break
                }
                try? await Task.sleep(nanoseconds: 20_000_000)
            }
        }
    }

    private func cancelHold() {
        holdTask?.cancel()
        holdTask = nil
        withAnimation(.easeOut(duration: 0.15)) {
            progress = 0
        }
    }
}
