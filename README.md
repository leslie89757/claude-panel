<div align="center">

# Claude Panel Mobile

**在手机上远程访问你的 Claude Code 工作区：会话、对话、终端、文件。**

[![GitHub stars](https://img.shields.io/github/stars/leslie89757/claude-panel?style=social)](https://github.com/leslie89757/claude-panel/stargazers)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)
[![Release](https://img.shields.io/github/v/release/leslie89757/claude-panel?display_name=tag&label=release)](https://github.com/leslie89757/claude-panel/releases)
[![Android](https://img.shields.io/badge/Android-8.0%2B-3DDC84?logo=android&logoColor=white)](https://github.com/leslie89757/claude-panel)

<img src="docs/screenshots/android-chat.png" width="34%" alt="Android 会话页">
<img src="docs/screenshots/android-settings.png" width="34%" alt="Android Bridge 设置">

</div>

Claude Panel Mobile 是一个 Android 远程客户端：手机通过 `claude-bridge` 连接到你自己的 Claude Code 工作环境，在手机上查看会话、继续对话、上传和下载文件；新建会话时可以在手机终端启动 CLI。

**本仓库只包含 Android 客户端和 bridge；macOS 桌面面板不在公开范围内。**

## 能力

- **项目 / 会话**：按项目筛选会话，查看标题、消息数、模型、分支和运行状态。
- **对话**：Markdown、代码块、工具调用摘要、流式回复、输入和停止；写回同一份 transcript。
- **终端（仅新建会话）**：新建会话时可用真实 Claude Code TUI（WebView + xterm.js）启动唯一 CLI；已有会话不再从手机启动新 CLI。
- **文件**：本机 ↔ 远程 Mac 双向浏览、上传、下载；目录选择器、进度、同名冲突确认。
- **附件**：对话里粘贴/选择图片或文件，上传后把远程路径插入消息。
- **远程访问**：局域网 HTTPS，或通过 `frp` 从外网访问；TLS + token 鉴权。
- **和电脑端协同**：已有会话在桌面面板运行时，手机对话输入会写入同一个共享 PTY；没有共享终端时只读，不新建进程。

## 和电脑端协同

手机端的定位是“远程界面”，不是第二个 Claude 运行时：

- **新建会话**：手机可以使用终端启动 CLI，这是手机端唯一会主动创建 CLI 的场景。
- **已有会话（桌面面板已打开）**：手机只显示对话、文件和输入框；发送消息时，bridge 把文本写入桌面端同一个 PTY，CLI 进程仍然只有一个。
- **已有会话（没有共享终端）**：手机保持只读并提示“未在共享终端中运行”，不会偷偷启动第二个 `--resume` 进程。
- **桌面端 attach 手机新建的会话**：共享 PTY 以 session id 为键；桌面面板 resume 同一会话时会 attach 到已存在的 CLI，而不是再起一个。
- **分叉 / 从某条消息分叉**：分叉会先分配新的 session id 并注册共享 PTY，手机打开新分叉后可直接继续对话。
- **同一份数据**：两端共用同一份 `~/.claude/projects` transcript；手机对话页通过 transcript 渲染，共享 PTY 负责接收输入。

共享 PTY 的 socket 只存在于 Mac/VM 本机，按 session id 隔离，权限为当前用户；不会暴露到网络。

## 文件管理与 Mac ↔ 手机互传

<img src="docs/file-transfer.svg" width="100%" alt="文件管理与 Mac 手机互传机制">

### 本机文件管理

- 默认使用 App 专属目录，不需要额外权限。
- 可以授予 SAF 子树，只开放一个指定文件夹。
- 也可以授予“所有文件访问权限”，直接浏览手机存储，并提供 **Download / Documents / DCIM / Pictures** 快捷入口。
- 支持最近目录和面包屑导航，进入子目录、返回上级都不需要重新选路径。

### 远程 Mac 文件管理

- 文件页直接浏览 Mac 主目录，并显示对应的 **VM 路径**，可复制给 Claude 使用。
- 远程路径会按“项目目录 / 系统目录”两个 Tab 组织；项目目录默认带最近项目，系统目录用于浏览主目录下的其他位置。
- 最近会话目录可以一键跳转；上传、下载、建目录都走同一套目录选择器。
- 手机不会挂载 VM 文件系统，也不会执行任意 shell；所有远程文件操作都由 bridge 做路径校验后代为读写。

### 上传：手机 → Mac

1. 在“文件”页选择本机文件（或从其他 App 分享/选择）。
2. 弹出远程目录选择器：选择项目目录或系统目录，支持上一级、主目录、进入子目录。
3. 上传时显示进度；同名文件会先弹出覆盖确认，不会静默覆盖。
4. bridge 收到文件后先写入临时文件，`fsync` 后原子 `rename` 到目标路径；单文件上限 **512 MB**。
5. 上传完成后远程列表刷新，文件可以直接在 Claude 会话里引用。

### 下载：Mac → 手机

- 在远程文件列表选择文件 → 选择本机目标目录（App 目录、SAF 子目录或获授权的手机目录）→ 下载并显示进度。
- 适合同步 Claude 生成的文档、图片、代码和产物到手机。

### 附件：对话里的文件

- 在对话输入框点附件，选择本机图片/文件。
- App 会先弹出远程目录选择器，默认停在当前会话的项目目录。
- 上传完成后，把对应的 **VM 路径** 插入消息，Claude 可以直接读取。
- 附件和文件页共用同一套远程目录选择与冲突处理逻辑。

### 机制与安全

| 环节 | 机制 |
|---|---|
| 列表 | `GET /api/files?path=...`，返回文件、目录、大小、mtime 和 VM 路径 |
| 下载 | `GET /api/files/download?path=...`，流式返回文件 |
| 上传 | `POST /api/files/upload`，流式写入，临时文件 + `fsync` + 原子替换 |
| 路径校验 | 只允许 bridge 配置的根目录；`realpath` 阻止跳出根目录和符号链接逃逸 |
| 文件名 | 只取 basename，拒绝 `.`、`..`、空名和非法字符 |
| 大小限制 | 单文件 512 MB；超过返回 413 |
| 冲突 | 目标已存在且未确认覆盖时返回 409 |
| 鉴权 | TLS + token；token 不放 URL，WebSocket 首包认证 |
| 路径映射 | Mac 主目录 ⇄ `/Volumes/My Shared Files/Home`，两端显示同一份文件 |

**体验重点：** 手机上同时看到“本机”和“远程 Mac”两侧；上传/下载有进度、冲突有确认、远程路径可复制；附件自动落到当前项目目录，不需要手动拼路径。

## 截图

<p align="center">
  <img src="docs/screenshots/android-chat.png" width="34%" alt="Android 会话页">
  <img src="docs/screenshots/android-settings.png" width="34%" alt="Android Bridge 设置">
</p>

<sub>截图来自干净的 demo 安装和合成的 demo transcript。</sub>

## 下载

- **[Android APK](https://github.com/leslie89757/claude-panel/releases/latest)** — Android 8.0+，debug 签名预览包。
- 从源码构建：见下方“Android 构建”。

## 快速开始

### 1. 启动 bridge

```bash
cd bridge
python3 -m venv .venv
.venv/bin/pip install -r requirements.txt
mkdir -p ~/.claude-panel-bridge
openssl rand -hex 32 > ~/.claude-panel-bridge/token
chmod 600 ~/.claude-panel-bridge/token
./make-cert.sh          # 生成 TLS 证书
./run.sh --host 0.0.0.0 --port 18787
```

bridge 需要一个已登录的 Claude Code 运行环境；具体路径和启动器按你的环境配置。

### 2. 准备证书

`bridge/make-cert.sh` 会生成 `bridge/tls/bridge-cert.pem`。把这张证书复制到：

```text
android/app/src/main/res/raw/bridge_cert.pem
```

然后重新构建 Android App，App 才会信任你的 bridge。

### 3. Android 构建

```bash
cd android
JAVA_HOME=/path/to/jdk17 ANDROID_HOME=/path/to/android-sdk zsh ./build.sh
```

APK 输出：`android/app/build/outputs/apk/debug/app-debug.apk`

也可以直接安装 Releases 里的 APK；如果要连接自己的 bridge，建议用源码重新构建并替换证书。

### 4. 连接

在 App 的“设置”里填写：

- **Bridge 地址**：`https://<MAC_IP>:18787`
- **Token**：`~/.claude-panel-bridge/token` 的内容
- **默认工作目录**：你的 Mac/VM 路径
- 保存并测试连接，然后到“会话”或“工作区”开始使用

外网访问可以把 `18787` 通过 `frp` 映射到公网端口（例如 `19966`），然后填写 `https://<FRP_HOST>:19966`。

## 组件

| 路径 | 说明 |
|---|---|
| `android/` | Android 客户端（Kotlin + Compose，WebView 中的 xterm.js） |
| `bridge/` | FastAPI/WebSocket bridge，连接手机与 Claude Code 环境 |
| `docs/screenshots/` | Android 界面截图 |

## 安全

- 不要提交 `bridge/tls/`、`bridge/.venv/`、`android/local.properties`、构建产物或 token。
- bridge 会执行 Claude Code 命令；token 和网络入口按高权限凭据管理。
- 公网暴露时使用 TLS、强 token，并尽量限制访问来源。
- 证书更换后必须同步替换 Android 的 `res/raw/bridge_cert.pem` 并重新构建。

## 许可证

MIT，详见 [LICENSE](LICENSE)。
