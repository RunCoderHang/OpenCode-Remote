import SwiftUI
import OpenCodeRemoteCore

public struct FileBrowserView: View {
    @EnvironmentObject private var store: AppStore
    @State private var showFileSheet = false

    public init() {}

    public var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text((store.activeWorkspacePath as NSString).lastPathComponent)
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.secondary)
                Spacer()
                Button {
                    Task {
                        store.directoryEntriesByPath = [:]
                        store.expandedDirectories = []
                        if let entries = try? await store.apiClient.listDirectory(directory: store.activeWorkspacePath) {
                            store.directoryEntriesByPath[""] = entries
                        }
                    }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.caption)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            Divider()

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.caption)
                    .foregroundColor(.secondary)
                TextField("模糊搜索文件 (FILE-03)…", text: Binding(
                    get: { store.fileSearchQuery },
                    set: { store.updateFileSearchQuery($0) }
                ))
                .textFieldStyle(.plain)
                .font(.caption)
                if !store.fileSearchQuery.isEmpty {
                    Button {
                        store.updateFileSearchQuery("")
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(OCRTheme.codeBackground)
            .cornerRadius(7)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)

            Divider()

            ScrollView {
                if !store.fileSearchQuery.trimmingCharacters(in: .whitespaces).isEmpty {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(store.fileSearchResults) { entry in
                            Button {
                                if !entry.isDirectory {
                                    Task {
                                        await store.openFilePreview(entry.cleanPath)
                                        showFileSheet = true
                                    }
                                }
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: entry.isDirectory ? "folder" : "doc.text")
                                        .foregroundColor(entry.isDirectory ? OCRTheme.accentLight : .secondary)
                                        .font(.caption)
                                    Text(entry.cleanPath)
                                        .font(.system(size: 12, design: .monospaced))
                                        .lineLimit(1)
                                    Spacer()
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(6)
                } else {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        FileTreeBranchView(
                            parentPath: "",
                            depth: 0,
                            onOpenFile: { path in
                                Task {
                                    await store.openFilePreview(path)
                                    showFileSheet = true
                                }
                            }
                        )
                    }
                    .padding(8)
                }
            }
        }
        .sheet(isPresented: $showFileSheet) {
            FileReadOnlyPreviewSheet()
                .environmentObject(store)
        }
    }
}

private struct FileTreeBranchView: View {
    @EnvironmentObject private var store: AppStore
    let parentPath: String
    let depth: Int
    let onOpenFile: (String) -> Void

    var body: some View {
        let entries = store.directoryEntriesByPath[parentPath] ?? []
        ForEach(entries) { entry in
            let relPath = entry.cleanPath
            if entry.isDirectory {
                let isExpanded = store.expandedDirectories.contains(relPath)
                Button {
                    Task { await store.toggleDirectory(relPath) }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(.secondary)
                            .frame(width: 12)
                        Image(systemName: isExpanded ? "folder.fill" : "folder")
                            .foregroundColor(OCRTheme.accentLight)
                            .font(.caption)
                        Text(entry.name)
                            .font(.system(size: 12.5))
                            .lineLimit(1)
                        Spacer()
                    }
                    .padding(.leading, CGFloat(depth * 14))
                    .padding(.vertical, 4)
                    .padding(.horizontal, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if isExpanded {
                    FileTreeBranchView(parentPath: relPath, depth: depth + 1, onOpenFile: onOpenFile)
                }
            } else {
                Button {
                    onOpenFile(relPath)
                } label: {
                    HStack(spacing: 6) {
                        Spacer().frame(width: 12)
                        Image(systemName: "doc.text")
                            .foregroundColor(.secondary)
                            .font(.caption)
                        Text(entry.name)
                            .font(.system(size: 12.5))
                            .lineLimit(1)
                        Spacer()
                    }
                    .padding(.leading, CGFloat(depth * 14))
                    .padding(.vertical, 4)
                    .padding(.horizontal, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

private struct FileReadOnlyPreviewSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var jumpLineText: String = ""

    private var lines: [String] {
        (store.previewFileContent ?? "").components(separatedBy: "\n")
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "doc.text.magnifyingglass")
                    .foregroundColor(OCRTheme.accentLight)
                Text(store.previewFilePath ?? "文件预览")
                    .font(.system(.subheadline, design: .monospaced).weight(.semibold))
                    .lineLimit(1)
                Text("只读")
                    .font(.caption2)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.secondary.opacity(0.15))
                    .cornerRadius(4)
                Spacer()
                if let content = store.previewFileContent {
                    Button("复制全文") {
                        ClipboardHelper.copy(content)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                Button("关闭") {
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .tint(OCRTheme.accent)
                .controlSize(.small)
            }
            .padding(12)

            Divider()

            if store.isLoadingFilePreview {
                VStack {
                    ProgressView("正在读取远端文件…")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let err = store.previewFileError {
                OCREmptyStateView(
                    systemImage: "exclamationmark.triangle",
                    title: "无法预览该文件",
                    subtitle: err
                )
            } else {
                ScrollViewReader { proxy in
                    VStack(spacing: 0) {
                        HStack(spacing: 8) {
                            Text("共 \(lines.count) 行")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                            Spacer()
                            TextField("跳转行号", text: $jumpLineText)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 90)
                                .font(.caption)
                                .onSubmit {
                                    if let target = Int(jumpLineText), target >= 1, target <= lines.count {
                                        proxy.scrollTo(target, anchor: .center)
                                    }
                                }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(OCRTheme.codeBackground)

                        Divider()

                        ScrollView([.vertical, .horizontal]) {
                            LazyVStack(alignment: .leading, spacing: 0) {
                                ForEach(Array(lines.enumerated()), id: \.offset) { idx, line in
                                    HStack(spacing: 10) {
                                        Text("\(idx + 1)")
                                            .font(.system(size: 12, design: .monospaced))
                                            .foregroundColor(.secondary)
                                            .frame(width: 44, alignment: .trailing)
                                        Text(highlightedLine(line))
                                            .font(.system(size: 12.5, design: .monospaced))
                                            .textSelection(.enabled)
                                    }
                                    .padding(.vertical, 1)
                                    .padding(.trailing, 16)
                                    .id(idx + 1)
                                }
                            }
                            .padding(.vertical, 8)
                        }
                    }
                }
            }
        }
        .frame(minWidth: 580, idealWidth: 780, minHeight: 460, idealHeight: 620)
    }

    private func highlightedLine(_ raw: String) -> AttributedString {
        var attr = AttributedString(raw)
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("//") || trimmed.hasPrefix("#") {
            attr.foregroundColor = .secondary
            return attr
        }
        let keywords = ["import ", "func ", "struct ", "class ", "enum ", "let ", "var ", "return ", "export ", "const ", "async ", "await ", "public ", "private "]
        for kw in keywords {
            if let range = attr.range(of: kw) {
                attr[range].foregroundColor = OCRTheme.accentLight
            }
        }
        return attr
    }
}
