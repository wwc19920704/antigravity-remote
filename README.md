# Antigravity Remote (iOS 17+ 远程控制端)

一套完整的 **iPhone (iOS 17+) 远程控制电脑端 Antigravity** 方案，包含两部分：

1. **`bridge/`（电脑端桥接服务）**：零依赖 Node.js 服务，将本地 Antigravity Language Server (`ConversationService`) 与本地对话记录 (`transcript.jsonl`) 安全暴露给局域网/Tailscale。
2. **`ios/`（iOS 17+ 原生 SwiftUI App）**：支持查看所有对话、实时监控运行状态、新建远程任务（选模型/发指令）、置顶/星标/归档/删除、重命名以及实时查看对话执行记录。

---

## 一、电脑端启动 Bridge 服务

1. 在 **Antigravity 内置终端** 中运行（这样会自动继承 `ANTIGRAVITY_LS_ADDRESS` 和 `ANTIGRAVITY_CSRF_TOKEN`）：

   ```powershell
   cd d:\work\antigravity\chat\antigravity-remote\bridge
   .\start.ps1
   ```

2. 启动后终端会打印：
   - **LS Connected**: `YES`
   - **Auth Token**: 一串随机生成的访问令牌（已持久化保存在 `bridge/.bridge-token`）
   - **LAN URLs**: 例如 `http://192.168.2.24:8787`

3. 如果 Windows 防火墙弹窗询问是否允许 Node.js 访问专用网络，点击 **允许**（或在防火墙中放行 TCP `8787` 端口）。

---

## 二、在 iPhone (iOS 17+) 上安装 App

### 方式 A：使用 Mac + Xcode 直接安装（最推荐，免费 Apple ID 即可）

1. 将整个 `antigravity-remote/ios` 文件夹复制到 Mac 上。
2. 用 **Xcode 15 或更高版本** 打开 `ios/AntigravityRemote.xcodeproj`。
3. 选中左侧项目根节点 `AntigravityRemote` -> `Signing & Capabilities`：
   - 勾选 **Automatically manage signing**
   - 在 **Team** 中选择你的 Apple ID（免费账号即可）
   - 将 **Bundle Identifier** 改为唯一标识（例如 `com.yourname.antigravity.remote`）
4. 用数据线连接 iPhone（iOS 17+），在 iPhone 上开启「设置 -> 隐私与安全性 -> 开发者模式」。
5. 在 Xcode 顶部设备栏选择你的 iPhone，点击 **▶ Run** 编译安装。
6. 首次打开若提示「未受信任的开发者」，前往 iPhone「设置 -> 通用 -> VPN与设备管理」信任你的 Apple ID 即可。

### 方式 B：没有 Mac 时（GitHub Actions 云端编译 + AltStore / SideStore 侧载）

如果你只有 Windows 电脑：
1. 将 `ios/` 目录推送到 GitHub 私有仓库。
2. 使用 GitHub Actions 的 `macos-14` runner 运行 `xcodebuild` 打包出未签名的 `.ipa`。
3. 在 Windows 上通过 **AltStore** 或 **Sideloadly** 将 `.ipa` 签名并安装到 iPhone。

---

## 三、配对与使用

1. 打开 iPhone 上的 **Antigravity Remote**，进入 **「设置」** 标签页。
2. 填入电脑终端输出的：
   - **服务器地址**：例如 `http://192.168.2.24:8787`
   - **访问令牌 (Auth Token)**：终端打印的 Token
3. 点击 **「测试连接」**，看到绿色「连接成功（已连接 Antigravity）」即可切换到 **「对话」** 标签页使用。

### 外网远程控制（不在同一 Wi-Fi 时）

在电脑和 iPhone 上同时安装免费的 **Tailscale** 并登录同一账号，把服务器地址换成电脑的 Tailscale IP（如 `http://100.x.x.x:8787`），即可在 4G/5G 网络下随时随地远程控制电脑上的 Antigravity！
