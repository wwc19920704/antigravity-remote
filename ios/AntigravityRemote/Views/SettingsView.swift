import SwiftUI

struct SettingsView: View {
    @Environment(AntigravityAPIClient.self) private var api

    @State private var isTesting = false
    @State private var testResult: String?
    @State private var testSucceeded = false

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

                Section("刷新频率") {
                    VStack(alignment: .leading) {
                        Text("运行中任务自动轮询间隔：\(Int(api.autoRefreshSeconds)) 秒")
                            .font(.subheadline)
                        Slider(value: $bindableAPI.autoRefreshSeconds, in: 2...30, step: 1)
                    }
                }

                Section("使用说明") {
                    Text("1. 在电脑的 Antigravity 终端中运行 bridge/start.ps1（或 node server.js）。")
                    Text("2. 将终端输出的 LAN URL（如 http://192.168.x.x:8787）和 Auth Token 填入上方。")
                    Text("3. 确保手机与电脑处于同一 Wi-Fi，或通过 Tailscale 组网即可远程控制。")
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
            .navigationTitle("连接设置")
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
                await api.fetchConversations()
            }
        } catch {
            testSucceeded = false
            testResult = "连接失败：\(error.localizedDescription)"
        }
    }
}
