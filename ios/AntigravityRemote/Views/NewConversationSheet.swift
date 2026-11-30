import SwiftUI

struct NewConversationSheet: View {
    @Environment(AntigravityAPIClient.self) private var api
    @Environment(\.dismiss) private var dismiss

    @State private var title = ""
    @State private var model: ModelTier = .flash
    @State private var tagsText = "ios-remote"
    @State private var prompt = ""
    @State private var isSubmitting = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("任务信息") {
                    TextField("标题（可选，留空将自动生成）", text: $title)
                    Picker("模型", selection: $model) {
                        ForEach(ModelTier.allCases) { tier in
                            Text(tier.displayName).tag(tier)
                        }
                    }
                    TextField("标签（逗号分隔，例如 mobile,urgent）", text: $tagsText)
                        .textInputAutocapitalization(.never)
                }

                Section("发送给 Antigravity 的指令 (Prompt)") {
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
            .navigationTitle("新建远程任务")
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
                            Text("发送")
                                .fontWeight(.semibold)
                        }
                    }
                    .disabled(isSubmitting || prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func submit() async {
        isSubmitting = true
        errorMessage = nil
        defer { isSubmitting = false }

        let tags = tagsText
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        do {
            _ = try await api.createConversation(
                title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                model: model,
                tags: tags,
                prompt: prompt.trimmingCharacters(in: .whitespacesAndNewlines)
            )
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
