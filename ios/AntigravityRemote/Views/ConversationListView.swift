import SwiftUI

struct ConversationListView: View {
    @Environment(AntigravityAPIClient.self) private var api

    @State private var searchText = ""
    @State private var includeArchived = false
    @State private var showingNewSheet = false
    @State private var quickPrompt = ""
    @State private var quickModel: ModelTier = .flash
    @State private var isSendingQuick = false
    @State private var navigationPath = NavigationPath()
    @State private var errorMessage: String?

    private var filteredConversations: [Conversation] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return api.conversations }
        return api.conversations.filter { conv in
            conv.displayTitle.lowercased().contains(query) ||
            (conv.state?.summary?.lowercased().contains(query) ?? false) ||
            conv.id.lowercased().contains(query)
        }
    }

    var body: some View {
        NavigationStack(path: $navigationPath) {
            Group {
                if !api.isConfigured {
                    ContentUnavailableView(
                        "尚未连接电脑",
                        systemImage: "wifi.exclamationmark",
                        description: Text("请先切换到「设置」页面，输入电脑端 Bridge 服务器地址和 Token。")
                    )
                } else if api.isLoading && api.conversations.isEmpty {
                    ProgressView("正在同步 Antigravity 对话...")
                } else if filteredConversations.isEmpty {
                    ContentUnavailableView(
                        "暂无对话",
                        systemImage: "tray",
                        description: Text("在下方输入框直接输入指令发送，或点击右上角 + 号新建远程任务。")
                    )
                } else {
                    List {
                        if let err = api.lastError {
                            Section {
                                Label(err, systemImage: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.red)
                                    .font(.footnote)
                            }
                        }

                        ForEach(filteredConversations) { conv in
                            NavigationLink(value: conv) {
                                ConversationRow(conversation: conv)
                            }
                            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                Button {
                                    Task { await togglePin(conv) }
                                } label: {
                                    Label(conv.isPinned ? "取消置顶" : "置顶", systemImage: conv.isPinned ? "pin.slash" : "pin.fill")
                                }
                                .tint(.orange)

                                Button {
                                    Task { await toggleStar(conv) }
                                } label: {
                                    Label(conv.isStarred ? "取消星标" : "星标", systemImage: conv.isStarred ? "star.slash" : "star.fill")
                                }
                                .tint(.yellow)
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button(role: .destructive) {
                                    Task { await delete(conv) }
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }

                                Button {
                                    Task { await toggleArchive(conv) }
                                } label: {
                                    Label(conv.isArchived ? "恢复" : "归档", systemImage: conv.isArchived ? "tray.and.arrow.up" : "archivebox")
                                }
                                .tint(.indigo)
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                    .refreshable {
                        await api.fetchConversations(includeArchived: includeArchived)
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if api.isConfigured {
                    QuickCommandBar(
                        text: $quickPrompt,
                        model: $quickModel,
                        isSending: isSendingQuick,
                        placeholder: "输入指令远程发给 Antigravity..."
                    ) {
                        Task { await sendQuickCommand() }
                    }
                }
            }
            .navigationTitle("Antigravity")
            .navigationDestination(for: Conversation.self) { conv in
                ConversationDetailView(conversation: conv)
            }
            .searchable(text: $searchText, prompt: "搜索对话标题或摘要")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Toggle("显示已归档对话", isOn: $includeArchived)
                    } label: {
                        Image(systemName: "line.3.horizontal.decrease.circle")
                    }
                }

                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showingNewSheet = true
                    } label: {
                        Image(systemName: "plus.circle.fill")
                            .font(.title3)
                    }
                    .disabled(!api.isConfigured)
                }
            }
            .sheet(isPresented: $showingNewSheet) {
                NewConversationSheet()
            }
            .alert("操作失败", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("确定", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
            .task(id: includeArchived) {
                if api.isConfigured {
                    await api.fetchConversations(includeArchived: includeArchived)
                }
            }
        }
    }

    private func sendQuickCommand() async {
        let prompt = quickPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { return }
        isSendingQuick = true
        defer { isSendingQuick = false }

        do {
            let created = try await api.createConversation(
                title: nil,
                model: quickModel,
                tags: ["ios-remote"],
                prompt: prompt
            )
            quickPrompt = ""
            navigationPath.append(created)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func togglePin(_ conv: Conversation) async {
        do {
            _ = try await api.updateConversation(id: conv.id, payload: UpdateConversationPayload(pinned: !conv.isPinned))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func toggleStar(_ conv: Conversation) async {
        do {
            _ = try await api.updateConversation(id: conv.id, payload: UpdateConversationPayload(starred: !conv.isStarred))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func toggleArchive(_ conv: Conversation) async {
        do {
            _ = try await api.updateConversation(id: conv.id, payload: UpdateConversationPayload(archived: !conv.isArchived))
            await api.fetchConversations(includeArchived: includeArchived)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func delete(_ conv: Conversation) async {
        do {
            try await api.deleteConversation(id: conv.id)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct QuickCommandBar: View {
    @Binding var text: String
    @Binding var model: ModelTier
    let isSending: Bool
    let placeholder: String
    let onSend: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(ModelTier.allCases) { tier in
                    Button {
                        model = tier
                    } label: {
                        HStack {
                            Text(tier.displayName)
                            if tier == model {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                Text(model == .pro ? "Pro" : (model == .flashLite ? "Lite" : "Flash"))
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(.thinMaterial, in: Capsule())
            }

            TextField(placeholder, text: $text, axis: .vertical)
                .lineLimit(1...4)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .submitLabel(.send)
                .onSubmit {
                    if !isSending && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        onSend()
                    }
                }

            Button(action: onSend) {
                if isSending {
                    ProgressView()
                        .frame(width: 32, height: 32)
                } else {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 30))
                }
            }
            .disabled(isSending || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial)
    }
}

private struct ConversationRow: View {
    let conversation: Conversation

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                if conversation.isPinned {
                    Image(systemName: "pin.fill")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
                if conversation.isStarred {
                    Image(systemName: "star.fill")
                        .font(.caption2)
                        .foregroundStyle(.yellow)
                }
                Text(conversation.displayTitle)
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                RunStateBadge(state: conversation.runStateEnum)
            }

            if let summary = conversation.state?.summary, !summary.isEmpty, summary != conversation.displayTitle {
                Text(summary)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            HStack {
                if let tags = conversation.annotations?.tags ?? conversation.metadata?.tags, !tags.isEmpty {
                    ForEach(tags.prefix(3), id: \.self) { tag in
                        Text("#\(tag)")
                            .font(.caption2)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.quaternary, in: Capsule())
                    }
                }
                Spacer()
                Text(conversation.formattedUpdateTime)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 4)
    }
}

struct RunStateBadge: View {
    let state: RunState

    var color: Color {
        switch state {
        case .idle: return .green
        case .running: return .blue
        case .cancelling: return .orange
        }
    }

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: state.systemImage)
            Text(state.label)
        }
        .font(.caption2.weight(.semibold))
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .foregroundStyle(color)
        .background(color.opacity(0.14), in: Capsule())
    }
}
