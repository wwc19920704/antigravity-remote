# Antigravity Remote for iOS

<p align="center">
  <strong>Control Google Antigravity on your PC/Mac right from your iPhone (iOS 17+)</strong><br/>
  <strong>在 iPhone (iOS 17+) 上随时随地远程控制电脑端的 Google Antigravity</strong>
</p>

<p align="center">
  <a href="#-简体中文说明">🇨🇳 简体中文</a> ·
  <a href="#-english-documentation">🇺🇸 English</a> ·
  <a href=".github/workflows/build-ios.yml">GitHub Actions IPA Builder</a>
</p>

---

## 🇨🇳 简体中文说明

**Antigravity Remote** 是一套轻量、开源的 **iPhone (iOS 17+) 远程控制桌面端 Google Antigravity** 解决方案。无需购买苹果开发者账号，**即使只有 Windows 电脑（没有 Mac）也能通过内置的 GitHub Actions 免费云端编译 `.ipa` 并安装到手机**。

### ✨ 核心功能

- **📁 按项目分组管理对话**：与桌面端左侧栏一致，自动识别并按项目目录（Projects）分组展示所有对话，支持折叠/展开与搜索。
- **🚀 新建与无缝续写对话**：支持在指定项目下新建对话，或在已有对话内直接继续发送指令（自动拼接多轮上下文并归档旧快照，避免侧边栏产生重复同名对话）。
- **🧠 自由切换模型与推理级别**：在对话内或新建对话时，支持自由选择模型（如 `Gemini 4 Carbon`、`Gemini 4 Neon`、`Claude Opus 5.5`、`Gemini Flash`、`Gemini Pro` 等）及推理强度（`Low` / `Medium` / `High`）。
- **📊 View Usage 用量统计面板**：本地零成本统计 **今日 / 近 7 天 / 累计全部** 的输入 Token、缓存读取与命中率、输出 Token，并提供按模型和按项目的消耗排行。
- **⚡️ 实时状态与操作**：支持运行中对话自动轮询刷新，左滑/右滑快捷 **置顶、星标、归档、重命名、删除**。
- **🔒 零依赖安全桥接**：电脑端 `bridge/` 仅使用 Node.js 原生标准库（零 `npm install` 依赖），采用恒定时间比对的 `Bearer Token` 鉴权。

### 🏗 架构原理

```mermaid
flowchart LR
    iOS["📱 iPhone App<br/>(SwiftUI · iOS 17+)"] -- "HTTP + Bearer Token<br/>(Wi-Fi LAN / Tailscale)" --> Bridge["🖥 Bridge Server<br/>(Node.js · Port 8787)"]
    Bridge -- "Connect RPC + CSRF" --> LS["⚡ Antigravity Language Server<br/>(ConversationService)"]
    Bridge -- "Read-only JSONL" --> Logs["📂 Local Brain Transcripts<br/>(Messages & Token Usage)"]
```

---

### 一、电脑端启动 Bridge 服务（Windows / macOS / Linux）

> **前置要求**：电脑已安装 [Node.js 18+](https://nodejs.org/) 且正在运行 Google Antigravity 桌面端。

为了让 Bridge 自动继承 `ANTIGRAVITY_LS_ADDRESS` 和 `ANTIGRAVITY_CSRF_TOKEN` 环境变量，请在 **Antigravity 内置终端**（或者让 Antigravity Agent 直接后台运行）执行：

**Windows (PowerShell)：**
```powershell
cd bridge
.\start.ps1
```

**macOS / Linux：**
```bash
cd bridge
chmod +x start.sh
./start.sh
```

启动成功后终端会输出：
- `LS Connected: YES`
- `Auth Token: <自动生成的随机令牌>`（持久化保存在 `bridge/.bridge-token`，重启不变）
- `LAN URLs: http://192.168.x.x:8787`（首次启动若弹出系统防火墙提示，请点击 **允许**）

---

### 二、在 iPhone (iOS 17+) 上安装 App

#### 方式 A：没有 Mac（纯 Windows / Linux 用户，免费）

本项目已内置 [.github/workflows/build-ios.yml](.github/workflows/build-ios.yml) 云端自动打包脚本：

1. **Fork 本仓库**（或推送到你自己的 GitHub 仓库）。
2. 打开你仓库顶部的 **Actions** 标签页，运行 `Build iOS IPA (Unsigned)` 工作流，等待约 1~2 分钟变绿。
3. 点进构建详情页，在底部 **Artifacts** 下载 `AntigravityRemote-iOS17-IPA` 并解压得到 `AntigravityRemote.ipa`。
4. 在电脑上安装苹果驱动（Windows 请安装官网版 **iTunes**）以及免费签名工具 **[Sideloadly](https://sideloadly.io/)**（或 AltStore）。
5. 用数据线将 iPhone 连接到电脑，在手机上点击「信任此电脑」。
6. 打开 **Sideloadly**：
   - 将 `AntigravityRemote.ipa` 拖入左侧 IPA 框；
   - 输入你的 **Apple ID**（普通免费账号或备用小号均可）；
   - 点击 **Start** 完成签名安装。
7. 在 iPhone 上完成首次信任：
   - **设置 -> 通用 -> VPN与设备管理** -> 点击你的 Apple ID -> 点击 **信任**。
   - **设置 -> 隐私与安全性 -> 开发者模式**（滑到最底部开启，并按提示重启手机一次）。

> 💡 免费 Apple ID 签名的应用有效期为 7 天，到期后用 Sideloadly 重新覆盖安装即可（App 内的配置会自动保留）。

#### 方式 B：有 Mac（使用 Xcode 15+ 直接安装）

1. 在 Mac 上安装 `xcodegen`（`brew install xcodegen`），进入 `ios/` 目录运行 `xcodegen generate`（或直接打开 `ios/AntigravityRemote.xcodeproj`）。
2. 在 Xcode 的 `Signing & Capabilities` 中勾选 **Automatically manage signing**，选择你的 Apple ID Team，并将 `Bundle Identifier` 修改为你自己的唯一标识。
3. 连接 iPhone（iOS 17+），点击 **▶ Run** 编译安装。

---

### 三、手机配对与外网远程控制

#### 1. 同一局域网（Wi-Fi / 手机热点）连接
1. 打开 iPhone 上的 **Antigravity Remote** -> 底部 **「设置」**。
2. 填入电脑终端打印的 **服务器地址**（如 `http://192.168.1.100:8787`）和 **Auth Token**。
3. 点击 **「测试连接」**（国行 iPhone 首次弹窗请允许 **「无线局域网与蜂窝数据」** 及 **「本地网络」** 权限）。
4. 显示绿色「连接成功（已连接 Antigravity）」后，切换到 **「项目对话」** 即可开始使用！

#### 2. 不在同一局域网（4G / 5G 外网远程控制）
推荐使用免费的 **[Tailscale](https://tailscale.com/)**：
1. 在电脑和 iPhone 上同时安装 Tailscale 并登录同一账号。
2. 复制电脑在 Tailscale 中的内网 IP（`100.x.x.x`）。
3. 将手机 App「设置」里的服务器地址改为 `http://100.x.x.x:8787` 即可随时随地安全连接（端到端加密，无需公网 IP 或端口映射）。

### ❓ 常见问题排查

- **测试连接提示 `The Internet connection appears to be offline.`**：
  国行 iPhone 未授予网络权限。请前往 iPhone **设置 -> Antigravity Remote -> 无线数据**，勾选 **「无线局域网与蜂窝数据」** 并开启 **「本地网络」**。
- **测试连接提示 `LS Connected: NO`**：
  说明启动 `node server.js` 的终端没有包含 Antigravity 环境变量。请在 **Antigravity 软件内部的终端** 中启动 `start.ps1` / `start.sh`。

---
---

## 🇺🇸 English Documentation

**Antigravity Remote** is a lightweight, open-source native **iOS 17+ SwiftUI app** + **zero-dependency Node.js bridge** that lets you remotely monitor and control **Google Antigravity** running on your desktop (Windows, macOS, or Linux) from your iPhone.

**No Mac or paid Apple Developer account is required** — a GitHub Actions workflow is included out of the box to build the unsigned `.ipa` in the cloud, ready to sideload via Sideloadly or AltStore.

### ✨ Features

- **📁 Project-Grouped Conversations**: Automatically groups threads by workspace folder (`Projects`), matching the Antigravity Desktop sidebar, with collapsible sections and search.
- **🚀 Create & Seamlessly Continue Threads**: Start new tasks in any project or send follow-up prompts inside existing threads (automatically stitches multi-turn transcript history and archives superseded idle snapshots via `conversationGroupId` so no duplicate threads clutter your sidebar).
- **🧠 Model & Reasoning Effort Selector**: Switch models (`Gemini 4 Carbon`, `Gemini 4 Neon`, `Claude Opus 5.5`, `Gemini Flash`, `Gemini Pro`, plus auto-discovered local models) and reasoning effort (`Low` / `Medium` / `High`) per turn.
- **📊 View Usage Dashboard**: Zero-token-cost analytics aggregated from local transcripts — inspect **Today / Last 7 Days / All-Time** input tokens, cache read tokens (with cache hit rate %), output tokens, and breakdowns by model and project.
- **⚡️ Live Status & Quick Actions**: Auto-polls running tasks (`RUN_STATE_RUNNING`), with swipe actions to **Pin, Star, Archive, Rename, or Delete** conversations.
- **🔒 Zero-Dependency Secure Bridge**: Built strictly on Node.js 18+ built-in modules (`node:http`, `node:fs`, `node:crypto`) with timing-safe Bearer token authentication.

---

### 1. Start the Desktop Bridge Server

> **Prerequisites**: [Node.js 18+](https://nodejs.org/) and Google Antigravity running on your computer.

Run the bridge from inside an **Antigravity integrated terminal** (so `ANTIGRAVITY_LS_ADDRESS` and `ANTIGRAVITY_CSRF_TOKEN` are automatically inherited):

**Windows (PowerShell):**
```powershell
cd bridge
.\start.ps1
```

**macOS / Linux:**
```bash
cd bridge
chmod +x start.sh
./start.sh
```

On startup, the terminal prints:
- `LS Connected: YES`
- `Auth Token`: A persistent random token saved in `bridge/.bridge-token`
- `LAN URLs`: e.g. `http://192.168.1.100:8787` (allow Node.js through your OS firewall if prompted)

#### Optional Environment Variables

| Variable | Default | Description |
| :--- | :--- | :--- |
| `BRIDGE_PORT` | `8787` | TCP port the bridge listens on |
| `BRIDGE_HOST` | `0.0.0.0` | Bind address (`127.0.0.1` for tunnel-only) |
| `BRIDGE_TOKEN` | *(auto-generated)* | Custom Bearer token override |
| `ANTIGRAVITY_BRAIN_DIR` | `~/.gemini/antigravity/brain` | Path to local Antigravity brain directory |

---

### 2. Install the iOS App (iOS 17+)

#### Option A: Without a Mac (Windows / Linux via GitHub Actions + Sideloadly)

1. **Fork this repository** on GitHub.
2. Go to the **Actions** tab and run **Build iOS IPA (Unsigned)**.
3. Once completed, download the `AntigravityRemote-iOS17-IPA` artifact and unzip `AntigravityRemote.ipa`.
4. Install **[Sideloadly](https://sideloadly.io/)** (and non-Microsoft-Store **iTunes** on Windows for USB drivers).
5. Connect your iPhone via USB, tap **Trust This Computer**, drag `AntigravityRemote.ipa` into Sideloadly, enter your Apple ID (a free Apple ID works), and click **Start**.
6. On your iPhone:
   - Go to **Settings -> General -> VPN & Device Management** and **Trust** your developer certificate.
   - Go to **Settings -> Privacy & Security -> Developer Mode**, turn it **ON**, and restart when prompted.

#### Option B: With a Mac (Xcode 15+)

1. Install XcodeGen (`brew install xcodegen`), `cd ios && xcodegen generate`, and open `AntigravityRemote.xcodeproj` in Xcode 15+.
2. Under **Signing & Capabilities**, enable **Automatically manage signing**, select your Team, and set a unique **Bundle Identifier**.
3. Select your iPhone (iOS 17+) and click **▶ Run**.

---

### 3. Connect & Control Anywhere

- **Same Wi-Fi / Hotspot (LAN)**: Open **Antigravity Remote -> Settings**, enter the printed `http://<LAN-IP>:8787` URL and `Auth Token`, and tap **Test Connection** (allow Local Network access when iOS prompts).
- **Anywhere over 4G / 5G (Tailscale)**: Install free **[Tailscale](https://tailscale.com/)** on both your computer and iPhone under the same account, then set the Server URL to `http://<Tailscale-IP>:8787`. No port forwarding or public IP needed!

---

### 📄 License

Released under the [MIT License](LICENSE).
