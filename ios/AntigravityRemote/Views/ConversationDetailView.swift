import SwiftUI

struct ConversationDetailView: View {
    @Environment(AntigravityAPIClient.self) private var api

    @State var conversation: Conversation
    @State private var messages: [TranscriptMessage] = []
    @State private var isLoadingTranscript = false
    @State private var showingRenameAlert = false
    @State private var newTitle = ""

    @State private var inputPrompt = ""
    @State private var selectedProjectId: String = ""
    @State private var selectedModelId: String = "gemini-4-carbon"
    @State private var selectedEffort: ReasoningEffort = .low
    @State private var hasInitializedSelectors = false
    @State private var isSending = false
    @State private var errorMessage: String?

    private var currentModelOption: ModelOption {
        api.models.first(where: { $0.id == selectedModelId }) ?? ModelOption.fallbackModels[0]
    }

    private var currentProjectName: String {
        if let found = api.projects.first(where: { $0.id == selectedProjectId }) {
            return found.name
        }
        return conversation.resolvedProjectName
    }

    var body: some View {
        ScrollViewReader { proxy in
            List {
                Section {
                    HStack {
                        Label(currentProjectName, systemImage: "folder.fill")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Color.accentColor)
                        Spacer()
                        RunStateBadge(state: conversation.runStateEnum)
                    }
                    if let summary = conversation.state?.summary, !summary.isEmpty, summary != conversation.displayTitle {
                        Text(summary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("对话内容") {
                    if isLoadingTranscript && messages.isEmpty {
                        ProgressView("正在加载对话消息...")
                    } else if messages.isEmpty {
                        Text("正在等待 Antigravity 响应，下拉可刷新最新输出...")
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
                ConversationComposerBar(
                    text: $inputPrompt,
                    projects: api.projects,
                    selectedProjectId: $selectedProjectId,
                    currentProjectName: currentProjectName,
                    models: api.models,
                    selectedModelId: $selectedModelId,
                    currentModel: currentModelOption,
                    selectedEffort: $selectedEffort,
                    isSending: isSending
                ) {
                    Task { await sendInCurrentConversation() }
                }
            }
            .onChange(of: messages.count) {
                if let lastId = messages.last?.id {
                    withAnimation {
                        proxy.scrollTo(lastId, anchor: .bottom)
                    }
                }
            }
            .onChange(of: api.pushSignalCounter) {
                Task { await refreshAll() }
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
                        Label("重命名对话", systemImage: "pencil")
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
        .onAppear {
            api.activeViewingConversationId = conversation.id
        }
        .onDisappear {
            if api.activeViewingConversationId == conversation.id {
                api.activeViewingConversationId = nil
            }
        }
        .task {
            if !hasInitializedSelectors {
                selectedProjectId = conversation.projectId
            }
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

    private func applyLastModelIfNeeded(_ rawModel: String?) {
        guard !hasInitializedSelectors else { return }
        hasInitializedSelectors = true
        guard let rawModel, !rawModel.isEmpty else { return }

        for effort in ReasoningEffort.allCases {
            let suffix = "-\(effort.rawValue)"
            if rawModel.hasSuffix(suffix) {
                let base = String(rawModel.dropLast(suffix.count))
                if api.models.contains(where: { $0.id == base }) {
                    selectedModelId = base
                    selectedEffort = effort
                    return
                }
            }
        }
        if api.models.contains(where: { $0.id == rawModel }) {
            selectedModelId = rawModel
        }
    }

    private func sendInCurrentConversation() async {
        let prompt = inputPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { return }
        isSending = true
        defer { isSending = false }

        do {
            let updated = try await api.sendMessageInConversation(
                conversationId: conversation.id,
                prompt: prompt,
                modelId: selectedModelId,
                effort: currentModelOption.supportsEffort ? selectedEffort : nil,
                projectId: selectedProjectId.isEmpty ? conversation.projectId : selectedProjectId
            )
            inputPrompt = ""
            self.conversation = updated
            api.activeViewingConversationId = updated.id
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
            async let transcriptRes = api.fetchTranscript(conversationId: conversation.id)
            let (conv, trans) = try await (updatedConv, transcriptRes)
            self.conversation = conv
            self.messages = trans.messages
            applyLastModelIfNeeded(trans.lastModel)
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

private struct ConversationComposerBar: View {
    @Binding var text: String
    let projects: [ProjectItem]
    @Binding var selectedProjectId: String
    let currentProjectName: String
    let models: [ModelOption]
    @Binding var selectedModelId: String
    let currentModel: ModelOption
    @Binding var selectedEffort: ReasoningEffort
    let isSending: Bool
    let onSend: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if !projects.isEmpty {
                        Menu {
                            ForEach(projects) { proj in
                                Button {
                                    selectedProjectId = proj.id
                                } label: {
                                    HStack {
                                        Text("📁 \(proj.name)")
                                        if proj.id == selectedProjectId {
                                            Image(systemName: "checkmark")
                                        }
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "folder.fill")
                                Text(currentProjectName)
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.system(size: 9))
                            }
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color(.tertiarySystemFill), in: Capsule())
                        }
                    }

                    Menu {
                        ForEach(models) { model in
                            Button {
                                selectedModelId = model.id
                            } label: {
                                HStack {
                                    Text(model.name)
                                    if model.id == selectedModelId {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "cpu")
                            Text(currentModel.name)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 9))
                        }
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color(.tertiarySystemFill), in: Capsule())
                    }

                    if currentModel.supportsEffort {
                        Menu {
                            ForEach(ReasoningEffort.allCases) { effort in
                                Button {
                                    selectedEffort = effort
                                } label: {
                                    HStack {
                                        Text(effort.label)
                                        if effort == selectedEffort {
                                            Image(systemName: "checkmark")
                                        }
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "brain")
                                Text("推理: \(selectedEffort.shortLabel)")
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.system(size: 9))
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color.accentColor.opacity(0.14), in: Capsule())
                        }
                    }
                }
                .padding(.horizontal, 12)
            }

            HStack(spacing: 8) {
                TextField("继续当前对话...", text: $text, axis: .vertical)
                    .lineLimit(1...5)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))

                Button(action: onSend) {
                    if isSending {
                        ProgressView()
                            .frame(width: 32, height: 32)
                    } else {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.system(size: 32))
                    }
                }
                .disabled(isSending || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal, 12)
        }
        .padding(.vertical, 8)
        .background(.ultraThinMaterial)
    }
}

private struct TranscriptBubble: View {
    let message: TranscriptMessage

    var body: some View {
        VStack(alignment: message.isUser ? .trailing : .leading, spacing: 6) {
            HStack(spacing: 6) {
                if !message.isUser {
                    Text(message.model ?? "Antigravity")
                        .font(.caption2.bold())
                        .foregroundStyle(.secondary)
                }
                if let tools = message.toolNames, !tools.isEmpty {
                    Text("工具×\(tools.count)")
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

            if let imgs = message.images, !imgs.isEmpty {
                VStack(alignment: message.isUser ? .trailing : .leading, spacing: 8) {
                    ForEach(imgs) { img in
                        RemoteChatImageView(imageItem: img)
                    }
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
