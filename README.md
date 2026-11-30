# Antigravity Remote for iOS

<p align="center">
  <strong>Control Google Antigravity on your PC/Mac right from your iPhone (iOS 17+)</strong><br/>
  <strong>在 iPhone (iOS 17+) 上随时随地远程控制电脑端的 Google Antigravity</strong>
</p>

<p align="center">
  <a href="#-简体中文说明">🇨🇳 简体中文</a> ·
  <a href="#-english-documentation">🇺🇸 English</a> ·
  <a href="../../releases">📦 Releases (Download .ipa)</a> ·
  <a href=".github/workflows/build-ios.yml">⚙️ GitHub Actions IPA Builder</a>
</p>

---

## 🇨🇳 简体中文说明

**Antigravity Remote** 是一套轻量、开源的 **iPhone (iOS 17+) 远程控制桌面端 Google Antigravity** 解决方案。无需购买苹果开发者账号，**即使只有 Windows 电脑（没有 Mac）也能直接从 Releases 下载现成 `.ipa`（或通过内置 GitHub Actions 免费云端编译）并用 Sideloadly 安装到手机**。

### ✨ 核心功能

- **📁 按项目分组管理对话**：与桌面端左侧栏一致，自动识别并按项目目录（Projects）分组展示所有对话，支持折叠/展开与搜索。
- **⚡️ 桌面级完整对话与工作流回显**：
  - **工具步骤折叠卡片**：还原桌面端 `Explored file, edited file >`、`Ran push changes to GitHub >` 等执行轨迹，点击可展开查看读取的文件行号、思考过程（Thinking）、执行的终端命令及输出。
  - **代码变更对比（`Files Changed +X -Y` · `Review`）**：自动统计每轮修改的文件数与增删行数，点击 `Review` 即可在手机上查看红绿代码 Diff。
  - **底栏快捷操作**：支持一键复制回复、👍/👎 标记、相对时间（`4m ago`）与执行耗时（`Worked for Xs`）显示。
  - **Agent 实时工作状态与待授权提醒**：实时回显当前任务焦点（Focus）、步骤进度清单（Steps Checklist）与运行秒表；当电脑端命令等待点击 Allow 授权时，手机端即时高亮提示并发送推送提醒。
- **🚀 新建与无缝续写对话**：支持在指定项目下新建对话，或在已有对话内直接继续发送指令（自动拼接多轮上下文并归档旧快照，避免侧边栏产生重复同名对话）。
- **🖼 聊天图片与截图预览**：完整支持查看对话中上传的截图、AI 生成的本地图片及 Markdown 图片；点击图片可全屏双指缩放查看，并支持一键保存相册或转发分享。
- **🔔 实时消息推送（双通道）**：
  - **内置 SSE 实时通知**：零第三方依赖，Antigravity 回复新消息或完成任务时直接弹出 iOS 系统通知横幅与提示音，**点击横幅一键跳转到对应对话**。
  - **锁屏后台强推送（可选 Bark / ntfy / Server酱 / Webhook）**：针对免费 Apple ID 自签无法使用苹果付费 APNs 证书的限制，支持在「设置」中填入免费 [Bark](https://apps.apple.com/app/bark-customed-notifications/id1403753865) 或 [ntfy](https://ntfy.sh) 地址，手机锁屏或划掉后台也能 24 小时秒收通知。
- **🧠 自由切换模型与推理级别**：在对话内或新建对话时，支持自由选择模型（如 `Gemini 4 Carbon`、`Gemini 4 Neon`、`Claude Opus 5.5`、`Gemini Flash`、`Gemini Pro` 等）及推理强度（`Low` / `Medium` / `High`）。
- **📊 View Usage 用量统计面板**：本地零成本统计 **今日 / 近 7 天 / 累计全部** 的输入 Token、缓存读取与命中率、输出 Token，并提供按模型和按项目的消耗排行。
- **⚡️ 实时状态与快捷操作**：支持运行中对话自动刷新，左滑/右滑快捷 **置顶、星标、归档、重命名、删除**。
- **🔒 零依赖安全桥接**：电脑端 `bridge/` 仅使用 Node.js 原生标准库（零 `npm install` 依赖），采用恒定时间比对的 `Bearer Token` 鉴权与图片路径 `HMAC-SHA256` 签名校验。

### 🏗 架构原理

```mermaid
flowchart LR
    iOS["📱 iPhone App<br/>(SwiftUI · iOS 17+)"] -- "HTTP + SSE + Bearer Token<br/>(Wi-Fi LAN / Tailscale)" --> Bridge["🖥 Bridge Server v2.1<br/>(Node.js · Port 8787)"]
    Bridge -- "Connect RPC + CSRF" --> LS["⚡ Antigravity Language Server<br/>(ConversationService)"]
    Bridge -- "Read-only JSONL & Signed Media" --> Logs["📂 Local Brain Transcripts<br/>(Messages, Images & Usage)"]
    Bridge -. "Optional Lock-Screen Push" .-> APNs["🔔 Bark / ntfy / Webhook"]
```

---

### 💡 重要机制说明：手机端续聊与桌面端历史记录（必读）

由于 Google Antigravity 官方目前开放的本地 `ConversationService` 接口仅提供了 `CreateConversation` / `ListConversations` / `GetConversation` / `UpdateConversation` / `DeleteConversation` 五个方法，**暂未开放向一个已存在的会话窗口直接追加消息（`SendMessage`）的接口**。

为了让你在手机上获得流畅、无重复对话框的连续对话体验，本项目采用了 **「会话组上下文拼接 + 自动归档旧快照」** 机制：

1. **当你在手机 App 的已有对话里继续发消息时**：
   - Bridge 会自动提取前序多轮对话摘要（`Context Chain`）注入新快照，让 AI 完整保留上下文记忆；
   - 通过官方 `conversationGroupId` 将前后会话绑定为同一组，并将上一轮已空闲的旧会话自动标记为 **`archived: true`（归档）**。
2. **📱 在手机 App 上的表现**：
   - 页面**停留在原对话框内不跳转**，Bridge 会把同组所有历史轮次的文字和图片无缝拼接在一起展示，列表里也只会显示**唯一一个**对话，体验与微信连续聊天一致。
3. **💻 在电脑桌面端上的表现（为什么电脑窗口里看不到手机续聊前的气泡？）**：
   - 因为上一轮快照已被自动归档，电脑左侧栏同样只会干净地保留**最新那 1 条同名对话**（不会每发一句话就堆出一串重复对话框）。
   - 但由于 Antigravity 桌面端界面不会把同一 `conversationGroupId` 的多段快照合并显示在一个窗口里，你在电脑上点开最新这条对话时，窗口内只显示**从手机最后一次发消息那一刻往后的对话气泡**。
   - **⚠️ 之前的聊天记录并没有丢失！** 它们完好保存在电脑左侧栏的 **「Archived / 已归档」** 列表中（在手机 App 里直接点开该对话也能看到从头到尾拼接好的完整历史记录）。待后续 Antigravity 官方开放原生 `SendMessage` 接口后，即可升级为电脑与手机实时共用同一窗口。

---

### 一、电脑端启动 Bridge 服务（Windows / macOS / Linux）

> **前置要求**：电脑已安装 [Node.js 18+](https://nodejs.org/) 且正在运行 Google Antigravity 桌面端。

为了让 Bridge 自动继承 `ANTIGRAVITY_LS_ADDRESS` 和 `ANTIGRAVITY_CSRF_TOKEN` 环境变量，请在 **Antigravity 内置终端** 执行：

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

1. 直接在本仓库右侧 **[Releases](../../releases)** 下载最新的 `AntigravityRemote.ipa`（或者 Fork 本仓库后在 **Actions** 运行 `Build iOS IPA (Unsigned)` 自行构建）。
2. 在电脑上安装苹果驱动（Windows 请安装官网非商店版 **iTunes**）以及免费签名工具 **[Sideloadly](https://sideloadly.io/)**（或 AltStore）。
3. 用数据线将 iPhone 连接到电脑，在手机上点击「信任此电脑」。
4. 打开 **Sideloadly**：
   - 将 `AntigravityRemote.ipa` 拖入左侧 IPA 框；
   - 输入你的 **Apple ID**（普通免费账号均可）；
   - 点击 **Start** 完成签名安装。
5. 在 iPhone 上完成首次信任：
   - **设置 -> 通用 -> VPN与设备管理** -> 点击你的 Apple ID -> 点击 **信任**。
   - **设置 -> 隐私与安全性 -> 开发者模式**（滑到最底部开启，并按提示重启手机一次）。

> 💡 免费 Apple ID 签名的应用有效期为 7 天，到期后用 Sideloadly 重新覆盖安装即可（App 内的服务器、Token 与推送配置会自动保留）。

#### 方式 B：有 Mac（使用 Xcode 15+ 直接安装）

1. 在 Mac 上安装 `xcodegen`（`brew install xcodegen`），进入 `ios/` 目录运行 `xcodegen generate`（或直接打开 `ios/AntigravityRemote.xcodeproj`）。
2. 在 Xcode 的 `Signing & Capabilities` 中勾选 **Automatically manage signing**，选择你的 Apple ID Team，并将 `Bundle Identifier` 修改为你自己的唯一标识。
3. 连接 iPhone（iOS 17+），点击 **▶ Run** 编译安装。

---

### 三、手机配对、外网远程与消息推送配置

#### 1. 局域网（Wi-Fi / 热点）或外网（Tailscale）连接
1. 打开 iPhone 上的 **Antigravity Remote -> 设置**。
2. 填入电脑终端打印的 **服务器地址**（同一 Wi-Fi 填 `http://192.168.x.x:8787`；若使用 **[Tailscale](https://tailscale.com/)** 4G/5G 外网异地控制，填电脑的 Tailscale IP `http://100.x.x.x:8787`）和 **Auth Token**。
3. 点击 **「测试连接」**（国行 iPhone 首次弹窗请允许 **「无线局域网与蜂窝数据」** 及 **「本地网络」** 权限）。

#### 2. 配置消息推送通知
- **App 内置实时通知（默认开启）**：首次授权系统通知权限后，只要 App 在前台运行或刚切入后台，电脑端 Antigravity 产生新回复或任务执行完毕时都会立即弹出系统通知横幅，点击即可进入对应对话。
- **锁屏后台 24 小时强推送（推荐搭配 Bark）**：
  1. 由于免费 Apple ID 自签应用无法获取苹果付费开发者 APNs 锁屏唤醒权限，iOS 锁屏一段时间后会挂起后台长连接。
  2. 你可以在 App Store 免费下载开源推送工具 **[Bark](https://apps.apple.com/app/bark-customed-notifications/id1403753865)**（也支持 `ntfy.sh`、Server酱或飞书/钉钉 Webhook）。
  3. 复制 Bark App 里的专属链接（形如 `https://api.day.app/你的Key`），粘贴到 **Antigravity Remote -> 设置 -> 消息推送通知** 输入框中，点击 **「保存推送配置并发送测试通知」** 即可实现全天候锁屏秒收推送！

### ❓ 常见问题排查

- **测试连接提示 `The Internet connection appears to be offline.`**：
  国行 iPhone 未授予网络权限。请前往 iPhone **设置 -> Antigravity Remote -> 无线数据**，勾选 **「无线局域网与蜂窝数据」** 并开启 **「本地网络」**。
- **测试连接提示 `LS Connected: NO`**：
  说明启动 `node server.js` 的终端没有包含 Antigravity 环境变量。请在 **Antigravity 软件内部的终端** 中启动 `start.ps1` / `start.sh`。
- **手机下发命令后显示「等待电脑端授权执行命令」怎么办？**：
  出于安全边界限制，Antigravity 官方未开放外部接口远程替你点击权限弹窗的 `Allow` 按钮。如果你出门在外希望手机发指令全程免点授权自动执行，只需在电脑端 Antigravity 左下角 **Settings -> Tool Execution Policy**（或项目级 **Auto-Execution Policy**）设为 **`always-proceed`**（或在电脑弹窗时勾选一次 **Always allow** 加入白名单）即可。

---
---

## 🇺🇸 English Documentation

**Antigravity Remote** is a lightweight, open-source native **iOS 17+ SwiftUI app** + **zero-dependency Node.js bridge** that lets you remotely monitor and control **Google Antigravity** running on your desktop (Windows, macOS, or Linux) from your iPhone.

**No Mac or paid Apple Developer account is required** — download the prebuilt `.ipa` directly from **[Releases](../../releases)** (or build via the included GitHub Actions workflow) and sideload with Sideloadly or AltStore.

### ✨ Features

- **📁 Project-Grouped Conversations**: Automatically groups threads by workspace folder (`Projects`), matching the Antigravity Desktop sidebar, with collapsible sections and search.
- **⚡️ Desktop-Parity Timeline & Live Agent Status**:
  - **Expandable Activity Groups**: Displays `Explored file, edited file >`, `Ran push changes to GitHub >`, thinking traces, executed commands, and terminal outputs inline.
  - **Files Changed & Diff Review (`+X -Y` · `Review`)**: Summarizes modified files per turn with a built-in red/green code diff viewer sheet.
  - **Turn Footer & Live Progress**: One-tap Copy, 👍/👎 feedback, relative timestamps (`4m ago`), `Worked for Xs` duration, live `update_focus` / `update_steps` checklists, and instant alerts when a desktop command awaits `Allow` approval (tip: set **Settings -> Tool Execution Policy** to `always-proceed` on Desktop for unattended mobile execution).
- **🚀 Create & Seamlessly Continue Threads**: Start new tasks in any project or send follow-up prompts inside existing threads without creating duplicate entries in your sidebar.
- **🖼 Rich Image & Screenshot Viewer**: Renders user-uploaded screenshots, locally generated images, and Markdown images right inside chat bubbles — complete with full-screen pinch-to-zoom, double-tap zoom, and native iOS Share / Save to Photos.
- **🔔 Dual-Channel Push Notifications**:
  - **Built-in Real-Time SSE Notifications**: Zero external services needed — pops native iOS notification banners with sound whenever Antigravity replies or finishes a task, with tap-to-open deep linking into the exact thread.
  - **24/7 Lock-Screen Push Relay (Bark / ntfy / Webhook)**: Because apps sideloaded with a free Apple ID cannot use paid Apple APNs entitlements when suspended in deep sleep, you can optionally paste a free **[Bark](https://apps.apple.com/app/bark-customed-notifications/id1403753865)**, **[ntfy.sh](https://ntfy.sh)**, or custom Webhook URL in **Settings** for instant 24/7 lock-screen wake-up notifications.
- **🧠 Model & Reasoning Effort Selector**: Switch models (`Gemini 4 Carbon`, `Gemini 4 Neon`, `Claude Opus 5.5`, `Gemini Flash`, `Gemini Pro`, plus auto-discovered local models) and reasoning effort (`Low` / `Medium` / `High`) per turn.
- **📊 View Usage Dashboard**: Zero-token-cost analytics aggregated from local transcripts — inspect **Today / Last 7 Days / All-Time** input tokens, cache read tokens (with cache hit rate %), output tokens, and breakdowns by model and project.
- **🔒 Zero-Dependency Secure Bridge**: Built strictly on Node.js 18+ standard modules (`node:http`, `node:fs`, `node:crypto`) with timing-safe Bearer token auth and `HMAC-SHA256` signed read-only media URLs.

---

### 💡 Important Note: How Mobile Thread Continuation Works

Google Antigravity's local `ConversationService` RPC currently exposes five methods (`CreateConversation`, `ListConversations`, `GetConversation`, `UpdateConversation`, and `DeleteConversation`) and **does not yet expose a `SendMessage` method to append a user turn directly into an already-open desktop window**.

To provide a clean, single-thread experience without cluttering your sidebar with duplicate titles, **Antigravity Remote** uses **Conversation Group Stitching + Snapshot Auto-Archiving**:

1. **When you reply inside an existing thread from your iPhone**:
   - The Bridge creates a continuation snapshot preloaded with recent conversation turns (`Context Chain`) so the AI retains full context;
   - It links the snapshots together under the same official `conversationGroupId` and automatically marks the superseded idle snapshot as **`archived: true`**.
2. **📱 On the iPhone App**:
   - You remain inside the exact same chat view. The Bridge automatically stitches all messages and images across the entire `conversationGroupId` chain into one continuous timeline, and your project list shows **only 1 unified conversation**.
3. **💻 On the Desktop App (Why don't older chat bubbles show in the new Desktop window?)**:
   - Because the prior snapshot is auto-archived, your Desktop sidebar stays clean with **only 1 active thread** instead of accumulating duplicates on every mobile message.
   - However, because the Desktop UI does not visually merge separate snapshots sharing a `conversationGroupId`, clicking the active thread on Desktop displays turns starting from your most recent mobile reply.
   - **⚠️ Earlier messages are NEVER deleted!** All previous snapshots remain safely preserved under **Archived** in your Desktop sidebar (and are always visible in full stitched form inside the iPhone app). Once Antigravity adds an official `SendMessage` RPC in a future release, both Desktop and Mobile will share a single live window directly.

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
- `Auth Token`: Persistent random token stored in `bridge/.bridge-token`
- `LAN URLs`: e.g. `http://192.168.1.100:8787` (allow Node.js through your OS firewall if prompted)

---

### 2. Install the iOS App (iOS 17+)

#### Option A: Without a Mac (Windows / Linux via GitHub Releases + Sideloadly)

1. Download `AntigravityRemote.ipa` from **[Releases](../../releases)** (or fork this repo and run the **Build iOS IPA (Unsigned)** GitHub Action).
2. Install **[Sideloadly](https://sideloadly.io/)** (and non-Microsoft-Store **iTunes** on Windows for USB drivers).
3. Connect your iPhone via USB, tap **Trust This Computer**, drag `AntigravityRemote.ipa` into Sideloadly, enter your Apple ID (a free Apple ID works), and click **Start**.
4. On your iPhone:
   - Go to **Settings -> General -> VPN & Device Management** and **Trust** your developer certificate.
   - Go to **Settings -> Privacy & Security -> Developer Mode**, turn it **ON**, and restart when prompted.

#### Option B: With a Mac (Xcode 15+)

1. Install XcodeGen (`brew install xcodegen`), `cd ios && xcodegen generate`, and open `AntigravityRemote.xcodeproj` in Xcode 15+.
2. Under **Signing & Capabilities**, enable **Automatically manage signing**, select your Team, and set a unique **Bundle Identifier**.
3. Select your iPhone (iOS 17+) and click **▶ Run**.

---

### 3. Connect, Remote Access & Push Notifications

- **Same Wi-Fi / Hotspot (LAN)**: Open **Antigravity Remote -> Settings**, enter `http://<LAN-IP>:8787` and `Auth Token`, and tap **Test Connection** (allow Local Network access when iOS prompts).
- **Anywhere over 4G / 5G (Tailscale)**: Install free **[Tailscale](https://tailscale.com/)** on both your computer and iPhone under the same account, then set the Server URL to `http://<Tailscale-IP>:8787`.
- **Push Notifications**:
  - **In-App / Foreground & Grace-Window SSE Notifications** work out of the box once iOS notification permission is granted.
  - **24/7 Lock-Screen Push**: Install **[Bark](https://apps.apple.com/app/bark-customed-notifications/id1403753865)** or **[ntfy](https://ntfy.sh)** on your iPhone, paste your endpoint URL (e.g. `https://api.day.app/<YourKey>` or `https://ntfy.sh/<YourTopic>`) into **Settings -> Push Notifications**, and tap **Save & Send Test Push**.

---

### 📄 License

Released under the [MIT License](LICENSE).
