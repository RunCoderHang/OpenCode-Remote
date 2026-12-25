import SwiftUI
import OpenCodeRemoteCore

public struct GitChangesView: View {
    @EnvironmentObject private var store: AppStore
    @State private var expandedFiles: Set<String> = []

    public init() {}

    public var body: some View {
        VStack(spacing: 0) {
            HStack {
                if let br = store.vcsInfo?.displayBranch {
                    Label(br, systemImage: "arrow.triangle.branch")
                        .font(.caption.weight(.semibold))
                } else {
                    Text("工作区改动")
                        .font(.caption.weight(.semibold))
                }
                Spacer()
                Button {
                    Task { await store.refreshGitChanges() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.caption)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            Divider()

            if store.vcsStatusFiles.isEmpty && store.vcsDiffs.isEmpty {
                OCREmptyStateView(
                    systemImage: "checkmark.circle",
                    title: "工作区干净",
                    subtitle: "当前没有未提交的 Git 改动"
                )
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(store.vcsStatusFiles) { file in
                            VStack(alignment: .leading, spacing: 6) {
                                Button {
                                    if expandedFiles.contains(file.file) {
                                        expandedFiles.remove(file.file)
                                    } else {
                                        expandedFiles.insert(file.file)
                                    }
                                } label: {
                                    HStack(spacing: 8) {
                                        Text(file.shortBadge)
                                            .font(.system(.caption, design: .monospaced).weight(.bold))
                                            .foregroundColor(badgeColor(for: file.status))
                                            .frame(width: 16)
                                        Text((file.file as NSString).lastPathComponent)
                                            .font(.system(size: 12.5, design: .monospaced))
                                            .lineLimit(1)
                                        Spacer()
                                        Text("+\(file.additions) -\(file.deletions)")
                                            .font(.system(.caption2, design: .monospaced))
                                            .foregroundColor(.secondary)
                                    }
                                    .padding(6)
                                    .background(OCRTheme.codeBackground)
                                    .cornerRadius(6)
                                }
                                .buttonStyle(.plain)

                                if expandedFiles.contains(file.file),
                                   let diff = store.vcsDiffs.first(where: { $0.file == file.file }) {
                                    DiffBlockView(
                                        filePath: diff.file,
                                        lines: DiffParser.parseUnifiedPatch(diff.patch)
                                    )
                                }
                            }
                        }

                        Button {
                            Task {
                                await store.sendPromptText("请审阅当前工作区的 Git 改动并生成规范的 commit 提交。")
                            }
                        } label: {
                            Label("让 agent 提交当前改动", systemImage: "paperplane.fill")
                                .font(.caption.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(OCRTheme.accent)
                        .padding(.top, 4)
                    }
                    .padding(10)
                }
            }
        }
    }

    private func badgeColor(for status: String) -> Color {
        switch status {
        case "added": return OCRTheme.success
        case "deleted": return OCRTheme.danger
        default: return OCRTheme.warning
        }
    }
}
