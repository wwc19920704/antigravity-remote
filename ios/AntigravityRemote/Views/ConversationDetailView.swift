import SwiftUI

struct ConversationDetailView: View {
    @Environment(AntigravityAPIClient.self) private var api

    @State var conversation: Conversation
    @State private var messages: [TranscriptMessage] = []
    @State private var isLoadingTranscript = false
    @State private var showingRenameAlert = false
    @State private var newTitle = ""
    @State private var followUpPrompt = ""
    @State private var followUpModel: ModelTier = .flash
    @State private var isSendingFollowUp = false
    @State private var errorMessage: String?

    var body: some View {
        ScrollViewReader { proxy in
            List {
                Section("状态与信息") {
                    HStack {
                        Text("运行状态")
                        Spacer()
                        RunStateBadge(state: conversation.runStateEnum)
                    }
                    HStack {
                        Text("对话 ID")
                        Spacer()
                        Text(conversation.id)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    if let summary = conversation.state?.summary, !summary.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("摘要")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(summary)
                                .font(.subheadline)
                        }
                    }
                }

                Section("实时记录 (Transcript)") {
                    if isLoadingTranscript && messages.isEmpty {
                        ProgressView("正在读取对话记录...")
                    } else if messages.isEmpty {
                        Text("暂无可显示的本地记录（新任务启动后稍等片刻下拉刷新）。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(messages) { msg in
                            TranscriptBubble(message: msg)
                                .id(msg.id)
                                .listRowSeparator(.hidden)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .refreshable {
                await refreshAll()
            }
            .safeAreaInset(edge: .bottom) {
                QuickCommandBar(
                    text: $followUpPrompt,
                    model: $followUpModel,
                    isSending: isSendingFollowUp,
                    placeholder: "发送新指令（将创建关联任务）..."
                ) {
                    Task { await sendFollowUp() }
                }
            }
            .onChange(of: messages.count) {
                if let lastId = messages.last?.id {
                    withAnimation {
                        proxy.scrollTo(lastId, anchor: .bottom)
                    }
                }
            }
        }
        .navigationTitle(conversation.displayTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        newTitle = conversation.displayTitle
                        showingRenameAlert = true
                    } label: {
                        Label("重命名", systemImage: "pencil")
                    }

                    Button {
                        Task { await togglePin() }
                    } label: {
                        Label(conversation.isPinned ? "取消置顶" : "置顶", systemImage: "pin")
                    }

                    Button {
                        Task { await toggleStar() }
                    } label: {
                        Label(conversation.isStarred ? "取消星标" : "星标", systemImage: "star")
                    }

                    Button {
                        Task { await refreshAll() }
                    } label: {
                        Label("立即刷新", systemImage: "arrow.clockwise")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .alert("重命名对话", isPresented: $showingRenameAlert) {
            TextField("新标题", text: $newTitle)
            Button("取消", role: .cancel) {}
            Button("保存") {
                Task { await rename() }
            }
        }
        .alert("提示", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("确定", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
        .task {
            await refreshAll()
            while !Task.isCancelled {
                let interval = max(2.0, api.autoRefreshSeconds)
                try? await Task.sleep(for: .seconds(interval))
                if conversation.runStateEnum == .running {
                    await refreshAll()
                }
            }
        }
    }

    private func sendFollowUp() async {
        let prompt = followUpPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { return }
        isSendingFollowUp = true
        defer { isSendingFollowUp = false }

        let contextPrompt = "继续任务「\(conversation.displayTitle)」(参考对话 \(conversation.id))：\n\(prompt)"
        do {
            let created = try await api.createConversation(
                title: nil,
                model: followUpModel,
                tags: ["ios-remote"],
                prompt: contextPrompt
            )
            followUpPrompt = ""
            self.conversation = created
            await refreshAll()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func refreshAll() async {
        isLoadingTranscript = true
        defer { isLoadingTranscript = false }
        do {
            async let updatedConv = api.getConversation(id: conversation.id)
            async let transcript = api.fetchTranscript(conversationId: conversation.id)
            self.conversation = try await updatedConv
            self.messages = try await transcript
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func rename() async {
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        do {
            self.conversation = try await api.updateConversation(
                id: conversation.id,
                payload: UpdateConversationPayload(title: trimmed)
            )
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func togglePin() async {
        do {
            self.conversation = try await api.updateConversation(
                id: conversation.id,
                payload: UpdateConversationPayload(pinned: !conversation.isPinned)
            )
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func toggleStar() async {
        do {
            self.conversation = try await api.updateConversation(
                id: conversation.id,
                payload: UpdateConversationPayload(starred: !conversation.isStarred)
            )
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct TranscriptBubble: View {
    let message: TranscriptMessage

    var body: some View {
        VStack(alignment: message.isUser ? .trailing : .leading, spacing: 4) {
            HStack(spacing: 6) {
                if !message.isUser {
                    Text(message.role.uppercased())
                        .font(.caption2.bold())
                        .foregroundStyle(.secondary)
                }
                if let tool = message.toolName {
                    Text("工具: \(tool)")
                        .font(.caption2.monospaced())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.blue.opacity(0.12), in: Capsule())
                        .foregroundStyle(.blue)
                }
                if message.isUser {
                    Spacer()
                    Text("我")
                        .font(.caption2.bold())
                        .foregroundStyle(.secondary)
                }
            }

            if !message.text.isEmpty {
                Text(message.text)
                    .font(.subheadline)
                    .textSelection(.enabled)
                    .padding(10)
                    .background(
                        message.isUser ? Color.accentColor.opacity(0.16) : Color(.secondarySystemBackground),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                    )
            }
        }
        .frame(maxWidth: .infinity, alignment: message.isUser ? .trailing : .leading)
        .padding(.vertical, 2)
    }
}
