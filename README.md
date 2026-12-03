<div align="center">

# Claude Panel Mobile

**在手机上远程访问你的 Claude Code 工作区：会话、对话、终端、文件。**

[![GitHub stars](https://img.shields.io/github/stars/leslie89757/claude-panel-mobile?style=social)](https://github.com/leslie89757/claude-panel-mobile/stargazers)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)
[![Release](https://img.shields.io/github/v/release/leslie89757/claude-panel-mobile?display_name=tag&label=release)](https://github.com/leslie89757/claude-panel-mobile/releases)
[![Android](https://img.shields.io/badge/Android-8.0%2B-3DDC84?logo=android&logoColor=white)](https://github.com/leslie89757/claude-panel-mobile)

<img src="docs/screenshots/android-chat.png" width="34%" alt="Android 会话页">
<img src="docs/screenshots/android-settings.png" width="34%" alt="Android Bridge 设置">

</div>

Claude Panel Mobile 是一个 Android 远程客户端：手机通过 `claude-bridge` 连接到你自己的 Claude Code 工作环境，在手机上查看会话、继续对话、打开终端、上传和下载文件。

**本仓库只包含 Android 客户端和 bridge；macOS 桌面面板不在公开范围内。**

## 能力

- **项目 / 会话**：按项目筛选会话，查看标题、消息数、模型、分支和运行状态。
- **对话**：Markdown、代码块、工具调用摘要、流式回复、输入和停止；写回同一份 transcript。
- **终端**：真实 Claude Code TUI（WebView + xterm.js），带 PgUp/PgDn/Esc/Tab/Ctrl+C 快捷键栏。
- **文件**：本机 ↔ 远程 Mac 双向浏览、上传、下载；目录选择器、进度、同名冲突确认。
- **附件**：对话里粘贴/选择图片或文件，上传后把远程路径插入消息。
- **远程访问**：局域网 HTTPS，或通过 `frp` 从外网访问；TLS + token 鉴权。
- **安全查看**：打开会话默认只读，不会启动新进程；切到终端接管 active 会话时需要确认。

## 截图

<p align="center">
  <img src="docs/screenshots/android-chat.png" width="34%" alt="Android 会话页">
  <img src="docs/screenshots/android-settings.png" width="34%" alt="Android Bridge 设置">
</p>

<sub>截图来自干净的 demo 安装和合成的 demo transcript。</sub>

## 下载

- **[Android APK](https://github.com/leslie89757/claude-panel-mobile/releases/latest)** — Android 8.0+，debug 签名预览包。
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
