import SwiftUI
import UniformTypeIdentifiers
import OpenCodeRemoteCore
#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

public struct ComposerView: View {
    @EnvironmentObject private var store: AppStore
    @State private var showFileImporter = false

    public init() {}

    private var isCurrentSessionRunning: Bool {
        guard let sid = store.selectedSessionID else { return false }
        return store.runningSessionIDs.contains(sid)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !store.matchingSlashCommands.isEmpty {
                slashCommandPopover
            } else if store.activeAtTokenQuery != nil && !store.atMentionCandidates.isEmpty {
                fileMentionPopover
            }

            // Attached `@file` server references + binary image/file attachments (CHAT-07 & CHAT-08)
            if !store.attachedMentionFiles.isEmpty || !store.binaryAttachments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(store.binaryAttachments) { att in
                            binaryAttachmentChip(att)
                        }

                        ForEach(store.attachedMentionFiles, id: \.self) { file in
                            HStack(spacing: 4) {
                                Image(systemName: "doc.text")
                                    .font(.caption2)
                                Text(file)
                                    .font(.system(.caption2, design: .monospaced))
                                    .lineLimit(1)
                                Button {
                                    store.removeAttachedMentionFile(file)
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.caption2)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(OCRTheme.accent.opacity(0.16))
                            .foregroundColor(OCRTheme.accentLight)
                            .cornerRadius(7)
                        }
                    }
                }
            }

            HStack(spacing: 8) {
                agentSelectorMenu
                modelSelectorMenu

                Button {
                    if !store.composerText.hasPrefix("/") {
                        store.composerText = "/" + store.composerText
                    }
                } label: {
                    Text("/ 命令")
                        .font(.caption)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(OCRTheme.codeBackground)
                        .cornerRadius(7)
                }
                .buttonStyle(.plain)

                Button {
                    if store.composerText.isEmpty || store.composerText.hasSuffix(" ") {
                        store.composerText += "@"
                    } else {
                        store.composerText += " @"
                    }
                    store.handleComposerTextChanged()
                } label: {
                    Text("@ 文件")
                        .font(.caption)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(OCRTheme.codeBackground)
                        .cornerRadius(7)
                }
                .buttonStyle(.plain)

                attachmentMenu

                Spacer()
                Text((store.activeWorkspacePath as NSString).lastPathComponent)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundColor(.secondary)
            }

            HStack(alignment: .bottom, spacing: 8) {
                ZStack(alignment: .topLeading) {
                    if store.composerText.isEmpty {
                        Text("发消息，/ 命令，@ 引用远端文件，📎 上传图片或粘贴截图…")
                            .foregroundColor(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 8)
                            .allowsHitTesting(false)
                    }
                    TextEditor(text: $store.composerText)
                        .font(.body)
                        .frame(minHeight: 44, maxHeight: 120)
                        .scrollContentBackground(.hidden)
                        .onChange(of: store.composerText) { _ in
                            store.handleComposerTextChanged()
                        }
                }
                .padding(4)
                .background(OCRTheme.cardBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(Color.secondary.opacity(0.28), lineWidth: 1)
                )
                .cornerRadius(10)

                if isCurrentSessionRunning {
                    Button {
                        Task { await store.interruptCurrentSession() }
                    } label: {
                        Image(systemName: "stop.fill")
                            .foregroundColor(.white)
                            .frame(width: 34, height: 34)
                            .background(OCRTheme.danger)
                            .cornerRadius(9)
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(".", modifiers: [.command])
                    .help("中断运行 (⌘.)")
                } else {
                    Button {
                        Task { await store.sendCurrentPrompt() }
                    } label: {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundColor(.white)
                            .frame(width: 34, height: 34)
                            .background(canSend ? OCRTheme.accent : Color.secondary.opacity(0.35))
                            .cornerRadius(9)
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.return, modifiers: [.command])
                    .disabled(!canSend)
                    .help("发送消息 (⌘↩)")
                }
            }

            #if os(macOS)
            HStack {
                Text("⌘↩ 发送 · ⌘. 中断 · ⌘K 命令面板 · / 命令 · @ 文件 · 📎 图片(≤10MB)")
                    .font(.caption2)
                    .foregroundColor(.secondary)
                Spacer()
                Text(store.activeWorkspacePath)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
            #endif
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.bar)
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.image, .pdf, .plainText, .data],
            allowsMultipleSelection: true
        ) { result in
            handleImportedFiles(result)
        }
    }

    private var attachmentMenu: some View {
        Menu {
            Button {
                #if os(macOS)
                pickFilesMacOS()
                #else
                showFileImporter = true
                #endif
            } label: {
                Label("选择图片或文件 (≤10MB)…", systemImage: "photo.on.rectangle")
            }

            Button {
                pasteImageFromClipboard()
            } label: {
                Label("粘贴剪贴板图片 / 截图", systemImage: "doc.on.clipboard")
            }
        } label: {
            HStack(spacing: 3) {
                Image(systemName: "paperclip")
                Text("附件")
            }
            .font(.caption)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(OCRTheme.codeBackground)
            .cornerRadius(7)
        }
        .buttonStyle(.plain)
    }

    private func binaryAttachmentChip(_ att: ComposerBinaryAttachment) -> some View {
        HStack(spacing: 6) {
            if att.isImage, let thumb = makeThumbnailImage(from: att.data) {
                thumb
                    .resizable()
                    .scaledToFill()
                    .frame(width: 24, height: 24)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
            } else {
                Image(systemName: "paperclip")
                    .font(.caption2)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(att.name)
                    .font(.system(.caption2, design: .monospaced))
                    .lineLimit(1)
                Text(ByteCountFormatter.string(fromByteCount: Int64(att.sizeBytes), countStyle: .file))
                    .font(.system(size: 9))
                    .foregroundColor(.secondary)
            }
            Button {
                store.removeBinaryAttachment(att.id)
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.caption2)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(OCRTheme.cardBackground)
        .overlay(
            RoundedRectangle(cornerRadius: 7)
                .stroke(OCRTheme.accentLight.opacity(0.45), lineWidth: 1)
        )
        .cornerRadius(7)
    }

    private func makeThumbnailImage(from data: Data) -> Image? {
        #if canImport(AppKit)
        guard let nsImg = NSImage(data: data) else { return nil }
        return Image(nsImage: nsImg)
        #elseif canImport(UIKit)
        guard let uiImg = UIImage(data: data) else { return nil }
        return Image(uiImage: uiImg)
        #else
        return nil
        #endif
    }

    #if os(macOS)
    private func pickFilesMacOS() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.image, .pdf, .plainText, .data]
        if panel.runModal() == .OK {
            for url in panel.urls {
                attachFileURL(url)
            }
        }
    }
    #endif

    private func handleImportedFiles(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            for url in urls {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                attachFileURL(url)
            }
        case .failure(let err):
            store.lastErrorBanner = err.localizedDescription
        }
    }

    private func attachFileURL(_ url: URL) {
        do {
            let data = try Data(contentsOf: url)
            let name = url.lastPathComponent
            let mime = ComposerBinaryAttachment.inferMimeType(for: name)
            try store.addBinaryAttachment(name: name, mimeType: mime, data: data)
        } catch {
            store.lastErrorBanner = error.localizedDescription
        }
    }

    private func pasteImageFromClipboard() {
        #if canImport(AppKit)
        let pb = NSPasteboard.general
        if let pngData = pb.data(forType: .png) {
            do {
                let stamp = Int(Date().timeIntervalSince1970)
                try store.addBinaryAttachment(name: "clipboard-\(stamp).png", mimeType: "image/png", data: pngData)
                return
            } catch {
                store.lastErrorBanner = error.localizedDescription
                return
            }
        }
        if let img = NSImage(pasteboard: pb),
           let tiff = img.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff),
           let pngData = rep.representation(using: .png, properties: [:]) {
            do {
                let stamp = Int(Date().timeIntervalSince1970)
                try store.addBinaryAttachment(name: "screenshot-\(stamp).png", mimeType: "image/png", data: pngData)
                return
            } catch {
                store.lastErrorBanner = error.localizedDescription
                return
            }
        }
        store.lastErrorBanner = "剪贴板中没有可粘贴的图片或截图"
        #elseif canImport(UIKit)
        if let img = UIPasteboard.general.image, let pngData = img.pngData() {
            do {
                let stamp = Int(Date().timeIntervalSince1970)
                try store.addBinaryAttachment(name: "clipboard-\(stamp).png", mimeType: "image/png", data: pngData)
                return
            } catch {
                store.lastErrorBanner = error.localizedDescription
                return
            }
        }
        store.lastErrorBanner = "剪贴板中没有可粘贴的图片"
        #endif
    }

    private var slashCommandPopover: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("斜杠命令")
                .font(.caption2.weight(.semibold))
                .foregroundColor(.secondary)
                .padding(.horizontal, 8)
                .padding(.top, 4)

            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(store.matchingSlashCommands.prefix(8)) { cmd in
                        Button {
                            store.applySlashCommandSelection(cmd)
                        } label: {
                            HStack {
                                Text("/\(cmd.name)")
                                    .font(.system(.caption, design: .monospaced).weight(.bold))
                                    .foregroundColor(OCRTheme.accentLight)
                                if let desc = cmd.description {
                                    Text(desc)
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(maxHeight: 180)
        }
        .padding(6)
        .background(OCRTheme.cardBackground)
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.secondary.opacity(0.25), lineWidth: 1)
        )
        .cornerRadius(10)
    }

    private var fileMentionPopover: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("引用工作区文件")
                .font(.caption2.weight(.semibold))
                .foregroundColor(.secondary)
                .padding(.horizontal, 8)
                .padding(.top, 4)

            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(store.atMentionCandidates.prefix(8)) { entry in
                        Button {
                            store.applyFileMentionSelection(entry)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "doc.text")
                                    .font(.caption2)
                                    .foregroundColor(OCRTheme.accentLight)
                                Text(entry.cleanPath)
                                    .font(.system(.caption, design: .monospaced))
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
            }
            .frame(maxHeight: 180)
        }
        .padding(6)
        .background(OCRTheme.cardBackground)
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.secondary.opacity(0.25), lineWidth: 1)
        )
        .cornerRadius(10)
    }

    private var canSend: Bool {
        let hasText = !store.composerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return (hasText || !store.binaryAttachments.isEmpty) && !store.isSendingMessage
    }

    private var agentSelectorMenu: some View {
        Menu {
            ForEach(store.visibleAgents) { agent in
                Button {
                    Task { await store.changeActiveAgent(agent.id) }
                } label: {
                    HStack {
                        Text("\(agent.name) (\(agent.id))")
                        if agent.id == store.selectedAgentId {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "cpu")
                Text(store.selectedAgentId)
                    .fontWeight(.semibold)
                Image(systemName: "chevron.down")
                    .font(.caption2)
            }
            .font(.caption)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(OCRTheme.codeBackground)
            .cornerRadius(7)
        }
        .buttonStyle(.plain)
    }

    private var modelSelectorMenu: some View {
        Menu {
            ForEach(store.models, id: \.uniqueKey) { m in
                Button {
                    Task { await store.changeActiveModel(m.asRef) }
                } label: {
                    HStack {
                        Text("\(m.name) (\(m.providerID))")
                        if m.asRef == store.selectedModel {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "sparkles")
                Text(store.selectedModel?.id ?? "默认模型")
                    .fontWeight(.semibold)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.caption2)
            }
            .font(.caption)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(OCRTheme.codeBackground)
            .cornerRadius(7)
        }
        .buttonStyle(.plain)
    }
}
