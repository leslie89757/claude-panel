# Claude Panel Android

Claude 面板的 Android 远程客户端：原生 Compose 界面 + WebView/xterm.js 终端，通过 Mac 上的
`claude-bridge` 连接 Parallels VM 里的 Claude Code。

## 构建

本机使用预编译 JDK/Gradle（Homebrew 没有 JDK 17 bottle）：

```bash
JAVA_HOME=/path/to/jdk17 \
ANDROID_HOME=/path/to/Android/sdk \
/path/to/gradle --no-daemon assembleDebug
```

APK 输出：`app/build/outputs/apk/debug/app-debug.apk`

也可以直接运行：

```bash
./build.sh
```

## 首次使用

1. Mac 上启动 `bridge/run.sh --host 0.0.0.0 --port 18787`
2. 在 App 的「设置」里填：
   - 局域网地址：`https://192.168.1.100:18787`
   - 外网地址（frp 配置完成后）：`https://YOUR_FRP_HOST:19966`
   - Token：`~/.claude-panel-bridge/token`
3. 保存后会拉取项目与会话；「工作区」里可以新开/继续/恢复会话，「会话」里可以按项目筛选。

## 安装

手机开启开发者选项和 USB 调试，连接后：

```bash
~/Library/Android/sdk/platform-tools/adb devices
~/Library/Android/sdk/platform-tools/adb install -r app/build/outputs/apk/debug/app-debug.apk
```

首次连接时手机上会弹出「允许 USB 调试」，需要手动确认。

## 安全

- `res/raw/bridge_cert.pem` 是 Mac 桥接服务的自签名证书，App 只信任这张证书。
- TLS 在 Mac 上终结，frp 只做 TCP 隧道；Token 通过 WebSocket 首包发送，不放 URL。
- 证书重新生成后需要同步替换到 `res/raw/bridge_cert.pem` 并重新构建。

## 当前范围

已实现：Bridge 设置、项目/会话列表、新会话/继续/恢复、原生对话视图（用户/Claude 气泡、Markdown 与代码块、工具调用摘要、运行状态、流式发送、发送中途可停止、会话输入框附件上传）。新会话可以用 xterm.js 终端启动唯一 CLI；已有会话只显示对话和文件，输入会写入电脑端共享 PTY，不再从手机新起 CLI。

「文件」页支持本机 ↔ 远程 Mac 双向传输：本机默认使用 App 专属目录；也可以授予「所有文件访问权限」直接浏览手机存储（含系统 Download，并提供 Download/Documents/DCIM/Pictures 快捷入口），或用 SAF 授权任意子文件夹；远程直接浏览 Mac 主目录，并显示对应的 VM 路径（可复制），最近会话目录可一键跳转。上传时弹出目录选择器，分「项目目录」（默认，带最近项目快捷入口）和「系统目录」两个 Tab，都可上一级/主目录/进入子目录；下载到当前本机目录。上传/下载带进度、同名冲突确认。

原生对话可以直接输入并发送到当前会话：如果电脑端面板已打开该会话，输入会写入同一个共享 PTY；如果没有共享终端，会提示只读，不会偷偷启动第二个进程。附件按钮选完文件后会弹出远程目录选择器，默认停在当前会话的项目目录，可「上一级 / 主目录」或进入子目录，确认后上传并把 VM 路径插入输入框。

**会话打开与标题**

- 点会话 = 查看：不启动进程；如果该会话正在别处运行（VSCode/CLI），对话页每 4 秒拉取最新 transcript，只读展示。
- 已有会话不再从手机启动终端；只有“新会话”会启动唯一 CLI。电脑端打开同一会话时，手机输入通过共享 PTY 写入。
- 会话标题与 Mac 侧栏一致：桥接读取 Mac 面板的 `aliases.json` 和 `forks.json`，别名优先，其次分叉标题（如「分叉 · 09:51」），再次 transcript 首条消息；运行中会话还会显示来源，如「运行中 · VSCode」。
- 「恢复指定会话」「继续最近」在会话列表能找到时改为打开会话页；已有会话不会新起终端。

后续：多选队列、节点分叉、全文搜索、控制面板、推送/通知、多标签页。
