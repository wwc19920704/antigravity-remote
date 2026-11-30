import SwiftUI
import UIKit

// MARK: - 1. Expandable Activity Group ("Explored file, edited file >", "Ran push changes to GitHub >")

struct ActivityGroupRowView: View {
    let message: TranscriptMessage
    @State private var isExpanded = false
    @State private var showThinking = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Text(message.text)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.secondary)
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.tertiary)
                    Spacer()
                }
                .padding(.vertical, 3)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                VStack(alignment: .leading, spacing: 8) {
                    if let thoughts = message.thinkingSnippets, !thoughts.isEmpty {
                        DisclosureGroup("💭 Thinking (\(thoughts.count))", isExpanded: $showThinking) {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(Array(thoughts.enumerated()), id: \.offset) { _, t in
                                    Text(t)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .textSelection(.enabled)
                                }
                            }
                            .padding(.top, 4)
                        }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    }

                    if let items = message.activityItems {
                        ForEach(items) { item in
                            ActivitySingleStepRow(item: item)
                        }
                    }
                }
                .padding(10)
                .background(Color(.secondarySystemBackground).opacity(0.75), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
        .padding(.vertical, 1)
    }
}

private struct ActivitySingleStepRow: View {
    let item: ActivityDetailItem
    @State private var showOutput = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: item.icon ?? "gearshape")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(width: 16)

                Text(item.title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                if let add = item.additions, let del = item.deletions, (add > 0 || del > 0) {
                    HStack(spacing: 3) {
                        Text("+\(add)")
                            .foregroundStyle(.green)
                        Text("-\(del)")
                            .foregroundStyle(.red)
                    }
                    .font(.caption2.monospacedDigit().weight(.semibold))
                }

                Spacer()

                if item.status == "WAITING_APPROVAL" {
                    Text("待授权")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(.orange.opacity(0.15), in: Capsule())
                } else if item.status == "RUNNING" {
                    ProgressView()
                        .scaleEffect(0.65)
                }
            }

            if let cmd = item.command, !cmd.isEmpty {
                Text("$ \(cmd)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(.tertiarySystemBackground), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }

            if let out = item.output, !out.isEmpty {
                Button {
                    withAnimation { showOutput.toggle() }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: showOutput ? "chevron.down" : "chevron.right")
                            .font(.system(size: 9))
                        Text(showOutput ? "收起终端输出" : "查看终端输出")
                            .font(.caption2)
                    }
                    .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.plain)

                if showOutput {
                    ScrollView(.horizontal, showsIndicators: true) {
                        Text(out)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .padding(6)
                    }
                    .frame(maxHeight: 160)
                    .background(Color(.tertiarySystemBackground), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
            }
        }
    }
}

// MARK: - 2. Files Changed Bar ("1 file changed +19 -11 >  [Review]") & Code Diff Sheet

struct FilesChangedBarView: View {
    let message: TranscriptMessage
    @State private var showingReviewSheet = false

    var body: some View {
        Button {
            showingReviewSheet = true
        } label: {
            HStack(spacing: 8) {
                Text(message.text)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.primary)

                HStack(spacing: 4) {
                    Text("+\(message.totalAdditions ?? 0)")
                        .foregroundStyle(.green)
                    Text("-\(message.totalDeletions ?? 0)")
                        .foregroundStyle(.red)
                }
                .font(.footnote.monospacedDigit().weight(.semibold))

                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)

                Spacer()

                HStack(spacing: 4) {
                    Image(systemName: "doc.text")
                        .font(.caption2)
                    Text("Review")
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.primary.opacity(0.08), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $showingReviewSheet) {
            FilesChangedReviewSheet(
                files: message.changedFiles ?? [],
                totalAdditions: message.totalAdditions ?? 0,
                totalDeletions: message.totalDeletions ?? 0
            )
        }
    }
}

private struct FilesChangedReviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    let files: [ChangedFileItem]
    let totalAdditions: Int
    let totalDeletions: Int

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        Text("共修改 \(files.count) 个文件")
                            .font(.subheadline.weight(.medium))
                        Spacer()
                        Text("+\(totalAdditions)")
                            .foregroundStyle(.green)
                            .font(.subheadline.monospacedDigit().weight(.semibold))
                        Text("-\(totalDeletions)")
                            .foregroundStyle(.red)
                            .font(.subheadline.monospacedDigit().weight(.semibold))
                    }
                }

                ForEach(files) { file in
                    Section {
                        Text(file.path)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)

                        if let hunks = file.hunks, !hunks.isEmpty {
                            ForEach(Array(hunks.enumerated()), id: \.offset) { idx, hunk in
                                VStack(alignment: .leading, spacing: 6) {
                                    if hunks.count > 1 {
                                        Text("变更片段 #\(idx + 1)")
                                            .font(.caption2.bold())
                                            .foregroundStyle(.secondary)
                                    }
                                    if !hunk.removed.isEmpty {
                                        ScrollView(.horizontal, showsIndicators: true) {
                                            Text(prefixLines(hunk.removed, prefix: "- "))
                                                .font(.system(size: 11, design: .monospaced))
                                                .foregroundStyle(.red)
                                                .textSelection(.enabled)
                                                .padding(8)
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    }
                                    if !hunk.added.isEmpty {
                                        ScrollView(.horizontal, showsIndicators: true) {
                                            Text(prefixLines(hunk.added, prefix: "+ "))
                                                .font(.system(size: 11, design: .monospaced))
                                                .foregroundStyle(.green)
                                                .textSelection(.enabled)
                                                .padding(8)
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .background(Color.green.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    }
                                }
                                .padding(.vertical, 2)
                            }
                        }
                    } header: {
                        HStack {
                            Image(systemName: "doc.badge.gearshape")
                            Text(file.fileName)
                                .font(.subheadline.weight(.semibold))
                                .textCase(nil)
                            Spacer()
                            Text("+\(file.additions) -\(file.deletions)")
                                .font(.caption.monospacedDigit())
                        }
                    }
                }
            }
            .navigationTitle("Files Changed")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    private func prefixLines(_ raw: String, prefix: String) -> String {
        raw.split(separator: "\n", omittingEmptySubsequences: false)
            .map { prefix + String($0) }
            .joined(separator: "\n")
    }
}

// MARK: - 3. Turn Footer Action Bar ("[Copy]  👍  👎  4m ago  ·  Worked for Xs")

struct TurnFooterBarView: View {
    let message: TranscriptMessage
    @State private var copied = false
    @State private var feedback: Int = 0 // 0: none, 1: up, -1: down

    var body: some View {
        HStack(spacing: 14) {
            Button {
                UIPasteboard.general.string = message.text
                copied = true
                Task {
                    try? await Task.sleep(for: .seconds(1.6))
                    copied = false
                }
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 13))
                    .foregroundStyle(copied ? .green : .secondary)
            }
            .buttonStyle(.plain)

            Button {
                feedback = (feedback == 1) ? 0 : 1
            } label: {
                Image(systemName: feedback == 1 ? "hand.thumbsup.fill" : "hand.thumbsup")
                    .font(.system(size: 13))
                    .foregroundStyle(feedback == 1 ? Color.accentColor : .secondary)
            }
            .buttonStyle(.plain)

            Button {
                feedback = (feedback == -1) ? 0 : -1
            } label: {
                Image(systemName: feedback == -1 ? "hand.thumbsdown.fill" : "hand.thumbsdown")
                    .font(.system(size: 13))
                    .foregroundStyle(feedback == -1 ? .orange : .secondary)
            }
            .buttonStyle(.plain)

            let ago = RelativeTimeHelper.shortAgo(from: message.timestamp)
            if !ago.isEmpty {
                Text(ago)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }

            if let worked = RelativeTimeHelper.formatWorkedDuration(message.workedSeconds) {
                Text("· \(worked)")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }

            Spacer()
        }
        .padding(.top, 2)
        .padding(.bottom, 6)
    }
}

// MARK: - 4. Live Agent Working Status & Pending Command Approval Banner

struct LiveAgentWorkingCardView: View {
    let liveStatus: LiveAgentStatus?
    @State private var showThinking = false
    @State private var copiedCmd = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // A. Pending Command Approval Alert Card (when waiting on PC authorization!)
            if let approval = liveStatus?.pendingApproval {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.shield.fill")
                            .foregroundStyle(.orange)
                        Text(approval.bypassSandbox == true ? "等待电脑端授权执行命令" : "正在执行 / 等待确认命令")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.orange)
                        Spacer()
                        Button {
                            UIPasteboard.general.string = approval.commandLine
                            copiedCmd = true
                            Task {
                                try? await Task.sleep(for: .seconds(1.5))
                                copiedCmd = false
                            }
                        } label: {
                            Label(copiedCmd ? "已复制" : "复制", systemImage: copiedCmd ? "checkmark" : "doc.on.doc")
                                .font(.caption2)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                    }

                    Text(approval.summary)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)

                    Text("$ \(approval.commandLine)")
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(.tertiarySystemBackground), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                    if approval.bypassSandbox == true {
                        Text("提示：Antigravity 官方出于安全限制暂未开放外部远程点击 Allow 弹窗的接口。请在电脑上点一次 Allow（或勾选 Always allow）；若希望出门在外全程免点授权，可在电脑端 Antigravity 左下角 Settings -> Tool Execution Policy 设为 always-proceed。")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(12)
                .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.orange.opacity(0.35), lineWidth: 1)
                )
            }

            // B. Live Agent Focus + Step Checklist + Thinking
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text(liveStatus?.focus ?? "Antigravity 正在思考与执行任务...")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Spacer()
                    if let started = RelativeTimeHelper.parseISO(liveStatus?.startedAt) {
                        TimelineView(.periodic(from: .now, by: 1.0)) { context in
                            let elapsed = max(0, Int(context.date.timeIntervalSince(started)))
                            Text("\(elapsed)s")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                if let tool = liveStatus?.activeToolSummary,
                   tool != liveStatus?.focus {
                    Label(tool, systemImage: "hammer.fill")
                        .font(.caption)
                        .foregroundStyle(Color.accentColor)
                }

                if let steps = liveStatus?.steps, !steps.isEmpty {
                    Divider()
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(steps) { step in
                            HStack(spacing: 6) {
                                stepIcon(for: step.status)
                                Text(step.title)
                                    .font(.caption)
                                    .foregroundStyle(step.status == "done" ? .secondary : .primary)
                                    .fontWeight(step.status == "in_progress" ? .semibold : .regular)
                            }
                        }
                    }
                }

                if let thinking = liveStatus?.latestThinking, !thinking.isEmpty {
                    DisclosureGroup("💭 实时思考过程 (Thinking)", isExpanded: $showThinking) {
                        Text(thinking)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .padding(.top, 4)
                    }
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                }
            }
            .padding(12)
            .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.accentColor.opacity(0.22), lineWidth: 1)
            )
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func stepIcon(for status: String) -> some View {
        switch status {
        case "done":
            Image(systemName: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(.green)
        case "in_progress":
            Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                .font(.caption)
                .foregroundStyle(.blue)
        case "failed":
            Image(systemName: "xmark.circle.fill")
                .font(.caption)
                .foregroundStyle(.red)
        default:
            Image(systemName: "circle")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
    }
}
