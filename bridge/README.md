# Claude Bridge

Mac 宿主上的桥接服务：把 Android App / Web 客户端连接到 Parallels macOS VM 里的
Claude Code。手机不直接访问 VM 的内网地址，而是访问 Mac 上的 HTTPS 端口。

## 组成

- `server.py` — FastAPI HTTP API + 终端/原生对话 WebSocket
- `vm_query.py` — VM 查询脚本（项目、会话、时间线、分叉、删除）
- `vm_pty_helper.py` — 复用 VM 内 PTY 助手，启动 Claude Code CLI
- `vm_chat_helper.py` — 原生对话助手：运行 `claude -p --resume`，支持按进程组取消
- `make-cert.sh` — 生成自签名证书，SAN 覆盖 `<FRP_HOST>`、`<MAC_LAN_IP>`、`127.0.0.1`

## 启动

```bash
cd bridge
./make-cert.sh          # 首次生成 TLS 证书
./run.sh --host 0.0.0.0 --port 18787
```

Token 自动生成在 `~/.claude-panel-bridge/token`（0600），可以用：

```bash
./run.sh --print-token
```

查看。

## 启动器配置（可选）

默认在 VM 内直接运行 `claude`。如果使用自定义启动器/代理包装器，在 Mac 宿主主目录创建 `~/.claude-panel-launcher.json`：

```json
{
  "command": ["/path/to/launcher", "run", "claude"],
  "status_command": ["/path/to/launcher", "status"],
  "restart_command": ["/path/to/launcher", "restart", "--force"]
}
```

`command` 是启动 Claude Code 的基础命令，会追加 `--dangerously-skip-permissions`、`--resume` 等参数；`status_command` / `restart_command` 可选。不配置时默认 `["claude"]`。

局域网地址：`https://<MAC_LAN_IP>:18787`  
外网（frp 配置完成后）：`https://<FRP_HOST>:19966`

## API

除 `/api/health` 外都需要 `Authorization: Bearer <token>`：

- `GET /api/health`
- `GET /api/capabilities`
- `GET /api/projects`
- `GET /api/sessions?project=<vm-path>` — 合并 Mac 面板的 `aliases.json`、`forks.json`，返回 `display_title`
- `GET /api/timeline?file=<vm-path>`
- `GET /api/search?q=<text>`
- `POST /api/fork` — `{ "file": "...", "node_uuid": "..." }`
- `POST /api/session/delete` — `{ "file": "..." }`
- `GET /api/files?path=$HOME` — 列出 Mac 主目录（映射到 VM 共享目录）
- `GET /api/files/download?path=$HOME/...` — 下载文件
- `POST /api/files/upload?dir=$HOME/...&name=...&overwrite=false` — 原始字节上传，目录不存在会自动创建
- `WS /ws/terminal?mode=new&cwd=...&rows=24&cols=80` — 仅允许手机新建会话时启动 CLI
- `WS /ws/chat?file=<transcript>&cwd=<vm-path>&skip=true`

WebSocket 建立后必须先发送一条文本认证消息：

```json
{"type":"auth","token":"..."}
```

之后：

- 二进制消息 = 用户输入字节
- 文本消息 = `{"type":"resize","rows":24,"cols":80}` 或 `{"type":"close"}`
- 服务端二进制消息 = 终端原始输出
- 服务端文本消息 = `{"type":"exit",...}` / `{"type":"error",...}`

已有会话不再允许从手机启动终端。手机对话页的输入通过共享 PTY 写入电脑端已运行的 CLI；没有共享终端时返回只读错误，不会启动第二个进程。

### 原生对话 `/ws/chat`

认证后服务端先发 `{"type":"ready"}`。客户端发送：

```json
{"type":"prompt","text":"..."}
{"type":"cancel"}
```

服务端事件：

- `start` — `session_id`、`model`
- `delta` — 增量文本
- `assistant_text` — 无增量时的完整文本
- `tool` — `name`、`summary`
- `result` — `is_error`、`result`
- `turn_end` — 本轮结束
- `cancelled` — 已取消
- `error` — 错误信息

每轮通过 VM 内配置的 Claude Code 启动器（默认 `claude`）执行：`claude -p ... --resume <id> --output-format stream-json`；
客户端断开或发送 `cancel` 时，`vm_chat_helper.py` 会杀掉整个进程组，避免残留任务。

## 安全

- Token 不放进 URL；WebSocket 使用首包认证，避免出现在访问日志里。
- 只允许 `cwd` 位于 `$HOME` 或 `/Volumes/My Shared Files` 下。
- 手机端只通过 `new` 启动 CLI；已有会话 attach 共享 PTY，没有任意 shell 接口。
- 文件 API 只允许 `$HOME`（Mac 主目录，对应 VM 的 `/Volumes/My Shared Files/Home`）；`realpath` 校验阻止 `..` 和跳出根目录的符号链接；上传文件名会取 basename，单文件上限 512 MB。
- TLS 证书由 App 固定信任；frp 只负责 TCP 隧道，TLS 在 Mac 上终结。

## frp

在现有 `frpc.toml` 增加：

```toml
[[proxies]]
name = "claude-bridge"
type = "tcp"
localIP = "127.0.0.1"
localPort = 18787
remotePort = 19966
```

并在阿里云 `/etc/frp/frps.toml` 的 `allowPorts` 增加 `{ single = 19966 }`，重启 frps。
