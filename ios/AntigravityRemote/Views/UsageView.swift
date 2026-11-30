import SwiftUI

struct UsageView: View {
    @Environment(AntigravityAPIClient.self) private var api

    private enum Period: String, CaseIterable, Identifiable {
        case today = "今日"
        case sevenDays = "近 7 天"
        case allTime = "累计全部"
        var id: String { rawValue }
    }

    @State private var selectedPeriod: Period = .sevenDays
    @State private var isLoading = false
    @State private var errorMessage: String?

    private var activeBucket: UsageBucket? {
        guard let u = api.usage else { return nil }
        switch selectedPeriod {
        case .today: return u.today
        case .sevenDays: return u.sevenDays
        case .allTime: return u.allTime
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if !api.isConfigured {
                    ContentUnavailableView(
                        "尚未连接电脑",
                        systemImage: "chart.bar.xaxis",
                        description: Text("请先在「设置」中配置电脑端服务器地址和 Token。")
                    )
                } else if isLoading && api.usage == nil {
                    ProgressView("正在统计本地 Token 用量...")
                } else if let usage = api.usage, let bucket = activeBucket {
                    List {
                        Section {
                            Picker("统计周期", selection: $selectedPeriod) {
                                ForEach(Period.allCases) { p in
                                    Text(p.rawValue).tag(p)
                                }
                            }
                            .pickerStyle(.segmented)
                            .listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets())
                        }

                        Section("\(selectedPeriod.rawValue)总览") {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("总消耗 Token (含缓存命中)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Text(formatNumber(bucket.totalTokens))
                                    .font(.system(size: 30, weight: .bold, design: .rounded))
                                    .foregroundStyle(.primary)
                                Text("共执行 \(bucket.turns) 个模型推理轮次 (Turns)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 4)

                            UsageMetricRow(label: "新增输入 (Input Tokens)", value: formatNumber(bucket.inputTokens), color: .blue)
                            UsageMetricRow(
                                label: "缓存读取 (Cache Read · \(Int(bucket.cacheHitRatio * 100))% 命中)",
                                value: formatNumber(bucket.cacheReadTokens),
                                color: .green
                            )
                            UsageMetricRow(label: "模型输出 (Output Tokens)", value: formatNumber(bucket.outputTokens), color: .purple)
                        }

                        Section("按模型与推理级别明细 (累计)") {
                            let maxTokens = max(1, usage.byModel.first?.totalTokens ?? 1)
                            ForEach(usage.byModel) { item in
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack {
                                        Text(item.displayName)
                                            .font(.subheadline.weight(.medium))
                                        Spacer()
                                        Text("\(formatCompact(item.totalTokens)) tokens")
                                            .font(.caption.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                    ProgressView(value: Double(item.totalTokens), total: Double(maxTokens))
                                        .tint(.accentColor)
                                    HStack {
                                        Text("\(item.turns) 轮")
                                        Spacer()
                                        Text("入 \(formatCompact(item.inputTokens)) · 缓 \(formatCompact(item.cacheReadTokens)) · 出 \(formatCompact(item.outputTokens))")
                                    }
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                                }
                                .padding(.vertical, 3)
                            }
                        }

                        Section("按项目统计 (累计)") {
                            ForEach(usage.byProject) { proj in
                                HStack {
                                    Label(proj.projectName, systemImage: "folder.fill")
                                        .font(.subheadline)
                                    Spacer()
                                    VStack(alignment: .trailing, spacing: 2) {
                                        Text("\(formatCompact(proj.totalTokens)) tokens")
                                            .font(.subheadline.monospacedDigit().weight(.medium))
                                        Text("\(proj.turns) 轮推理")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                    .refreshable {
                        await reload()
                    }
                } else {
                    ContentUnavailableView(
                        "暂无用量数据",
                        systemImage: "chart.bar",
                        description: Text(errorMessage ?? "下拉刷新以加载 Antigravity 用量统计。")
                    )
                }
            }
            .navigationTitle("View Usage")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await reload() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(isLoading || !api.isConfigured)
                }
            }
            .task {
                if api.isConfigured {
                    await reload()
                }
            }
        }
    }

    private func reload() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            _ = try await api.fetchUsage()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func formatNumber(_ n: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        return formatter.string(from: NSNumber(value: n)) ?? "\(n)"
    }

    private func formatCompact(_ n: Int) -> String {
        if n >= 1_000_000 {
            return String(format: "%.2fM", Double(n) / 1_000_000.0)
        } else if n >= 1_000 {
            return String(format: "%.1fk", Double(n) / 1_000.0)
        }
        return "\(n)"
    }
}

private struct UsageMetricRow: View {
    let label: String
    let value: String
    let color: Color

    var body: some View {
        HStack {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
            Text(label)
                .font(.subheadline)
            Spacer()
            Text(value)
                .font(.subheadline.monospacedDigit().weight(.semibold))
        }
    }
}
