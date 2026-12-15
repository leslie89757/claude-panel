<div align="center">

# Claude 面板

**运行在 Parallels macOS VM 中的 Claude Code 图形化工作台 — macOS 桌面 + Android。**

[![GitHub stars](https://img.shields.io/github/stars/leslie89757/claude-panel?style=social)](https://github.com/leslie89757/claude-panel/stargazers)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)
[![Release](https://img.shields.io/github/v/release/leslie89757/claude-panel?display_name=tag&label=release)](https://github.com/leslie89757/claude-panel/releases)
[![Platform](https://img.shields.io/badge/platform-macOS%20%7C%20Android-blue)](https://github.com/leslie89757/claude-panel)
[![Download APK](https://img.shields.io/badge/Download-Android%20APK-3DDC84?logo=android&logoColor=white)](https://github.com/leslie89757/claude-panel/releases/latest)

<img src="docs/screenshots/macos-cli.png" width="86%" alt="Claude 面板内嵌 Claude Code CLI">

</div>

> **设计目标：通过 VM 隔离降低 Claude 账号被封的风险。**
>
> 把 Claude Code 的登录、运行环境、配置和会话记录固定在专用 Parallels macOS VM 中；macOS 面板和 Android 客户端只做界面，不直接登录 Claude。这样能减少多设备/多客户端切换、环境频繁变化、并发写同一会话带来的账号风控和封号风险。
>
> 它是一个**隔离层，不是封号保证**，也不是多账号或绕过平台风控的工具。请只使用你有权使用的账号，并遵守 Anthropic 的服务条款。

本项目不是另一个模型客户端，而是 **官方 Claude CLI 的图形化管理工作台**：VM 里运行官方 Claude Code CLI，macOS 面板渲染真实终端并读取官方 transcript，Android 通过一个小型 TLS 桥接服务远程操作同一台 VM。

## 为什么要用 VM 隔离？

<img src="docs/isolation.svg" width="100%" alt="Claude 面板账号风险隔离模型">

### 隔离原则

1. **只保留一个 Claude 运行环境。** Claude Code、登录状态、设置、缓存和 transcript 都只在 Parallels macOS VM 中；宿主机面板不登录 Claude。
2. **客户端只做界面。** macOS 面板通过 `prlctl exec` 发送命令；Android 通过 `claude-bridge` 的 HTTPS/WebSocket 访问。两端都不持有 Claude 凭据。
3. **环境和身份固定。** 专用 macOS 用户、home、UID 和 Claude 配置保持不变，宿主机的日常变化不会传导到 Claude 运行时。
4. **只有一份 transcript。** 终端、管理页和 Android 读取同一份 `~/.claude/projects/*.jsonl`；桌面上开的会话就是手机上的同一个会话。
5. **并发保护。** 桥接服务会检测 active 会话，默认拒绝第二个写入者，必须明确确认才会强制 resume。
6. **用量可见。** 面板读取 Claude 自己的 `/usage` 数据，在侧栏显示 5 小时 / 7 天额度。

### 能降低什么，不能保证什么

| 风险 / 摩擦 | 设计上的处理 |
|---|---|
| 多台设备、多个客户端分别登录 | Claude 只在 VM 中认证一次，其他端都是轻客户端 |
| 设备/环境频繁变化 | VM、用户、配置和 transcript 固定 |
| 凭据在多台机器之间复制 | 不导出 Claude token，CLI 自己保留登录状态 |
| 两个客户端同时写一个会话 | active 会话检测 + 强制 resume 确认 |
| 看不到账号额度 | 5 小时 / 7 天用量卡和 `/usage` 集成 |

**它不会保证账号安全，也不用于绕过 Anthropic 的执法或多账号滥用。** 目标是让运行环境更稳定、减少误伤和并发冲突；请遵守适用的服务条款。

## 基于官方 Claude CLI 的图形化界面

Claude 面板刻意保持 **CLI-first**：不调用私有 API，不维护另一套会话存储。所有界面操作都对应官方 CLI 能力：

| 界面操作 | 底层 CLI / 数据 |
|---|---|
| 新会话 | `claude` |
| 继续 / 恢复 | `--continue` / `--resume <id>` |
| 分叉 / 节点分叉 | `--fork-session`、`/fork`、`/rewind` |
| 模型 / Effort | `/model`、`/effort` |
| 权限模式 | Shift+Tab、`/permissions` |
| 压缩 / 上下文 | `/compact`、`/context` |
| 账号用量 | `/usage` |
| 会话库 / 时间线 | `~/.claude/projects/*.jsonl` |
| Android 终端 / 对话 | 桥接服务 → 同一 CLI / PTY |

终端是真实的 SwiftTerm 终端，不是文本模拟；管理页是同一份 transcript 的结构化阅读器。可以在 TUI 和图形界面之间来回切换，不丢上下文。

## macOS 端功能

### 1. 工作区与内嵌终端

- **真实 Claude Code TUI**：SwiftTerm 渲染官方 CLI，不是文本模拟；支持鼠标滚动、查找（⌘F）、主题切换和窗口缩放。
- **多标签 / 分屏 / 独立窗口**：⌘T 新标签、⌘D 向右分屏、⇧⌘D 向下分屏、⌘N 新建面板窗口；标签页可以拖到独立窗口，也可以收回主工作区。
- **三种启动方式**：新会话、恢复指定会话 ID、继续最近一次会话；工作目录可以手动填 VM 路径，也可以拖入/选择文件夹自动转换成 Parallels 共享路径。
- **启动参数**：可选择 `--dangerously-skip-permissions`；恢复时显示原会话 ID；启动前可预览目录、git 分支和文件列表。
- **CLI 状态条**：在终端下方/管理页顶部显示模型、Effort、权限模式、上下文进度，并提供 `/model`、`/effort`、`/permissions`、`/compact`、`/context` 和常用斜杠命令菜单。
- **会话保活与切换**：切到管理页阅读不会杀掉终端进程；切回终端时继续原来的 PTY。

### 2. 管理 / 会话阅读 / 分叉

左侧资料库 + 中间三栏（项目 / 会话 / 详情）构成管理页：

- **项目与会话**：添加项目、收藏、搜索、重命名、删除、拖动排序；资料库按项目分组，顶部显示会话数。
- **会话详情**：时间线、Markdown、代码块、表格、工具调用摘要、流式文本、长消息折叠、复制、回到最新。
- **继续与分叉**：继续会话、末尾分叉、节点分叉（两步向导）、从某条用户消息剪刀分叉、`/fork`、`/rewind`、复制 `/branch` 命令、复制会话 ID。
- **Worktree / Git**：为分叉或新任务创建隔离 worktree；查看 Git 状态、分支、路径；在 Finder 中显示项目。
- **直接发消息**：管理页底部 composer 可以直接发送到当前会话；支持粘贴图片/文件附件，外部会话发送前会二次确认。
- **产物预览**：自动发现 AI 生成的文档/图片/代码文件，在右侧产物栏预览文本或图片，可复制/在 Finder 打开。
- **账号用量**：左下角显示账号邮箱、套餐、5 小时/7 天百分比和重置时间，可手动刷新。

### 3. 控制面板

- **快速启动**：交互模式、跳过权限、继续上次、按 ID 恢复。
- **诊断**：Claude Code 版本、登录状态、`claude doctor`、启动器状态。
- **VM 操作**：打开 VM 交互 shell、重启 Claude Code 启动器。
- **一次性提问**：`claude -p` 输入框，适合快速问一句。
- **VM 命令**：在 VM 中执行任意命令（如 `claude --version`、`ls ~`），输出区支持复制和清空。

### 4. 外观、窗口与侧栏

- **主题**：亮色 / 深色 / 跟随系统，多套主题预设（如暖纸陶土、雾蓝钢青等）。
- **可收起侧栏**：左侧导航可以折叠成窄轨道，给终端/管理页更大空间。
- **窗口化**：工作区可以整体变成独立窗口；标签页可以单独拖出窗口；管理页和终端可以并排查看。
- **资料库 / 账号用量**：侧栏常驻项目库和账号用量卡片，底部可切换主题和打开 VM 信息。

### macOS 快捷键

| 快捷键 | 功能 |
|---|---|
| `⌘N` | 新建面板窗口 |
| `⌘T` | 新建标签页 |
| `⌘D` | 向右分屏 |
| `⇧⌘D` | 向下分屏 |
| `⌘F` | 查找终端内容 |
| `⌘W` / `⇧⌘W` | 关闭标签页 / 当前面板（以应用实际菜单为准） |

### 典型工作流

1. **新项目**：资料库右上角“+”选择文件夹 → 项目行右键“打开新会话” → 在终端里开始 Claude Code。
2. **日常阅读**：资料库选择会话 → 管理页看结构化对话/工具调用 → 需要时点“打开 CLI”回到真实终端。
3. **分叉实验**：在用户消息剪刀或节点分叉向导创建新分支 → 可选独立 worktree → 原会话保持不变。
4. **手机接管**：Android 连接同一台 VM → 从会话列表打开同一会话 → 在手机上看对话或切终端。

## Android 端功能

Android 客户端不是另一个 Claude 登录端，而是通过 `claude-bridge` 操作同一台 VM 的远程界面。Claude 凭据始终留在 VM，手机只保存 bridge token。

手机端的定位是“远程界面”，不是第二个 Claude 运行时：桌面面板打开会话时，手机发送的消息会写入桌面端同一个共享 PTY，CLI 进程始终只有一个；没有共享终端时手机保持只读，不会偷偷启动第二个 `--resume` 进程。新建会话是手机端唯一会主动创建 CLI 的场景。共享 PTY 的 socket 只存在于 Mac/VM 本机，按 session id 隔离，不会暴露到网络。

### 底部四个 Tab

| Tab | 能做什么 |
|---|---|
| **工作区** | 新建会话、继续最近、按 ID 恢复；填写 VM 工作目录、选择是否跳过权限；查看最近会话和连接状态 |
| **会话** | 按项目筛选会话；查看标题、消息数、模型、分支、运行状态；打开对话或终端 |
| **文件** | 本机 ↔ 远程 Mac 双向浏览/上传/下载；选择远程目录；显示对应 VM 路径 |
| **设置** | bridge 地址、token、默认工作目录、默认跳过权限；保存并测试连接 |

### 工作区：启动和接管会话

- **新会话**：输入 VM 工作目录，点击“新会话”在手机终端启动 Claude Code。
- **继续最近 / 恢复指定会话**：打开当前目录最近或指定 ID 的会话；桌面端已打开同一会话时可直接在手机对话里继续，否则保持只读。
- **跳过权限**：对应 `--dangerously-skip-permissions`，可在设置里改默认值。
- **最近会话**：直接看到最近会话并打开；顶部显示“已连接 / 未连接 / 连接中”。
- **连接测试**：设置页保存后会请求 bridge 的 health/capabilities，确认 TLS、token 和 VM 状态。

### 会话页：对话与共享终端

- **对话视图**：Markdown、代码块、工具调用摘要、流式回复、输入框、停止按钮；数据来自同一份 transcript。
- **共享终端**：桌面面板打开会话时，手机发送的消息会写入桌面端同一个 PTY，CLI 进程始终只有一个。
- **没有共享终端时只读**：已有会话未在共享终端中运行时，手机显示对话并提示“未在共享终端中运行”，不会偷偷启动第二个 `--resume` 进程。
- **新建会话**：手机可以在终端中启动真实 Claude Code TUI（WebView + xterm.js，提供 PgUp/PgDn/Esc/Tab/Ctrl+C 快捷键栏），这是手机端唯一会主动创建 CLI 的场景。
- **桌面端接管**：共享 PTY 以 session id 为键；桌面面板 resume 同一会话时会 attach 到已存在的 CLI，而不是再起一个。
- **分叉**：分叉先分配新的 session id 并注册共享 PTY，手机打开新分叉后可直接继续对话。
- **附件**：在对话输入框粘贴/选择图片或文件，先上传到远程目录，再把 VM 路径插入消息。
- **标题同步**：读取 Mac 面板的 aliases/forks，别名和“分叉 · 时间”标题与 macOS 侧一致。

### 文件页：本机与远程 Mac 双向传输

- **本机侧**：默认使用 App 专属目录；也可以授予“所有文件访问权限”直接浏览手机存储（含 Download/Documents/DCIM/Pictures），或用 SAF 授权任意子文件夹。
- **远程侧**：浏览 Mac 主目录，并显示对应的 VM 路径；最近会话目录可以一键跳转。
- **目录选择器**：上传时弹出目录选择器，分“项目目录”（默认，带最近项目）和“系统目录”两个 Tab，支持上一级、主目录、进入子目录。
- **上传 / 下载**：带进度、同名冲突确认；适合把手机文件送进 Claude 项目，或把产物拉回手机。
- **附件上传**：会话附件复用同一套远程目录选择逻辑，默认停在当前会话的项目目录。

### 设置 / 远程链路

- **bridge 地址**：局域网默认 `https://<Mac-IP>:18787`；外网通过 `frp` 使用 `https://<FRP-HOST>:19966`。
- **token**：保存在 App 设置中；WebSocket 首包认证，不放进 URL。
- **TLS**：App 固定信任 `res/raw/bridge_cert.pem`；更换 bridge 证书后必须同步替换并重新构建。
- **默认工作目录**：手机端只保存 Mac/VM 路径，不保存 Claude 登录信息。
- **安全**：bridge 是唯一网络入口；不要把 `18787`/`19966` 无 token 暴露到公网。

### Android 典型工作流

1. **手机查看进度**：打开正在运行的会话 → 对话视图；桌面端已打开同一会话时可直接在手机继续输入（共享 PTY）。
2. **手机新会话**：工作区 → 新会话 → 在手机终端启动 CLI；桌面端可以 attach 到同一会话。
3. **手机传文件**：文件页选择本机文件 → 选择远程项目目录 → 上传 → 在对话里引用 VM 路径。
4. **外网访问**：frp 映射 `19966 → 18787` → 手机设置外网地址 → 同一 token/TLS 链路。

## 使用方式

**1. 桌面工作台。** 启动或恢复会话，用标签页/分屏/独立窗口同时管理多个项目；一边看真实 Claude TUI，一边在管理页阅读同一会话。

**2. 历史与分叉。** 浏览项目和 transcript，搜索、重命名、排序，按节点分叉，打开 worktree，预览 AI 生成的产物，不需要碰 CLI 的数据格式。

**3. 手机远程。** Android 通过局域网或 `frp` 连接同一台 VM；终端、原生对话和文件页共用同一份会话。

**4. 账号隔离运维。** Claude 只在一个 VM 用户下登录；桌面和手机只作为客户端。面板和桥接服务从不复制或展示 Claude 凭据。

## 截图

<p align="center">
  <img src="docs/screenshots/macos-cli.png" width="92%" alt="macOS 内嵌 Claude Code CLI">
</p>
<p align="center"><sub>macOS 面板内嵌的真实 Claude Code CLI（demo 会话）</sub></p>

<p align="center">
  <img src="docs/screenshots/macos-management.png" width="92%" alt="macOS 会话管理页">
</p>
<p align="center"><sub>管理页：左侧资料库过滤到 demo 项目，右侧查看会话/分叉/产物，底部可直接发送。账号用量区域已隐藏。</sub></p>

<p align="center">
  <img src="docs/screenshots/android-settings.png" width="34%" alt="Android 桥接设置">
  <img src="docs/screenshots/android-chat.png" width="34%" alt="Android 会话页">
</p>

<sub>桌面、CLI 和 Android 截图使用 demo 数据；工作区/控制面板截图因界面包含启动器名称，未放入公开版。</sub>

## 下载

| 平台 | 文件 | 说明 |
|---|---|---|
| macOS 14+ | [claude-panel-macos-0.1.0.dmg](https://github.com/leslie89757/claude-panel/releases/download/v0.1.0/claude-panel-macos-0.1.0.dmg) | Apple Silicon，ad-hoc 签名 |
| Android 8.0+ | [claude-panel-android-0.1.0-debug.apk](https://github.com/leslie89757/claude-panel/releases/download/v0.1.0/claude-panel-android-0.1.0-debug.apk) | debug 签名 |

校验文件：[macOS SHA-256](https://github.com/leslie89757/claude-panel/releases/download/v0.1.0/claude-panel-macos-0.1.0.dmg.sha256) · [Android SHA-256](https://github.com/leslie89757/claude-panel/releases/download/v0.1.0/claude-panel-android-0.1.0-debug.apk.sha256)

macOS DMG 未公证。如果 Gatekeeper 阻止打开，右键 App 选择“打开”，或执行：

```bash
xattr -dr com.apple.quarantine "/Applications/Claude 面板.app"
```

Android APK 是 debug 预览包；正式分发请自行配置 release 签名。

## 架构

```text
macOS 面板 (SwiftUI + SwiftTerm)             Android 客户端 (Kotlin + Compose)
        |                                           |
        | prlctl exec                               | HTTPS / WSS + token
        v                                           v
+----------------------+                  +----------------------+
| Parallels macOS VM   |<--- prlctl exec --| claude-bridge        |
|  Claude Code CLI    |                  | FastAPI :18787 TLS    |
|  ~/.claude/projects  |                  | REST + WebSocket      |
+----------------------+                  +----------------------+
        |
        v
  Claude API / claude.ai
```

macOS 面板和 Android 操作的是同一台 VM、同一套 `~/.claude` 数据。桥接服务是 Android 的唯一网络入口，本身不存储会话。

## 项目结构

| 路径 | 说明 |
|---|---|
| `Sources/ClaudePanel` | macOS SwiftUI 应用和内嵌终端 |
| `android/` | Android 客户端（Kotlin + Compose，WebView 中的 xterm.js） |
| `bridge/` | Android 使用的 FastAPI/WebSocket 桥接服务 |
| `vm_query.py`、`vm_pty_helper.py` | 被 macOS 应用内嵌的 VM 侧助手 |

## 部署条件

### 1. 最小部署 / 完整部署

| 方案 | 需要部署什么 | 适合 |
|---|---|---|
| 仅 macOS 桌面 | Mac + Parallels macOS VM + Claude Code + 启动器 + Claude 面板 App | 本地开发、账号隔离、只用桌面 |
| 桌面 + Android | 再加 `claude-bridge`、TLS 证书、token、Android APK | 手机远程看会话/终端/文件 |
| 桌面 + Android + 外网 | 再加 `frp` 客户端/服务端 | 不在同一局域网时远程访问 |

如果只使用 macOS 面板，可以**不部署 bridge 和 Android**；如果只使用终端、不需要共享目录，也可以不启用 Parallels 共享文件夹。

### 2. 宿主机 Mac

- macOS 14+。
- 支持 `prlctl exec` 的 Parallels Desktop。
- Release 里的 macOS DMG 是 **Apple Silicon（arm64）**；Intel Mac 需要自行从源码构建。
- 宿主机用户能执行 `/usr/local/bin/prlctl`，并且能访问 Parallels VM。
- 端口 `18787` 在局域网内可达（只部署桌面时可忽略）。
- 如果使用 frp，宿主机需要能访问 frps 服务器。

### 3. Parallels macOS VM

- 一台 **macOS guest VM**，默认名称必须是 `macOS`（源码里 `prlctl exec macOS ...` 写死了这个名字；改源码可换名）。
- VM 内有一个可登录的 Claude Code 用户，默认 UID 为 **501**；可以用 `CLAUDE_PANEL_VM_UID` / `CLAUDE_PANEL_VM_USER` / `CLAUDE_PANEL_GUEST_HOME` 覆盖。
- VM 内已安装并可运行 **Claude Code 2.1.x**（当前测试版本：2.1.334 / 2.1.335），并且已经登录。
- VM 内 Claude Code CLI 可以正常启动，并且你使用的启动器后台服务正在运行：

```bash
claude --version
# 启动器状态请按你所用的启动器检查
```

- 默认直接在 VM 中运行 `claude`。如果使用自己的启动器/代理包装器，在 Mac 宿主主目录创建 `~/.claude-panel-launcher.json`：

```json
{
  "command": ["/path/to/launcher", "run", "claude"],
  "status_command": ["/path/to/launcher", "status"],
  "restart_command": ["/path/to/launcher", "restart", "--force"]
}
```

  `command` 是启动 Claude Code 的基础命令，会追加 `--dangerously-skip-permissions`、`--resume` 等参数；`status_command` / `restart_command` 可选，用于控制面板的「启动器状态」「重启启动器」。文件放在宿主主目录，VM 通过 `/Volumes/My Shared Files/Home/.claude-panel-launcher.json` 读取；不要提交到仓库。不配置时默认 `["claude"]`。

- VM 用户对 `~/.claude` 有读写权限；如果 `settings.json` 被错误地改成 root 所有，会导致 CLI 读取失败。
- 建议启用 Parallels 共享文件夹：宿主主目录映射到 VM 的 `/Volumes/My Shared Files/Home`。默认的项目选择和 Android 文件页都依赖这个映射；不用共享目录时需要手动填写 VM 内路径。
- 建议 VM 至少 4 vCPU、8 GB 内存和足够的磁盘空间（具体取决于 Claude Code 和项目大小）。

### 4. 桥接服务（Android 需要）

- 宿主机 Python **3.11+**。
- `bridge/requirements.txt` 中的 FastAPI / Uvicorn 能正常安装。
- 生成 token 并保持 `0600`：

```bash
mkdir -p ~/.claude-panel-bridge
openssl rand -hex 32 > ~/.claude-panel-bridge/token
chmod 600 ~/.claude-panel-bridge/token
```

- 生成 TLS 自签名证书；证书 SAN 必须包含手机实际访问的地址（局域网 IP 和/或 frp 域名/IP）：

```bash
LAN_IP=192.168.1.100 FRP_HOST=your.frp.host ./bridge/make-cert.sh
```

- 防火墙允许 `18787/tcp`（局域网）或对应的 frp 端口。
- 如果使用 LaunchAgent，按 `bridge/launchd/com.example.claude-bridge.plist` 修改用户名、路径和 label 后再加载。

### 5. Android（手机端）

- Android 8.0+（API 26）。
- 从 Release 安装 debug APK，或自行构建：
  - JDK 17
  - Android SDK 35 / build-tools 35
  - Gradle 8.9（或兼容版本）
- 把桥接证书放到 `android/app/src/main/res/raw/bridge_cert.pem`，重新构建后 App 才能信任你的 bridge。
- 手机与 Mac 在同一局域网，或能访问 frp 的 `19966` 端口。
- 在 App 设置中填写 bridge 地址和 token；token 不放进 URL。

### 6. 端口与路径

| 项目 | 默认值 | 说明 |
|---|---|---|
| bridge | `0.0.0.0:18787` | Android 的 HTTPS/WebSocket 入口 |
| frp 远端 | `19966/tcp` | 可选，映射到本机 `18787` |
| frps 控制端口 | `7000/tcp` | 可选，frp 服务端 |
| VM transcript | `~/.claude/projects/*.jsonl` | 会话库/时间线的数据源 |
| 共享目录 | `/Volumes/My Shared Files/Home` | 宿主主目录在 VM 中的映射 |
| bridge token | `~/.claude-panel-bridge/token` | 权限 0600 |
| TLS 证书 | `bridge/tls/bridge-cert.pem` | 私钥留在 `bridge/tls/`，不要提交 |
| Android 信任证书 | `android/app/src/main/res/raw/bridge_cert.pem` | 需要与 bridge 证书一致 |

### 7. 部署前检查清单

```bash
# 1. Parallels VM 正在运行
prlctl list -a

# 2. VM 内 Claude Code
#    在 VM 里执行：
claude --version
ls ~/.claude/projects

# 3. 宿主机能进入 VM
prlctl exec macOS /usr/bin/whoami

# 4. bridge 健康检查（部署 bridge 后）
curl -k https://<MAC_LAN_IP>:18787/api/health

# 5. token 存在且权限正确
test -s ~/.claude-panel-bridge/token && stat -f '%Sp %N' ~/.claude-panel-bridge/token

# 6. 证书 SAN 包含手机访问地址
openssl x509 -in bridge/tls/bridge-cert.pem -noout -ext subjectAltName

# 7. 可选：Android 设备已连接
adb devices
```

### 8. 环境限制

- 本项目使用 Parallels 的 `prlctl`，**不支持** VMware/VirtualBox/远程 Linux VM 直接替换。
- macOS DMG 只包含 arm64 构建；Intel 机器需要从源码编译。
- macOS App 是 ad-hoc 签名、未公证；Android APK 是 debug 签名。
- Claude Code、Claude 订阅、Parallels Desktop 和 Claude Code 启动器不随仓库分发，需要自行准备。
- 账号隔离的前提是只使用你有权使用的账号，并遵守 Anthropic 的服务条款。

## 快速开始

### 1. 桥接服务

```bash
cd bridge
python3 -m venv .venv
.venv/bin/pip install -r requirements.txt
mkdir -p ~/.claude-panel-bridge
openssl rand -hex 32 > ~/.claude-panel-bridge/token
chmod 600 ~/.claude-panel-bridge/token
# 生成 LAN / frp 使用的自签名证书
LAN_IP=192.168.1.100 FRP_HOST=your.frp.host ./make-cert.sh
./run.sh --host 0.0.0.0 --port 18787
```

桥接服务默认监听 `:18787`，用 `~/.claude-panel-bridge/token` 做 API/WebSocket 鉴权，TLS 证书放在 `bridge/tls/`。

### 2. macOS 面板

```bash
./build.sh
```

构建并组装 `~/Desktop/Claude 面板.app`。应用默认连接名为 `macOS` 的 Parallels VM，使用 UID 501 的 VM 用户；如果你的环境不同，设置 `CLAUDE_PANEL_VM_UID`、`CLAUDE_PANEL_VM_USER`，以及 Swift 助手的 `CLAUDE_PANEL_GUEST_HOME` / Python 助手的 `CLAUDE_PANEL_HOME`。设置 `APP=/path/to/app` 可以改变输出位置。

### 3. Android

从 [GitHub Releases](https://github.com/leslie89757/claude-panel/releases/latest) 下载预览 APK，或从源码构建：

1. 把你的桥接证书放到 `android/app/src/main/res/raw/bridge_cert.pem`。
2. 在 App 设置里填写桥接地址和 token（默认示例：`https://192.168.1.100:18787`）。
3. 构建：

```bash
cd android
JAVA_HOME=/path/to/jdk17 ANDROID_HOME=/path/to/android-sdk zsh ./build.sh
```

APK 输出：`android/app/build/outputs/apk/debug/app-debug.apk`。Release 里的 APK 是 debug 预览包；正式发布请自己签名。

Android 包名仍是 `local.guzq.claudepanel`，这是作者的应用 ID；如果要发布自己的版本，请修改 `applicationId` 和 `namespace`。

## 配置说明

- Android 默认值里的 `/Users/YOUR_USER` 是 Mac 主目录占位符。可以在 App 里设置工作目录，或修改 `BridgeSettings.kt`。
- macOS 应用和 VM 助手使用当前用户的 home；VM 助手默认从 UID 501 解析 guest home。必要时用 `CLAUDE_PANEL_HOME`（Python）和 `CLAUDE_PANEL_GUEST_HOME`（Swift 终端助手）覆盖。
- 桥接服务只允许 guest home 和 `/Volumes/My Shared Files` 下的路径；暴露到网络前请检查 `ALLOWED_CWD_ROOTS` / `FILE_ROOTS`。
- `frp` 是可选项。通过公网隧道暴露时，请使用 TLS、强 token，并尽量限制访问来源。

## 安全

- 不要提交 `bridge/tls/`（私钥）、`bridge/.venv/`、`android/local.properties`、构建产物或 token。
- 桥接 token 一旦暴露，立即轮换。
- 桥接服务可以在 VM 中执行 Claude Code 命令；把 token 和网络入口当作高权限凭据。
- 账号隔离能降低运行风险，但不能替代遵守 Anthropic 的服务条款。

## Star 历史

<a href="https://star-history.com/#leslie89757/claude-panel&Date">
  <img src="https://api.star-history.com/svg?repos=leslie89757/claude-panel&type=Date" alt="Star History Chart" width="640">
</a>

## 许可证

MIT，详见 [LICENSE](LICENSE)。

本项目与 Anthropic 没有隶属关系。
