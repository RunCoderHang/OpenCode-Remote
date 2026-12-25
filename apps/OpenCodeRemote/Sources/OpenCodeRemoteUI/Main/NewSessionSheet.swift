import SwiftUI
import OpenCodeRemoteCore

public struct NewSessionSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var title: String = ""
    @State private var chosenAgent: String = "build"
    @State private var chosenModelKey: String = ""
    @State private var isCreating = false

    public init() {}

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("新建会话")
                .font(.headline)

            VStack(alignment: .leading, spacing: 6) {
                Text("工作区")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.secondary)
                Text(store.activeWorkspacePath)
                    .font(.system(.caption, design: .monospaced))
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(OCRTheme.codeBackground)
                    .cornerRadius(6)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("标题（可选，留空由 opencode 自动生成）")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.secondary)
                TextField("例如：重构认证中间件并补充测试", text: $title)
                    .textFieldStyle(.roundedBorder)
            }

            if !store.visibleAgents.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Agent")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.secondary)
                    Picker("Agent", selection: $chosenAgent) {
                        ForEach(store.visibleAgents) { agent in
                            Text("\(agent.name) (\(agent.id))").tag(agent.id)
                        }
                    }
                    .labelsHidden()
                }
            }

            if !store.models.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("模型")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.secondary)
                    Picker("模型", selection: $chosenModelKey) {
                        ForEach(store.models, id: \.uniqueKey) { m in
                            Text("\(m.name) (\(m.providerID))").tag(m.uniqueKey)
                        }
                    }
                    .labelsHidden()
                }
            }

            HStack {
                Spacer()
                Button("取消") {
                    dismiss()
                }
                .buttonStyle(.bordered)

                Button {
                    isCreating = true
                    let modelRef = store.models.first(where: { $0.uniqueKey == chosenModelKey })?.asRef ?? store.selectedModel
                    Task {
                        await store.createNewSession(
                            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                            agent: chosenAgent,
                            model: modelRef
                        )
                        isCreating = false
                        dismiss()
                    }
                } label: {
                    HStack(spacing: 6) {
                        if isCreating { ProgressView().controlSize(.small) }
                        Text("创建")
                            .fontWeight(.semibold)
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(OCRTheme.accent)
                .disabled(isCreating)
            }
            .padding(.top, 6)
        }
        .padding(22)
        .frame(minWidth: 340, idealWidth: 420)
        .onAppear {
            chosenAgent = store.selectedAgentId
            chosenModelKey = store.selectedModel?.displayKey ?? store.models.first?.uniqueKey ?? ""
        }
    }
}
