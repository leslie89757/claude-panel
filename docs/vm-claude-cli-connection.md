# 连接虚拟机 Claude CLI 的原理

> 适用代码：`claude-panel`（macOS 面板 + `bridge/` + Android）。最后更新：2026-12。

## 1. 一句话概括

宿主机不运行 Claude。所有 Claude Code CLI 都在 Parallels 的 macOS 虚拟机里运行；宿主机通过 `prlctl exec` 进入 VM 的用户会话，内联执行一个 Python PTY 助手，把 VM 里配置的 Claude 启动器（默认 `claude`）终端原样接到宿主机。读取会话数据走另一条只读的 `vm_query.py` 通道。电脑面板和手机通过 VM 内同一个 Unix socket 共享同一个 PTY，保证同一会话只有一个 CLI 进程。

## 2. 拓扑

```mermaid
flowchart LR
    subgraph HOST["宿主机 macOS"]
        PANEL["Claude 面板.app<br/>SwiftUI + SwiftTerm"]
        BRIDGE["claude-bridge<br/>FastAPI :18787 TLS"]
        PHONE["Android 客户端"]
    end

    subgraph VM["Parallels macOS VM"]
        PRL["prlctl exec"]
        H["Python PTY helper<br/>launchctl asuser <uid> / su <user>"]
        SOCK["Unix socket<br/>/tmp/claude-panel-pty-<uid>-*.sock"]
        CLI["配置的 Claude 启动器<br/>（真正的 CLI 进程）"]
        Q["vm_query.py<br/>只读查询"]
        DATA["~/.claude/projects<br/>transcripts / sessions"]
    end

    PANEL -- "启动 / 输入 / resize" --> PRL
    PRL --> H
    H -- "ptx.fork + exec" --> CLI
    H <-- "帧协议 / 终端字节" --> SOCK
    PHONE -- "HTTPS / WSS + token" --> BRIDGE
    BRIDGE -- "prlctl exec" --> H
    BRIDGE -- "只读查询" --> Q
    PANEL -- "只读查询" --> Q
    Q --> DATA
    CLI --> DATA
```

关键点：

- **CLI 不在宿主机**，宿主机只负责显示终端和处理输入。
- **`prlctl exec` 是唯一的入口**，不通过 SSH，也不在 VM 里安装守护进程。
- **PTY 是核心**：Claude Code 是全屏 TUI，必须有真正的伪终端才能正常工作。
- **共享 socket 在 VM 内**，多个界面（面板、手机）连接同一个 socket，背后只有一个 `claude` 进程。

## 3. 为什么用 PTY，而不是普通子进程

Claude Code 是交互式全屏 TUI，依赖：

- `isatty()` 为真；
- 终端行列数（SIGWINCH）；
- 光标、颜色、清屏、备用屏幕等 ANSI 序列；
- 权限确认、`/` 命令、`Esc` 中断等键盘交互。

普通 `subprocess.Popen` 拿不到这些能力，CLI 会退化成非交互模式或直接报错。所以助手在 VM 里使用 `pty.fork()`，让 CLI 以为自己运行在一个正常的终端里。

## 4. 启动一条 CLI 的完整链路

### 4.1 宿主机侧的命令

面板（`VMTerminalSession.start`）和 bridge 的 `/ws/terminal` 最终都执行同一条命令：

```text
/usr/local/bin/prlctl exec macOS \
  /bin/launchctl asuser <uid> \
  /usr/bin/su <user> -c \
  "/usr/bin/python3 -c 'exec(__import__(\"base64\").b64decode(__import__(\"sys\").argv[1]))' \
     <helper_b64> <config_b64>"
```

逐层解释：

| 层 | 作用 |
| --- | --- |
| `prlctl exec macOS` | 在 Parallels 虚拟机里执行命令 |
| `launchctl asuser <uid>` | 进入 VM 用户的 GUI 登录会话，拿到正确的 keychain、环境和服务上下文 |
| `su <user> -c` | 以普通用户运行，而不是 root |
| `python3 -c exec(b64decode(...))` | 把内联的 Python 助手从 base64 解出来执行，不在 VM 落盘 |
| `helper_b64` | `vm_pty_helper.py` 的 base64 |
| `config_b64` | 本次启动配置的 base64 JSON |

`/usr/local/bin/prlctl` 是 Parallels Desktop 自带的 CLI。宿主机上的面板和 bridge 都是它的直接调用方，不要求 VM 开启 SSH。

### 4.2 配置 JSON

```json
{
  "cmd": ["<launcher>", "run", "claude", "--dangerously-skip-permissions", "--session-id", "UUID"],
  "cwd": "/Users/<user>",
  "rows": 40,
  "cols": 120,
  "env": {
    "HOME": "/Users/<user>",
    "USER": "<user>",
    "PATH": "/Users/<user>/.local/bin:/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin",
    "TERM": "xterm-256color",
    "COLORTERM": "truecolor",
    "LANG": "en_US.UTF-8",
    "LC_ALL": "en_US.UTF-8",
    "DISABLE_AUTOUPDATER": "1"
  },
  "broker_key": "UUID",
  "attach_only": false
}
```

- `cmd` 由面板或 bridge 生成，常见形态：
  - 新建：`claude [--dangerously-skip-permissions] --session-id <UUID>`（或配置的启动器）
  - 恢复：`claude ... --resume <session-id>`（或配置的启动器）
  - 继续最近：面板先查出该目录最新的真实 session id，再用 `--resume <id>`（不再直接依赖 `--continue` 的隐式 id）
  - 分叉：`--resume <父 id> --fork-session --session-id <新 UUID>`
- `broker_key` 决定共享 socket 的键；没有它时助手走旧版“直连 PTY”模式。
- `attach_only` 用于“只附着，不允许自己新建 CLI”：socket 不存在时直接退出码 2。

### 4.3 VM 里的助手做了什么

`vm_pty_helper.py` 的核心流程：

1. 从 `argv[2]` 解出配置；
2. 计算 socket 路径：
   ```
   /tmp/claude-panel-pty-<uid>-<sha256(broker_key)[:24]>.sock
   ```
   用户 UID 和用户名可通过环境变量配置；
3. 先尝试连接 socket：
   - 连上 → 作为 **client**，把 stdin 帧转发给 owner，把 owner 广播的终端字节写到 stdout；
   - 连不上且是 `send_text` → 退出码 3（“共享终端未运行”）；
   - 连不上且 `attach_only` → 退出码 2；
   - 否则 → 作为 **owner**：bind + listen，`pty.fork()`，`chdir(cwd)`，`execvpe(cmd)`；
4. owner 负责：
   - 从自己的 stdin 读宿主机帧；
   - 从所有 client 读帧；
   - 把输入写到 PTY master；
   - 把 PTY master 的输出广播给 owner stdout 和所有 client；
   - owner 退出或所有客户端断开后，`SIGHUP` 子进程、回收、删除 socket。

这样宿主机的 `prlctl exec` 进程活多久，CLI 就活多久；面板关闭它的管道，owner 会按协议结束 CLI。

## 5. 终端帧协议

宿主机 → VM（stdin）：

| 类型 | 值 | 负载 |
| --- | --- | --- |
| 数据 | `0x01` | 原始键盘/粘贴字节 |
| 调整大小 | `0x02` | `rows` u16 + `cols` u16（大端） |
| 分离 | `0x03` | 无 |

VM → 宿主机：

- owner 的 stdout 直接输出**原始终端字节**（不额外包帧）；
- bridge 把它原样转成 WebSocket 二进制帧给手机；
- 面板把它喂给 SwiftTerm。

resize 会同时 `ioctl(TIOCSWINSZ)` 并给 CLI 发 `SIGWINCH`，保证 TUI 重排。

## 6. 共享 PTY：同一会话只有一个 CLI

### 6.1 socket 键的取值

| 场景 | `broker_key` | 说明 |
| --- | --- | --- |
| 面板新建 | 新 UUID | 同时作为 `--session-id`，transcript 文件名就是它 |
| 面板恢复 | session id | 手机按 transcript 的 session id 就能找到同一个 socket |
| 面板继续最近 | 最新真实 session id | 先查 `~/.claude/projects`，再 `--resume <id>` |
| 面板分叉 | 新 UUID | `--fork-session --session-id <新 id>`，分叉会话也能被手机协同 |
| bridge 新建 | bridge 生成的 UUID | 手机端唯一会主动创建 CLI 的场景 |
| bridge 恢复（旧路径） | session id | 若会话已 active，`attach_only=true`，只附着不新建 |
| bridge 继续（旧路径） | `continue:<cwd>` | 目前 `/ws/terminal` 只允许 `mode=new`，该路径不可达 |

### 6.2 谁当 owner

```mermaid
sequenceDiagram
    participant P as 面板
    participant B as bridge/手机
    participant S as VM socket
    participant C as claude

    P->>S: 尝试 connect（新建会话）
    S-->>P: 不存在
    P->>S: bind + listen，成为 owner
    P->>C: pty.fork + exec claude（或配置的启动器）
    Note over P,C: 面板显示 TUI

    B->>S: 同一 session id connect
    S-->>B: 成功，成为 client
    B->>S: 0x01 + 文本
    S->>C: 写入 PTY master
    C-->>S: 终端输出
    S-->>P: 广播原始字节
    S-->>B: 广播原始字节
```

- **owner**：真正持有 PTY 和 CLI 的那个连接。
- **client**：后到的面板或手机，只转发输入、接收广播。
- 面板 `resume` 同一会话时，因为 socket 已存在，会自动变成 client，不会起第二个 `claude`。
- 手机只有在“新建会话”时才会成为 owner；打开已有会话时只发 `/ws/chat` 文本。

### 6.3 手机发消息如何进入同一个 CLI

bridge 的 `/ws/chat` 不启动新的 CLI，而是：

1. 从请求的 transcript 文件名取出 session id；
2. 调 `vm_query` 的 `active`，确认这个会话正在运行；
3. 执行一次 `send_text` 助手：
   ```json
   {
     "cmd": [],
     "cwd": "/Users/<user>",
     "broker_key": "<session id>",
     "send_text": "用户输入"
   }
   ```
4. 助手连接 socket，把文本包成：
   ```
   ESC[200~ <文本> ESC[201~ \r
   ```
   发给 owner。使用 bracketed paste 是为了让多行文本不被 CLI 当成多次回车。
5. bridge 立即返回 `start` / `result` / `turn_end`，真正的模型输出仍由 CLI 写入 transcript，手机通过 `timeline` 轮询渲染。

如果 socket 不存在，会返回：

- 会话在别处运行但没接入共享终端：`会话正在别处运行，且没有接入共享终端；请先在电脑端面板打开该会话。`
- 会话没在运行：`该会话未在共享终端中运行；请在电脑端面板打开它，或在手机上新建会话。`

## 7. 读取数据：`vm_query.py`

面板的资料库、会话列表、transcript、用量、文件、Git 状态等**只读**数据不走 PTY，而是走另一条轻量通道：

```text
/usr/local/bin/prlctl exec macOS /usr/bin/python3 - b64:<base64(JSON)>
```

- Python 程序从 stdin 读入（`vm_query.py` 被内联，不落 VM 磁盘）；
- `JSON` 形如 `{"op": "sessions", "args": ["/Users/<user>"]}`；
- 结果以 JSON 写到 stdout。

常用操作：

| op | 用途 |
| --- | --- |
| `projects` / `sessions` | 项目和会话列表 |
| `timeline` / `session_tail` | 会话消息、增量尾部 |
| `search` | 全文搜索 |
| `session_artifacts` / `artifact_read` | 产物预览 |
| `git_status` / `path_exists` | 工作区状态 |
| `delete_session` / `fork_session_at` | 面板管理操作 |
| `capabilities` | VM 能力探测 |

面板侧（`QueryService`）：

- 所有查询经过一个串行 gate，避免同时开太多 `prlctl` 进程；
- 遇到 `PrlJob_GetRetCode: Invalid argument` 这类 Parallels Tools 瞬时错误，会重试一次；
- 连续失败会提示“虚拟机工具通道无响应”，可点“修复连接”执行 `prlctl suspend/start` 重建通道（正在运行的终端会中断）。

bridge 侧（`_run_query`）使用同样的方式，只是把脚本通过 stdin 喂给 VM。

## 8. 手机端 bridge

`bridge/server.py` 是宿主机上的 FastAPI/uvicorn 服务：

- 监听 `0.0.0.0:18787`，TLS 自签名证书；
- 鉴权 token 存在 `~/.claude-panel-bridge/token`（0600），HTTP 用 `Authorization: Bearer`，WebSocket 首帧发 `{"type":"auth","token":...}`；
- LaunchAgent `com.example.claude-bridge` 负责常驻；
- 可选 frp：云端 19966 → 本机 18787，用于外网。

主要接口：

| 接口 | 作用 |
| --- | --- |
| `GET /api/projects` `/api/sessions` `/api/timeline` | 只读查询，走 `vm_query` |
| `GET /api/files` `/api/files/download` `POST /api/files/upload` | 手机 ↔ Mac/VM 文件传输 |
| `GET /api/health` | 连接检查 |
| `WS /ws/terminal` | 仅 `mode=new`，启动手机端新会话的 TUI |
| `WS /ws/chat` | 已有会话发消息；没有共享终端时只读提示 |

手机端的安全边界：

- `/ws/terminal` 在进入命令构建前就拒绝所有非 `new` 模式；
- `/ws/chat` 不创建 CLI，只向已有 socket 写文本；
- 文件接口做 realpath 校验和大小限制（512 MB）。

## 9. 关键容错与已知边界

### 9.1 SIGPIPE

面板曾经在“分叉后子进程先退出”时被 SIGPIPE 杀掉：宿主机还在往已经关闭的 stdin 管道写数据。现在 App 启动时执行：

```swift
signal(SIGPIPE, SIG_IGN)
```

写入失败会变成可捕获的 `EPIPE`，终端里显示错误，App 不再退出。

### 9.2 子进程快速退出

CLI 启动后如果立即退出（未登录、启动器异常、会话被占用等），面板会：

- 把退出码和 stderr 尾部显示在终端；
- 对 `not logged in` 提示去 VM 里启动 Claude Code 并执行 `/login`；
- 对 8 秒内异常退出提示检查启动器状态。

### 9.3 只附着，不抢进程

- `attach_only=true` 时，socket 不存在就直接退出码 2，避免“手机恢复会话”时起第二个 CLI；
- owner 竞争失败时，助手会重试一次并转为 client。

### 9.4 谁能和手机协同

- 会话必须先在**电脑端面板**打开/恢复，才会注册共享 PTY；
- 正在 VS Code 或其他独立终端里运行的会话没有共享 socket，手机只能看，不能发；
- 分叉和“继续最近”现在都会注册真实 session id，因此也能协同；
- 手机端工作区的“继续最近 / 恢复指定会话”只用于打开已有会话的对话视图；bridge 会拒绝任何非 `new` 的 `/ws/terminal` 启动，避免手机起第二个 CLI。

### 9.5 没有修改 VM 里的 Claude

- 不修改 `~/.claude` 配置、不改启动器、不装 VM 内 LaunchAgent；
- 助手脚本和查询脚本都是 base64 内联，通过 stdin/argv 传入；
- 唯一在 VM 留下的运行痕迹是 `/tmp` 下的 socket（0600，退出时删除）和 Claude 自己写的 transcript。

## 10. 代码索引

| 位置 | 内容 |
| --- | --- |
| `Sources/ClaudePanel/VMHelper.swift` | 构造 `prlctl exec + launchctl asuser + su` 参数、config JSON |
| `Sources/ClaudePanel/VMTerminalSession.swift` | 面板启动/停止 CLI、帧写入、SIGPIPE 后的退出处理 |
| `vm_pty_helper.py` | VM 内 PTY owner/client、帧协议、socket 生命周期 |
| `vm_query.py` | VM 内只读查询（sessions/timeline/files/artifacts…） |
| `Sources/ClaudePanel/QueryService.swift` | 宿主机查询调用、串行 gate、VM 通道修复 |
| `bridge/server.py` | 手机 HTTP/WS、`/ws/terminal` 限制、`/ws/chat` 共享写入 |
| `bridge/vm_pty_helper.py` | bridge 使用的同一份 PTY 助手 |
| `Sources/ClaudePanel/ClaudePanel.swift` | SIGPIPE 忽略、窗口可见性保护 |

## 11. 宿主机命令行：`claude-vm`

`bin/claude-vm` 是面板、bridge 之外的第三个宿主机调用方：把当前终端直接接到 VM 里的
配置的 VM 启动器（默认 `claude`），复用同一套 `prlctl exec` + `vm_pty_helper.py` 帧协议，不需要面板。

```bash
claude-vm                          # 新会话，cwd = VM 家目录
claude-vm --cwd /Users/<user>/work   # 在 VM 本机目录运行
claude-vm --map-host               # 把宿主 cwd 映射到 /Volumes/My Shared Files/Home
claude-vm --resume <session-id>    # 恢复/附着共享 PTY（面板、手机可协同）
claude-vm --no-share               # 不注册共享 socket
claude-vm --doctor                 # 端到端探测 VM 通道（echo 一次）
```

- `broker_key` 默认从 `--resume` / `--session-id` 推断；新建会话会自动生成 UUID 并作为
  `--session-id`，因此面板和手机能按 session id 附着到同一个 CLI。
- `--map-host` 把 `/Users/<user>/<path>` 映射为 `/Volumes/My Shared Files/Home/<path>`，并在
  VM 的 `~/.gitconfig` 里补 `safe.directory`。共享目录在 VM 内 uid 是 99，不补会触发 git 的
  dubious ownership。
- 安装：`ln -sf <repo>/bin/claude-vm ~/.local/bin/claude-vm`（`~/.local/bin` 已在 PATH）。
- 在 Orca 里接 Claude：**Settings → Agents → Claude Code → Command** 指向
  `~/.local/bin/claude-vm`，Arguments 填 `--map-host`。注意 Claude 跑在 VM 里，Orca 的
  hooks/状态/用量集成拿不到 VM 内事件。

## 12. 排查清单

| 现象 | 优先检查 |
| --- | --- |
| 面板里终端空白 / “虚拟机无响应” | `prlctl exec macOS /bin/echo ok`；必要时点“修复连接” |
| `PrlJob_GetRetCode: Invalid argument` | Parallels Tools 通道瞬时故障，QueryService 会自动重试，持续失败则 suspend/start |
| 终端显示 `Not logged in` | 在 VM 里启动 Claude Code 并 `/login` |
| 手机提示“未在共享终端中运行” | 先在电脑端面板打开该会话 |
| 手机提示“正在别处运行，且没有接入共享终端” | 该会话在 VS Code/旧进程里，先在面板 resume 一次 |
| 分叉后 App 退出 | 旧版本 SIGPIPE 问题；当前版本已忽略 SIGPIPE，错误会留在终端里 |
| 手机连接失败 | `~/.claude-panel-bridge/token`、TLS 证书、18787 监听、frp 19966 |
