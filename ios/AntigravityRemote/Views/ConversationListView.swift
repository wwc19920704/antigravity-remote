import SwiftUI

private struct ProjectSectionGroup: Identifiable {
    let id: String
    let name: String
    let conversations: [Conversation]
}

struct ConversationListView: View {
    @Environment(AntigravityAPIClient.self) private var api
    @Binding var selectedTab: Int

    @State private var searchText = ""
    @State private var includeArchived = false
    @State private var showingNewSheet = false
    @State private var presetProjectId: String?
    @State private var collapsedProjects: Set<String> = []
    @State private var navigationPath = NavigationPath()
    @State private var errorMessage: String?

    private var filteredConversations: [Conversation] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return api.conversations }
        return api.conversations.filter { conv in
            conv.displayTitle.lowercased().contains(query) ||
            conv.resolvedProjectName.lowercased().contains(query) ||
            (conv.state?.summary?.lowercased().contains(query) ?? false) ||
            conv.id.lowercased().contains(query)
        }
    }

    private var groupedByProject: [ProjectSectionGroup] {
        var dict: [String: [Conversation]] = [:]
        var names: [String: String] = [:]

        for p in api.projects {
            names[p.id] = p.name
        }

        for conv in filteredConversations {
            let key = conv.projectId.isEmpty ? "ungrouped" : conv.projectId
            dict[key, default: []].append(conv)
            if names[key] == nil {
                names[key] = conv.resolvedProjectName
            }
        }

        return dict.map { key, convs in
            let sorted = convs.sorted { lhs, rhs in
                if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
                return (lhs.state?.updateTime ?? "") > (rhs.state?.updateTime ?? "")
            }
            return ProjectSectionGroup(
                id: key,
                name: names[key] ?? "未分组",
                conversations: sorted
            )
        }
        .sorted { lhs, rhs in
            let lt = lhs.conversations.first?.state?.updateTime ?? ""
            let rt = rhs.conversations.first?.state?.updateTime ?? ""
            return lt > rt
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
                    ProgressView("正在同步项目与对话...")
                } else {
                    List {
                        Section {
                            Button {
                                presetProjectId = api.projects.first?.id
                                showingNewSheet = true
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: "plus.circle.fill")
                                        .font(.title3)
                                    Text("新建对话 (New Conversation)")
                                        .fontWeight(.semibold)
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.caption)
                                        .foregroundStyle(.tertiary)
                                }
                                .padding(.vertical, 4)
                            }
                        }

                        if let err = api.lastError {
                            Section {
                                Label(err, systemImage: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.red)
                                    .font(.footnote)
                            }
                        }

                        if groupedByProject.isEmpty {
                            Section {
                                Text("暂无对话，点击上方「新建对话」开始任务。")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        } else {
                            ForEach(groupedByProject) { group in
                                Section {
                                    if !collapsedProjects.contains(group.id) {
                                        ForEach(group.conversations) { conv in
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
                                } header: {
                                    HStack(spacing: 6) {
                                        Button {
                                            withAnimation {
                                                if collapsedProjects.contains(group.id) {
                                                    collapsedProjects.remove(group.id)
                                                } else {
                                                    collapsedProjects.insert(group.id)
                                                }
                                            }
                                        } label: {
                                            HStack(spacing: 6) {
                                                Image(systemName: collapsedProjects.contains(group.id) ? "folder" : "folder.fill")
                                                    .foregroundStyle(Color.accentColor)
                                                Text(group.name)
                                                    .font(.subheadline.weight(.semibold))
                                                    .foregroundStyle(.primary)
                                                    .textCase(nil)
                                                Text("(\(group.conversations.count))")
                                                    .font(.caption)
                                                    .foregroundStyle(.secondary)
                                                Image(systemName: collapsedProjects.contains(group.id) ? "chevron.right" : "chevron.down")
                                                    .font(.caption2)
                                                    .foregroundStyle(.secondary)
                                            }
                                        }
                                        .buttonStyle(.plain)

                                        Spacer()

                                        if group.id != "ungrouped" {
                                            Button {
                                                presetProjectId = group.id
                                                showingNewSheet = true
                                            } label: {
                                                Image(systemName: "plus")
                                                    .font(.caption.weight(.bold))
                                                    .padding(4)
                                            }
                                            .buttonStyle(.plain)
                                            .foregroundStyle(Color.accentColor)
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                    .refreshable {
                        await api.fetchConversations(includeArchived: includeArchived)
                    }
                }
            }
            .navigationTitle("Projects")
            .navigationDestination(for: Conversation.self) { conv in
                ConversationDetailView(conversation: conv)
            }
            .searchable(text: $searchText, prompt: "搜索项目或对话标题")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    HStack(spacing: 10) {
                        Menu {
                            Toggle("显示已归档对话", isOn: $includeArchived)
                            Button {
                                selectedTab = 1
                            } label: {
                                Label("View Usage (用量统计)", systemImage: "chart.bar.xaxis")
                            }
                        } label: {
                            Image(systemName: "line.3.horizontal.decrease.circle")
                        }

                        if api.isConfigured {
                            Circle()
                                .fill(api.isSSEConnected ? Color.green : Color.orange)
                                .frame(width: 8, height: 8)
                                .accessibilityLabel(api.isSSEConnected ? "实时推送已连接" : "实时推送重连中")
                        }
                    }
                }

                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        selectedTab = 1
                    } label: {
                        Image(systemName: "chart.bar.xaxis")
                    }
                    .disabled(!api.isConfigured)

                    Button {
                        presetProjectId = api.projects.first?.id
                        showingNewSheet = true
                    } label: {
                        Image(systemName: "square.and.pencil")
                    }
                    .disabled(!api.isConfigured)
                }
            }
            .sheet(isPresented: $showingNewSheet) {
                NewConversationSheet(initialProjectId: presetProjectId) { created in
                    navigationPath.append(created)
                }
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
                    await consumeDeepLinkIfNeeded()
                }
                while !Task.isCancelled {
                    let hasRunning = api.conversations.contains(where: { $0.runStateEnum == .running })
                    try? await Task.sleep(for: .seconds(hasRunning ? 2.5 : max(6.0, api.autoRefreshSeconds)))
                    if api.isConfigured && hasRunning {
                        await api.fetchConversations(includeArchived: includeArchived)
                    }
                }
            }
            .onChange(of: api.pendingDeepLinkConversationId) {
                Task { await consumeDeepLinkIfNeeded() }
            }
        }
    }

    private func consumeDeepLinkIfNeeded() async {
        guard let targetId = api.pendingDeepLinkConversationId, !targetId.isEmpty else { return }
        api.pendingDeepLinkConversationId = nil

        if let existing = api.conversations.first(where: { $0.id == targetId }) {
            navigationPath = NavigationPath([existing])
            return
        }
        if let fetched = try? await api.getConversation(id: targetId) {
            navigationPath = NavigationPath([fetched])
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
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                Spacer()
                RunStateBadge(state: conversation.runStateEnum)
            }

            if conversation.hasPendingApproval == true {
                HStack(spacing: 4) {
                    Image(systemName: "exclamationmark.shield.fill")
                    Text("等待电脑端授权: \(conversation.pendingApprovalSummary ?? "执行命令")")
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(.orange)
                .lineLimit(1)
            } else if conversation.runStateEnum == .running,
                      let focus = conversation.activeFocus,
                      !focus.isEmpty {
                HStack(spacing: 5) {
                    ProgressView()
                        .scaleEffect(0.65)
                    Text(focus)
                        .font(.caption)
                        .foregroundStyle(Color.accentColor)
                        .lineLimit(1)
                }
            } else if let summary = conversation.state?.summary,
                      !summary.isEmpty,
                      summary != conversation.displayTitle,
                      !summary.hasPrefix("[Context Chain]") {
                Text(summary)
                    .font(.caption)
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
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 3)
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
