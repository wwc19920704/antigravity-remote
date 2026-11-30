import SwiftUI
import UserNotifications

struct SettingsView: View {
    @Environment(AntigravityAPIClient.self) private var api

    @State private var isTesting = false
    @State private var testResult: String?
    @State private var testSucceeded = false

    @State private var permissionStatusText = "检查中..."
    @State private var externalPushEnabled = true
    @State private var webhookUrl = ""
    @State private var notifyOnMessage = true
    @State private var notifyOnComplete = true
    @State private var notifyOnApproval = true
    @State private var isTestingPush = false
    @State private var pushStatusMessage: String?
    @State private var pushStatusOK = false

    var body: some View {
        @Bindable var bindableAPI = api

        NavigationStack {
            Form {
                Section("电脑端 Bridge 服务器配置") {
                    TextField("服务器地址 (例如 http://192.168.2.24:8787)", text: $bindableAPI.serverURL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    SecureField("访问令牌 (Auth Token)", text: $bindableAPI.authToken)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    Button {
                        Task { await testConnection() }
                    } label: {
                        HStack {
                            if isTesting {
                                ProgressView()
                                    .padding(.trailing, 4)
                            } else {
                                Image(systemName: "network")
                            }
                            Text("测试连接")
                        }
                    }
                    .disabled(isTesting || api.serverURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    if let testResult {
                        Label(
                            testResult,
                            systemImage: testSucceeded ? "checkmark.circle.fill" : "xmark.octagon.fill"
                        )
                        .font(.footnote)
                        .foregroundStyle(testSucceeded ? .green : .red)
                    }
                }

                Section {
                    Toggle("App 实时系统通知 (SSE 通道)", isOn: $bindableAPI.localNotificationsEnabled)
                        .onChange(of: api.localNotificationsEnabled) {
                            if api.localNotificationsEnabled {
                                Task {
                                    _ = await NotificationManager.shared.requestPermissionIfNeeded()
                                    await updateNotificationPermissionLabel()
                                }
                            }
                        }

                    HStack {
                        Text("iOS 通知权限")
                        Spacer()
                        Text(permissionStatusText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    HStack {
                        Text("实时事件流状态")
                        Spacer()
                        Label(
                            api.isSSEConnected ? "已实时连接" : (api.isConfigured ? "等待重连" : "未配置"),
                            systemImage: api.isSSEConnected ? "bolt.horizontal.circle.fill" : "clock"
                        )
                        .font(.caption)
                        .foregroundStyle(api.isSSEConnected ? .green : .orange)
                    }

                    Divider()

                    Toggle("启用锁屏后台强推送 (Bark / ntfy / Webhook)", isOn: $externalPushEnabled)

                    TextField("可选：https://api.day.app/你的BarkKey 或 https://ntfy.sh/主题", text: $webhookUrl)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.subheadline)

                    Toggle("AI 发送新消息时推送", isOn: $notifyOnMessage)
                    Toggle("命令等待电脑授权时推送提醒", isOn: $notifyOnApproval)
                    Toggle("任务运行完成时推送", isOn: $notifyOnComplete)

                    Button {
                        Task { await saveAndTestPush() }
                    } label: {
                        HStack {
                            if isTestingPush {
                                ProgressView()
                                    .padding(.trailing, 4)
                            } else {
                                Image(systemName: "bell.badge.fill")
                            }
                            Text("保存推送配置并发送测试通知")
                        }
                    }
                    .disabled(isTestingPush || !api.isConfigured)

                    if let pushStatusMessage {
                        Label(
                            pushStatusMessage,
                            systemImage: pushStatusOK ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
                        )
                        .font(.footnote)
                        .foregroundStyle(pushStatusOK ? .green : .orange)
                    }
                } header: {
                    Text("消息推送通知")
                } footer: {
                    Text("内置 SSE 实时通道无需第三方软件即可在 App 打开或刚切到后台时弹出系统横幅（点击通知可直接跳转到对应对话）。若需锁屏/划掉后台后依然 24 小时秒收苹果 APNs 唤醒通知，可在 App Store 免费下载 Bark 并将推送链接填入上方。")
                }

                Section("刷新频率") {
                    VStack(alignment: .leading) {
                        Text("运行中任务自动轮询间隔：\(Int(api.autoRefreshSeconds)) 秒")
                            .font(.subheadline)
                        Slider(value: $bindableAPI.autoRefreshSeconds, in: 2...30, step: 1)
                    }
                }

                Section("使用说明") {
                    Text("1. 在电脑的 Antigravity 终端中运行 bridge/start.ps1（或 ./start.sh）。")
                    Text("2. 将终端输出的 LAN URL（如 http://192.168.x.x:8787）和 Auth Token 填入上方。")
                    Text("3. 确保手机与电脑处于同一 Wi-Fi，或通过 Tailscale 组网即可远程控制。")
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
            .navigationTitle("连接与推送设置")
            .task {
                await updateNotificationPermissionLabel()
                await loadRemotePushConfig()
            }
        }
    }

    private func updateNotificationPermissionLabel() async {
        let status = await NotificationManager.shared.refreshPermissionStatus()
        switch status {
        case .authorized, .provisional, .ephemeral:
            permissionStatusText = "已允许 ✅"
        case .denied:
            permissionStatusText = "未开启（请在系统设置中开启通知）"
        case .notDetermined:
            permissionStatusText = "首次开启时将弹窗授权"
        @unknown default:
            permissionStatusText = "未知"
        }
    }

    private func loadRemotePushConfig() async {
        guard api.isConfigured else { return }
        if let cfg = try? await api.fetchPushConfig() {
            externalPushEnabled = cfg.enabled
            webhookUrl = cfg.webhookUrl
            notifyOnMessage = cfg.notifyOnAssistantMessage
            notifyOnComplete = cfg.notifyOnTaskComplete
            notifyOnApproval = cfg.notifyOnApprovalNeeded ?? true
        }
    }

    private func saveAndTestPush() async {
        isTestingPush = true
        pushStatusMessage = nil
        defer { isTestingPush = false }

        if api.localNotificationsEnabled {
            _ = await NotificationManager.shared.requestPermissionIfNeeded()
            await updateNotificationPermissionLabel()
        }

        let cfg = PushConfigPayload(
            enabled: externalPushEnabled,
            webhookUrl: webhookUrl.trimmingCharacters(in: .whitespacesAndNewlines),
            notifyOnAssistantMessage: notifyOnMessage,
            notifyOnTaskComplete: notifyOnComplete,
            notifyOnApprovalNeeded: notifyOnApproval
        )

        do {
            _ = try await api.savePushConfig(cfg)
            let res = try await api.sendTestPush(cfg)
            if res.externalConfigured == true {
                if res.externalDelivered == true {
                    pushStatusOK = true
                    pushStatusMessage = "配置已保存！App 实时通知与锁屏推送 (\(res.externalProvider ?? "Webhook")) 均已成功送达。"
                } else {
                    pushStatusOK = false
                    pushStatusMessage = "App 实时通知已发送，但外部 Webhook 推送失败：\(res.externalError ?? "请检查 URL")"
                }
            } else {
                pushStatusOK = true
                pushStatusMessage = "配置已保存！已发送 App 实时测试通知横幅。"
            }
        } catch {
            pushStatusOK = false
            pushStatusMessage = "保存失败：\(error.localizedDescription)"
        }
    }

    private func testConnection() async {
        isTesting = true
        testResult = nil
        defer { isTesting = false }

        do {
            let health = try await api.checkHealth()
            let host = health.hostname ?? "PC"
            let lsState = (health.lsConfigured ?? false) ? "已连接 Antigravity" : "未检测到 Antigravity LS"
            testSucceeded = true
            testResult = "连接成功：\(host)（\(lsState)）"
            if api.isConfigured {
                api.restartEventStream()
                await api.fetchConversations()
                await loadRemotePushConfig()
            }
        } catch {
            testSucceeded = false
            testResult = "连接失败：\(error.localizedDescription)"
        }
    }
}
