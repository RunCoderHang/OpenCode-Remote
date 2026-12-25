import SwiftUI
import OpenCodeRemoteCore

public struct InspectorPaneView: View {
    @EnvironmentObject private var store: AppStore

    public init() {}

    public var body: some View {
        VStack(spacing: 0) {
            Picker("检查器", selection: $store.inspectorTab) {
                ForEach(InspectorTab.allCases) { tab in
                    Text(tab.title).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .padding(10)

            Divider()

            switch store.inspectorTab {
            case .files:
                FileBrowserView()
            case .git:
                GitChangesView()
            case .terminal:
                TerminalPaneView()
            case .info:
                sessionAndServerInfoView
            }
        }
        .frame(maxHeight: .infinity)
    }

    private var sessionAndServerInfoView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Current Session & Server Summary
                GroupBox("当前会话与环境") {
                    VStack(alignment: .leading, spacing: 8) {
                        infoRow("服务端版本", store.serverInfo.map { "opencode v\($0.version)" } ?? "—")
                        infoRow("当前工作区", store.activeWorkspacePath)
                        infoRow("Git 分支", store.vcsInfo?.displayBranch ?? "—")
                        infoRow("Agent / 模型", "\(store.selectedSession?.agent ?? store.selectedAgentId) · \(store.selectedSession?.model?.id ?? store.selectedModel?.id ?? "默认")")
                        if let tokens = store.selectedSession?.tokens {
                            infoRow("本会话 Token", "入 \(tokens.input ?? 0) / 出 \(tokens.output ?? 0)")
                        }
                        if let cost = store.selectedSession?.cost {
                            infoRow("本会话费用", String(format: "$%.4f", cost))
                        }
                    }
                    .padding(.top, 4)
                }

                // SES-07 Aggregate Session Statistics
                GroupBox {
                    if let stats = store.sessionStats {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                statMetric("会话数", "\(stats.sessions)")
                                statMetric("提问数", "\(stats.prompts)")
                                statMetric("执行步数", "\(stats.steps)")
                            }
                            HStack {
                                statMetric("总输入", formatNumber(stats.tokens.input ?? 0))
                                statMetric("总输出", formatNumber(stats.tokens.output ?? 0))
                                statMetric("总费用", String(format: "$%.2f", stats.cost))
                            }
                            if let totals = stats.tools.totals {
                                infoRow("工具调用", "共 \(totals.calls) 次（成功 \(totals.succeeded) / 失败 \(totals.failed)）")
                            }
                            if !stats.activity.isEmpty {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("近期每日步数（连续活跃 \(stats.streak) 天）")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundColor(.secondary)
                                    let maxSteps = max(1, stats.activity.map(\.steps).max() ?? 1)
                                    ForEach(stats.activity.suffix(5)) { day in
                                        HStack(spacing: 6) {
                                            Text(day.date)
                                                .font(.system(.caption2, design: .monospaced))
                                                .frame(width: 78, alignment: .leading)
                                            GeometryReader { geo in
                                                Capsule()
                                                    .fill(OCRTheme.accentLight)
                                                    .frame(width: max(6, geo.size.width * CGFloat(day.steps) / CGFloat(maxSteps)))
                                            }
                                            .frame(height: 6)
                                            Text("\(day.steps)")
                                                .font(.system(.caption2, design: .monospaced))
                                                .foregroundColor(.secondary)
                                        }
                                    }
                                }
                            }
                        }
                        .padding(.top, 4)
                    } else {
                        Text("暂无统计数据")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .padding(.vertical, 4)
                    }
                } label: {
                    HStack {
                        Text("全局会话统计 (SES-07)")
                        Spacer()
                        Button {
                            Task { await store.loadSessionStats() }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.caption2)
                        }
                        .buttonStyle(.plain)
                    }
                }

                // SET-06 MCP Servers Quick View
                GroupBox {
                    if store.mcpServers.isEmpty {
                        Text("当前项目未配置 MCP 服务器")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .padding(.vertical, 4)
                    } else {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(store.mcpServers) { mcp in
                                HStack {
                                    Circle()
                                        .fill(mcp.isConnected ? OCRTheme.success : OCRTheme.warning)
                                        .frame(width: 7, height: 7)
                                    Text(mcp.title ?? mcp.name)
                                        .font(.caption.weight(.medium))
                                    Spacer()
                                    Text(mcp.statusLabel)
                                        .font(.caption2)
                                        .foregroundColor(.secondary)
                                    Button(mcp.isConnected ? "断开" : "连接") {
                                        Task { await store.toggleMcpServer(mcp) }
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)
                                }
                            }
                        }
                        .padding(.top, 4)
                    }
                } label: {
                    HStack {
                        Text("MCP 服务器 (SET-06)")
                        Spacer()
                        Button {
                            Task { await store.loadMcpServers() }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.caption2)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(12)
        }
    }

    private func statMetric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundColor(.secondary)
            Text(value)
                .font(.system(.callout, design: .monospaced).weight(.bold))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func infoRow(_ key: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(key)
                .font(.caption2.weight(.semibold))
                .foregroundColor(.secondary)
            Text(value)
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
        }
    }

    private func formatNumber(_ n: Int) -> String {
        if n >= 1_000_000 { return String(format: "%.1fM", Double(n) / 1_000_000.0) }
        if n >= 1_000 { return String(format: "%.1fk", Double(n) / 1_000.0) }
        return "\(n)"
    }
}
