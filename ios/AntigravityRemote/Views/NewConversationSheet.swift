import SwiftUI

struct NewConversationSheet: View {
    @Environment(AntigravityAPIClient.self) private var api
    @Environment(\.dismiss) private var dismiss

    let initialProjectId: String?
    let onCreated: ((Conversation) -> Void)?

    @State private var title = ""
    @State private var selectedProjectId: String = ""
    @State private var selectedModelId: String = "gemini-4-carbon"
    @State private var selectedEffort: ReasoningEffort = .low
    @State private var prompt = ""
    @State private var isSubmitting = false
    @State private var errorMessage: String?

    init(initialProjectId: String? = nil, onCreated: ((Conversation) -> Void)? = nil) {
        self.initialProjectId = initialProjectId
        self.onCreated = onCreated
    }

    private var currentModelOption: ModelOption {
        api.models.first(where: { $0.id == selectedModelId }) ?? ModelOption.fallbackModels[0]
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("项目与模型配置") {
                    if !api.projects.isEmpty {
                        Picker("所属项目 (Project)", selection: $selectedProjectId) {
                            ForEach(api.projects) { proj in
                                Text("📁 \(proj.name)").tag(proj.id)
                            }
                        }
                    }

                    Picker("模型 (Model)", selection: $selectedModelId) {
                        ForEach(api.models) { model in
                            Text(model.name).tag(model.id)
                        }
                    }

                    if currentModelOption.supportsEffort {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("推理级别 (Reasoning Effort)")
                                .font(.subheadline)
                            Picker("推理级别", selection: $selectedEffort) {
                                ForEach(ReasoningEffort.allCases) { effort in
                                    Text(effort.label).tag(effort)
                                }
                            }
                            .pickerStyle(.segmented)
                        }
                        .padding(.vertical, 4)
                    }

                    TextField("对话标题（可选，留空自动生成）", text: $title)
                }

                Section("发送给 Antigravity 的首条指令") {
                    TextEditor(text: $prompt)
                        .frame(minHeight: 140)
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .foregroundStyle(.red)
                            .font(.footnote)
                    }
                }
            }
            .navigationTitle("新建对话")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        Task { await submit() }
                    } label: {
                        if isSubmitting {
                            ProgressView()
                        } else {
                            Text("创建并发送")
                                .fontWeight(.semibold)
                        }
                    }
                    .disabled(isSubmitting || prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear {
                if let initialProjectId, !initialProjectId.isEmpty {
                    selectedProjectId = initialProjectId
                } else if let first = api.projects.first {
                    selectedProjectId = first.id
                }
                if let firstModel = api.models.first {
                    selectedModelId = firstModel.id
                }
            }
        }
    }

    private func submit() async {
        isSubmitting = true
        errorMessage = nil
        defer { isSubmitting = false }

        do {
            let created = try await api.createConversation(
                title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                modelId: selectedModelId,
                effort: currentModelOption.supportsEffort ? selectedEffort : nil,
                projectId: selectedProjectId,
                tags: ["ios-remote"],
                prompt: prompt.trimmingCharacters(in: .whitespacesAndNewlines)
            )
            dismiss()
            onCreated?(created)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
