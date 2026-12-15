#!/usr/bin/env python3
"""HTTP/WebSocket bridge from the Android app to Claude inside the Parallels VM."""

import argparse
import asyncio
import base64
import datetime
import json
import mimetypes
import os
import pwd
import re
import secrets
import struct
import subprocess
import threading
import time
import uuid
from pathlib import Path
from typing import Any, Dict, List, Optional, Set

import uvicorn
from fastapi import Depends, FastAPI, Header, HTTPException, Query, Request, WebSocket, WebSocketDisconnect
from fastapi.concurrency import run_in_threadpool
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import FileResponse
from pydantic import BaseModel

BASE = Path(__file__).resolve().parent
HELPER = (BASE / "vm_pty_helper.py").read_bytes()
CHAT_HELPER = (BASE / "vm_chat_helper.py").read_bytes()
QUERY_SCRIPT = (BASE / "vm_query.py").read_text()
BOOTSTRAP = 'exec(__import__("base64").b64decode(__import__("sys").argv[1]))'
PRLCTL = "/usr/local/bin/prlctl"
VM_UID = int(os.environ.get("CLAUDE_PANEL_VM_UID", "501"))
try:
    _vm_pw = pwd.getpwuid(VM_UID)
    VM_USER = os.environ.get("CLAUDE_PANEL_VM_USER", _vm_pw.pw_name)
    GUEST_HOME = os.environ.get("CLAUDE_PANEL_GUEST_HOME", _vm_pw.pw_dir)
except Exception:
    VM_USER = os.environ.get("CLAUDE_PANEL_VM_USER", os.environ.get("USER", "user"))
    GUEST_HOME = os.environ.get("CLAUDE_PANEL_GUEST_HOME", os.path.expanduser("~"))
LAUNCHER_CONFIG_PATH = Path.home() / ".claude-panel-launcher.json"


def load_launcher_config() -> Dict[str, Any]:
    try:
        with LAUNCHER_CONFIG_PATH.open("r", encoding="utf-8") as handle:
            data = json.load(handle)
    except Exception:
        return {}
    return data if isinstance(data, dict) else {}


def launcher_command() -> List[str]:
    raw = load_launcher_config().get("command")
    if isinstance(raw, list):
        cmd = [str(part) for part in raw if isinstance(part, str) and part.strip()]
        if cmd:
            return cmd
    return ["claude"]
TOKEN_PATH = Path.home() / ".claude-panel-bridge" / "token"
ALLOWED_CWD_ROOTS = (GUEST_HOME, "/Volumes/My Shared Files")
MAX_SESSIONS = 8
FILE_ROOTS = (os.path.realpath(GUEST_HOME),)
VM_HOME = "/Volumes/My Shared Files/Home"
MAX_UPLOAD_BYTES = 512 * 1024 * 1024
MAX_FILE_ENTRIES = 2000
PANEL_SUPPORT_DIR = Path.home() / "Library" / "Application Support" / "ClaudePanel"
ALIAS_FILE = PANEL_SUPPORT_DIR / "aliases.json"
FORKS_FILE = PANEL_SUPPORT_DIR / "forks.json"
GUEST_ENV = {
    "HOME": GUEST_HOME,
    "USER": VM_USER,
    "LOGNAME": VM_USER,
    "SHELL": "/bin/zsh",
    "PATH": os.path.join(GUEST_HOME, ".local/bin") + ":/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin",
    "TERM": "xterm-256color",
    "COLORTERM": "truecolor",
    "LANG": "en_US.UTF-8",
    "LC_ALL": "en_US.UTF-8",
    "DISABLE_AUTOUPDATER": "1",
}


def load_token() -> str:
    env = os.environ.get("CLAUDE_BRIDGE_TOKEN")
    if env:
        return env.strip()
    TOKEN_PATH.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    if TOKEN_PATH.exists():
        token = TOKEN_PATH.read_text().strip()
        if token:
            return token
    token = secrets.token_urlsafe(32)
    fd = os.open(TOKEN_PATH, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    try:
        os.write(fd, token.encode())
    finally:
        os.close(fd)
    return token


TOKEN = load_token()
app = FastAPI(title="Claude Bridge", version="0.1.0")
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_methods=["*"],
    allow_headers=["*"],
)

_query_lock = threading.Lock()
_active_sessions = 0
_sessions_lock = asyncio.Lock()
_active_chats: set = set()


class ForkRequest(BaseModel):
    file: str
    node_uuid: str


class DeleteRequest(BaseModel):
    file: str


def require_token(authorization: Optional[str] = Header(default=None)) -> None:
    expected = "Bearer " + TOKEN
    if not authorization or not secrets.compare_digest(authorization, expected):
        raise HTTPException(status_code=401, detail="unauthorized")


class TransientVMError(RuntimeError):
    pass


def _run_query(operation: str, arguments: List[str], timeout: int = 90) -> Dict[str, Any]:
    payload = base64.b64encode(
        json.dumps({"op": operation, "args": arguments}).encode()
    ).decode()
    proc = subprocess.run(
        [PRLCTL, "exec", "macOS", "/usr/bin/python3", "-", "b64:" + payload],
        input=QUERY_SCRIPT.encode(),
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        timeout=timeout,
    )
    out = proc.stdout.strip()
    err = proc.stderr.decode("utf-8", "replace")
    if not out:
        if "PrlJob" in err or "Invalid argument" in err:
            raise TransientVMError(err or "transient prlctl error")
        raise RuntimeError(err or f"query failed ({proc.returncode})")
    try:
        data = json.loads(out)
    except json.JSONDecodeError as exc:
        raise RuntimeError(f"invalid VM response: {exc}") from exc
    if isinstance(data, dict) and data.get("error"):
        raise RuntimeError(data["error"])
    return data


def vm_query(operation: str, arguments: Optional[List[str]] = None) -> Dict[str, Any]:
    args = arguments or []
    with _query_lock:
        try:
            return _run_query(operation, args)
        except TransientVMError:
            time.sleep(0.4)
            return _run_query(operation, args)


def normalize_cwd(value: str) -> str:
    path = os.path.normpath((value or GUEST_HOME).strip())
    if not path.startswith("/"):
        raise ValueError("cwd must be an absolute VM path")
    if not any(path == root or path.startswith(root + "/") for root in ALLOWED_CWD_ROOTS):
        raise ValueError("cwd is outside the allowed VM directories")
    return path


def load_panel_map(path: Path) -> Dict[str, Any]:
    try:
        with path.open("r", encoding="utf-8") as handle:
            data = json.load(handle)
        return data if isinstance(data, dict) else {}
    except Exception:
        return {}


def truncate_fork_parent(value: str) -> str:
    return value if len(value) <= 12 else value[:12] + "…"


def fork_display_title(fork: Dict[str, Any], orphan: bool) -> str:
    parts = ["分叉"]
    if orphan:
        parent = str(fork.get("parentTitle") or "")
        if parent:
            parts.append(truncate_fork_parent(parent))
    created = fork.get("createdAt")
    if isinstance(created, (int, float)):
        moment = datetime.datetime.fromtimestamp(created)
        if moment.date() == datetime.date.today():
            parts.append(moment.strftime("%H:%M"))
        else:
            parts.append(moment.strftime("%m-%d"))
    return " · ".join(parts)


def apply_panel_titles(
    session: Dict[str, Any],
    aliases: Dict[str, Any],
    forks: Dict[str, Any],
    ids: Set[str],
) -> None:
    sid = str(session.get("id") or "")
    alias = aliases.get(sid)
    if isinstance(alias, str) and alias.strip():
        session["alias"] = alias.strip()
        session["display_title"] = alias.strip()
        return
    fork = forks.get(sid)
    if isinstance(fork, dict):
        parent_id = fork.get("parentID")
        session["fork_parent_id"] = parent_id
        session["fork_parent_title"] = fork.get("parentTitle")
        session["fork_created_at"] = fork.get("createdAt")
        session["display_title"] = fork_display_title(fork, parent_id not in ids)
        return
    session["display_title"] = str(session.get("title") or "")


def file_root_for(path: str) -> bool:
    return any(path == root or path.startswith(root + os.sep) for root in FILE_ROOTS)


def safe_file_path(value: str, must_exist: bool = True) -> str:
    raw = (value or GUEST_HOME).strip()
    if not raw.startswith("/"):
        raise HTTPException(status_code=400, detail="path must be absolute")
    real = os.path.realpath(raw)
    if not file_root_for(real):
        raise HTTPException(status_code=403, detail="path is outside the allowed roots")
    if must_exist and not os.path.exists(real):
        raise HTTPException(status_code=404, detail="path not found")
    return real


def vm_path_for(host_path: str) -> Optional[str]:
    home = FILE_ROOTS[0]
    if host_path == home:
        return VM_HOME
    if host_path.startswith(home + os.sep):
        return VM_HOME + host_path[len(home):]
    return None


def list_files(path: str) -> Dict[str, Any]:
    real = safe_file_path(path)
    if not os.path.isdir(real):
        raise HTTPException(status_code=400, detail="not a directory")
    entries: List[Dict[str, Any]] = []
    try:
        with os.scandir(real) as iterator:
            for entry in iterator:
                try:
                    child = os.path.realpath(entry.path)
                    if not file_root_for(child):
                        continue
                    is_dir = os.path.isdir(child)
                    if not is_dir and not os.path.isfile(child):
                        continue
                    stat = os.stat(child)
                    entries.append(
                        {
                            "name": entry.name,
                            "path": child,
                            "is_dir": is_dir,
                            "size": 0 if is_dir else stat.st_size,
                            "mtime": stat.st_mtime,
                            "vm_path": vm_path_for(child),
                        }
                    )
                except (OSError, PermissionError):
                    continue
    except PermissionError:
        raise HTTPException(status_code=403, detail="permission denied")

    entries.sort(key=lambda item: (not item["is_dir"], item["name"].casefold()))
    truncated = len(entries) > MAX_FILE_ENTRIES
    if truncated:
        entries = entries[:MAX_FILE_ENTRIES]
    parent = None
    if real != FILE_ROOTS[0]:
        candidate = os.path.dirname(real)
        if file_root_for(candidate):
            parent = candidate
    return {
        "path": real,
        "parent": parent,
        "vm_path": vm_path_for(real),
        "entries": entries,
        "truncated": truncated,
    }


def build_command(mode: str, skip_permissions: bool) -> List[str]:
    cmd = launcher_command()
    if skip_permissions:
        cmd.append("--dangerously-skip-permissions")
    if mode == "continue":
        cmd.append("--continue")
    return cmd


def tool_summary(name: str, inp: Dict[str, Any]) -> str:
    if name == "Bash":
        return str(inp.get("command", ""))
    if name in ("Read", "Write", "Edit", "MultiEdit", "NotebookEdit"):
        return str(inp.get("file_path") or inp.get("notebook_path") or "")
    if name in ("Glob", "Grep"):
        return str(inp.get("pattern", ""))
    if name in ("Task", "Agent"):
        return str(inp.get("description", ""))
    if name == "WebFetch":
        return str(inp.get("url", ""))
    try:
        return json.dumps(inp, ensure_ascii=False)
    except Exception:
        return ""


def chat_arguments(config: Dict[str, Any]) -> List[str]:
    config_b64 = base64.b64encode(json.dumps(config).encode()).decode()
    helper_b64 = base64.b64encode(CHAT_HELPER).decode()
    payload = f"/usr/bin/python3 -c '{BOOTSTRAP}' {helper_b64} {config_b64}"
    guest = '"' + payload.replace('"', '\\"') + '"'
    return [
        PRLCTL,
        "exec",
        "macOS",
        "/bin/launchctl",
        "asuser",
        str(VM_UID),
        "/usr/bin/su",
        VM_USER,
        "-c",
        guest,
    ]


def frame(kind: int, payload: bytes = b"") -> bytes:
    return bytes([kind]) + struct.pack(">I", len(payload)) + payload


def pty_arguments(config: Dict[str, Any]) -> List[str]:
    config_b64 = base64.b64encode(json.dumps(config).encode()).decode()
    helper_b64 = base64.b64encode(HELPER).decode()
    payload = f"/usr/bin/python3 -c '{BOOTSTRAP}' {helper_b64} {config_b64}"
    guest = '"' + payload.replace('"', '\\"') + '"'
    return [
        PRLCTL,
        "exec",
        "macOS",
        "/bin/launchctl",
        "asuser",
        str(VM_UID),
        "/usr/bin/su",
        VM_USER,
        "-c",
        guest,
    ]


def shared_send_arguments(key: str, text: str) -> List[str]:
    config = {
        "cmd": [],
        "cwd": GUEST_HOME,
        "rows": 24,
        "cols": 80,
        "env": GUEST_ENV,
        "broker_key": key,
        "send_text": text,
    }
    return pty_arguments(config)


async def send_shared_prompt(key: str, text: str) -> bool:
    if not re.fullmatch(r"[A-Za-z0-9-]{8,64}", key or ""):
        return False
    try:
        proc = await asyncio.create_subprocess_exec(
            *shared_send_arguments(key, text),
            stdin=asyncio.subprocess.DEVNULL,
            stdout=asyncio.subprocess.DEVNULL,
            stderr=asyncio.subprocess.PIPE,
        )
        _, stderr = await asyncio.wait_for(proc.communicate(), timeout=10)
        if proc.returncode != 0:
            message = (stderr or b"").decode("utf-8", "replace").strip()
            print(f"[bridge] shared send failed: {message}", flush=True)
            return False
        return True
    except Exception as exc:
        print(f"[bridge] shared send error: {exc}", flush=True)
        return False


async def write_frame(
    writer: asyncio.StreamWriter, kind: int, payload: bytes = b""
) -> None:
    writer.write(frame(kind, payload))
    await writer.drain()


async def collect_stderr(stream: asyncio.StreamReader) -> str:
    chunks: List[bytes] = []
    while True:
        chunk = await stream.read(4096)
        if not chunk:
            break
        chunks.append(chunk)
        if sum(len(c) for c in chunks) > 8192:
            chunks = chunks[-4:]
    return b"".join(chunks).decode("utf-8", "replace")


async def send_json(websocket: WebSocket, payload: Dict[str, Any]) -> None:
    await websocket.send_text(json.dumps(payload, ensure_ascii=False))


async def stream_chat_events(
    proc: asyncio.subprocess.Process, websocket: WebSocket, sid: str
) -> bool:
    sent_result = False
    streamed = False
    assert proc.stdout is not None
    while True:
        raw = await proc.stdout.readline()
        if not raw:
            break
        line = raw.decode("utf-8", "replace").strip()
        if not line:
            continue
        try:
            event = json.loads(line)
        except json.JSONDecodeError:
            continue
        kind = event.get("type")
        if kind == "system" and event.get("subtype") == "init":
            await send_json(
                websocket,
                {
                    "type": "start",
                    "session_id": event.get("session_id"),
                    "model": event.get("model"),
                },
            )
        elif kind == "stream_event":
            inner = event.get("event") or {}
            inner_type = inner.get("type")
            if inner_type == "message_start":
                streamed = False
            elif inner_type == "content_block_delta":
                delta = inner.get("delta") or {}
                text = delta.get("text")
                if delta.get("type") == "text_delta" and text:
                    streamed = True
                    await send_json(websocket, {"type": "delta", "text": text})
        elif kind == "assistant":
            content = (event.get("message") or {}).get("content") or []
            if isinstance(content, list):
                for block in content:
                    if not isinstance(block, dict):
                        continue
                    if block.get("type") == "text":
                        text = block.get("text") or ""
                        if text.strip() and not streamed:
                            await send_json(
                                websocket,
                                {"type": "assistant_text", "text": text},
                            )
                    elif block.get("type") == "tool_use":
                        name = block.get("name") or "tool"
                        await send_json(
                            websocket,
                            {
                                "type": "tool",
                                "name": name,
                                "summary": tool_summary(
                                    name, block.get("input") or {}
                                ),
                            },
                        )
        elif kind == "result":
            sent_result = True
            await send_json(
                websocket,
                {
                    "type": "result",
                    "is_error": bool(event.get("is_error")),
                    "result": event.get("result") or "",
                    "session_id": event.get("session_id") or sid,
                },
            )
    return sent_result


async def cancel_chat_process(
    proc: asyncio.subprocess.Process, stream_task: asyncio.Task
) -> None:
    try:
        if proc.stdin is not None:
            proc.stdin.write(b"cancel\n")
            await proc.stdin.drain()
            proc.stdin.close()
    except Exception:
        pass
    try:
        await asyncio.wait_for(stream_task, timeout=6)
    except Exception:
        stream_task.cancel()
    try:
        await asyncio.wait_for(proc.wait(), timeout=4)
    except asyncio.TimeoutError:
        proc.kill()
        await proc.wait()


async def run_chat_turn(
    websocket: WebSocket,
    file: str,
    cwd: str,
    skip: bool,
    prompt: str,
    cancel_event: asyncio.Event,
) -> None:
    info = await run_in_threadpool(vm_query, "timeline", [file])
    if info.get("active"):
        raise ValueError("会话正在运行，请先在终端处理或关闭")
    sid = str(info.get("id") or "")
    if not re.fullmatch(r"[A-Za-z0-9-]{8,64}", sid):
        raise ValueError("invalid session id")
    if sid in _active_chats:
        raise ValueError("这个会话已有原生消息在发送")
    if len(_active_chats) >= 3:
        raise ValueError("同时运行的原生会话过多")
    try:
        run_cwd = normalize_cwd(info.get("cwd") or cwd)
    except ValueError:
        run_cwd = normalize_cwd(cwd)

    cmd = launcher_command()
    if skip:
        cmd.append("--dangerously-skip-permissions")
    cmd += [
        "-p",
        prompt,
        "--resume",
        sid,
        "--output-format",
        "stream-json",
        "--verbose",
        "--include-partial-messages",
    ]
    config = {"cmd": cmd, "cwd": run_cwd, "env": GUEST_ENV}

    _active_chats.add(sid)
    proc: Optional[asyncio.subprocess.Process] = None
    stderr_task: Optional[asyncio.Task] = None
    cancel_task: Optional[asyncio.Task] = None
    stream_task: Optional[asyncio.Task] = None
    try:
        proc = await asyncio.create_subprocess_exec(
            *chat_arguments(config),
            stdin=asyncio.subprocess.PIPE,
            stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.PIPE,
        )
        stderr_task = asyncio.create_task(collect_stderr(proc.stderr))
        cancel_task = asyncio.create_task(cancel_event.wait())
        stream_task = asyncio.create_task(stream_chat_events(proc, websocket, sid))
        done, _ = await asyncio.wait(
            {cancel_task, stream_task}, return_when=asyncio.FIRST_COMPLETED
        )
        cancelled = cancel_task in done and not stream_task.done()
        if cancelled:
            await cancel_chat_process(proc, stream_task)
        else:
            if stream_task.cancelled():
                raise RuntimeError("chat stream cancelled")
            exc = stream_task.exception()
            if exc is not None:
                raise exc
            sent_result = bool(stream_task.result())
            code = await proc.wait()
            stderr_text = ""
            if stderr_task is not None:
                try:
                    stderr_text = await asyncio.wait_for(stderr_task, timeout=1)
                except asyncio.TimeoutError:
                    stderr_task.cancel()
            if not sent_result:
                message = stderr_text.strip() or f"claude exited with code {code}"
                await send_json(
                    websocket, {"type": "error", "message": message[-2000:]}
                )
            else:
                await send_json(websocket, {"type": "turn_end", "code": code})
    finally:
        for task in (cancel_task, stream_task):
            if task is not None and not task.done():
                task.cancel()
                try:
                    await task
                except BaseException:
                    pass
        if proc is not None and proc.returncode is None:
            try:
                proc.kill()
                await proc.wait()
            except Exception:
                pass
        if stderr_task is not None and not stderr_task.done():
            stderr_task.cancel()
        _active_chats.discard(sid)


@app.get("/api/health")
async def health() -> Dict[str, Any]:
    return {"ok": True, "service": "claude-bridge", "time": time.time()}


@app.get("/api/capabilities", dependencies=[Depends(require_token)])
async def capabilities() -> Dict[str, Any]:
    return await run_in_threadpool(vm_query, "capabilities")


@app.get("/api/projects", dependencies=[Depends(require_token)])
async def projects() -> Dict[str, Any]:
    return await run_in_threadpool(vm_query, "projects")


@app.get("/api/sessions", dependencies=[Depends(require_token)])
async def sessions(project: Optional[str] = None) -> Dict[str, Any]:
    args = [project] if project else []
    data = await run_in_threadpool(vm_query, "sessions", args)
    aliases = load_panel_map(ALIAS_FILE)
    forks = load_panel_map(FORKS_FILE)
    items = data.get("sessions") or []
    ids = {str(item.get("id")) for item in items}
    for item in items:
        apply_panel_titles(item, aliases, forks, ids)
    return data


@app.get("/api/timeline", dependencies=[Depends(require_token)])
async def timeline(file: str) -> Dict[str, Any]:
    return await run_in_threadpool(vm_query, "timeline", [file])


@app.get("/api/search", dependencies=[Depends(require_token)])
async def search(q: str) -> Dict[str, Any]:
    return await run_in_threadpool(vm_query, "search", [q])


@app.get("/api/git_status", dependencies=[Depends(require_token)])
async def git_status(path: str) -> Dict[str, Any]:
    return await run_in_threadpool(vm_query, "git_status", [path])


@app.get("/api/path_exists", dependencies=[Depends(require_token)])
async def path_exists(path: str) -> Dict[str, Any]:
    return await run_in_threadpool(vm_query, "path_exists", [path])


@app.post("/api/fork", dependencies=[Depends(require_token)])
async def fork(request: ForkRequest) -> Dict[str, Any]:
    return await run_in_threadpool(
        vm_query, "fork_session_at", [request.file, request.node_uuid]
    )


@app.post("/api/session/delete", dependencies=[Depends(require_token)])
async def delete_session(request: DeleteRequest) -> Dict[str, Any]:
    return await run_in_threadpool(vm_query, "delete_session", [request.file])


@app.get("/api/files", dependencies=[Depends(require_token)])
async def files(path: str = Query(default=GUEST_HOME)) -> Dict[str, Any]:
    return await run_in_threadpool(list_files, path)


@app.get("/api/files/download", dependencies=[Depends(require_token)])
async def download_file(path: str = Query(...)) -> FileResponse:
    real = await run_in_threadpool(safe_file_path, path)
    if not os.path.isfile(real):
        raise HTTPException(status_code=400, detail="not a file")
    media_type = mimetypes.guess_type(real)[0] or "application/octet-stream"
    return FileResponse(real, media_type=media_type, filename=os.path.basename(real))


@app.post("/api/files/upload", dependencies=[Depends(require_token)])
async def upload_file(
    request: Request,
    dir: str = Query(...),
    name: str = Query(...),
    overwrite: bool = Query(default=False),
) -> Dict[str, Any]:
    target_dir = await run_in_threadpool(safe_file_path, dir, False)
    if os.path.exists(target_dir) and not os.path.isdir(target_dir):
        raise HTTPException(status_code=400, detail="target is not a directory")
    if not os.path.isdir(target_dir):
        try:
            await asyncio.to_thread(os.makedirs, target_dir, 0o755, True)
        except OSError as exc:
            raise HTTPException(status_code=400, detail=f"cannot create directory: {exc}")

    safe_name = os.path.basename(name.replace("\\", "/")).strip()
    if not safe_name or safe_name in (".", "..") or "\x00" in safe_name:
        raise HTTPException(status_code=400, detail="invalid file name")
    target = os.path.join(target_dir, safe_name)
    if os.path.dirname(target) != target_dir:
        raise HTTPException(status_code=400, detail="invalid target")

    exists = os.path.exists(target)
    if exists and os.path.isdir(target):
        raise HTTPException(status_code=400, detail="target is a directory")
    if exists and not overwrite:
        raise HTTPException(status_code=409, detail="file already exists")

    declared = request.headers.get("content-length")
    if declared:
        try:
            if int(declared) > MAX_UPLOAD_BYTES:
                raise HTTPException(status_code=413, detail="file too large")
        except ValueError:
            pass

    temp = os.path.join(target_dir, f".{safe_name}.part-{uuid.uuid4().hex}")
    size = 0
    handle = None
    try:
        handle = await asyncio.to_thread(open, temp, "wb")
        async for chunk in request.stream():
            if not chunk:
                continue
            size += len(chunk)
            if size > MAX_UPLOAD_BYTES:
                raise HTTPException(status_code=413, detail="file too large")
            await asyncio.to_thread(handle.write, chunk)
        await asyncio.to_thread(handle.flush)
        await asyncio.to_thread(os.fsync, handle.fileno())
        await asyncio.to_thread(handle.close)
        handle = None
        if os.path.exists(target) and not overwrite:
            raise HTTPException(status_code=409, detail="file already exists")
        await asyncio.to_thread(os.replace, temp, target)
    except Exception:
        if handle is not None:
            try:
                await asyncio.to_thread(handle.close)
            except Exception:
                pass
        try:
            os.unlink(temp)
        except OSError:
            pass
        raise

    return {
        "path": target,
        "name": safe_name,
        "size": size,
        "vm_path": vm_path_for(target),
    }


@app.websocket("/ws/terminal")
async def terminal(
    websocket: WebSocket,
    mode: str = Query(default="new"),
    cwd: str = Query(default=GUEST_HOME),
    resume_id: str = Query(default=""),
    file: str = Query(default=""),
    node_uuid: str = Query(default=""),
    skip: bool = Query(default=True),
    rows: int = Query(default=24),
    cols: int = Query(default=80),
    force: bool = Query(default=False),
) -> None:
    global _active_sessions
    await websocket.accept()

    try:
        first = await asyncio.wait_for(websocket.receive_text(), timeout=5)
        auth = json.loads(first)
        provided = str(auth.get("token", ""))
        if auth.get("type") != "auth" or not secrets.compare_digest(provided, TOKEN):
            await websocket.close(code=4401)
            return
    except Exception:
        try:
            await websocket.close(code=4401)
        except Exception:
            pass
        return

    if mode != "new":
        await websocket.send_text(
            json.dumps(
                {
                    "type": "error",
                    "message": "手机端只允许在新建会话时启动 CLI；已有会话请使用对话视图。",
                }
            )
        )
        await websocket.close()
        return

    async with _sessions_lock:
        if _active_sessions >= MAX_SESSIONS:
            await websocket.send_text(
                json.dumps({"type": "error", "message": "too many terminal sessions"})
            )
            await websocket.close()
            return
        _active_sessions += 1

    proc: Optional[asyncio.subprocess.Process] = None
    stderr_task: Optional[asyncio.Task] = None
    try:
        if mode == "fork_at":
            if not file or not node_uuid:
                raise ValueError("fork_at requires file and node_uuid")
            forked = await run_in_threadpool(
                vm_query, "fork_session_at", [file, node_uuid]
            )
            resume_id = forked["session_id"]
            cwd = forked.get("cwd") or cwd
            mode = "resume"

        cmd = build_command(mode, skip)
        attach_only = False
        if mode in ("resume", "fork"):
            if not re.fullmatch(r"[A-Za-z0-9-]{8,64}", resume_id or ""):
                raise ValueError("invalid resume session id")
            cmd += ["--resume", resume_id]
            if mode == "fork":
                cmd.append("--fork-session")
        elif mode != "new" and mode != "continue":
            raise ValueError("unknown terminal mode")

        cwd = normalize_cwd(cwd)
        if mode == "new":
            broker_key = str(uuid.uuid4()).lower()
            cmd += ["--session-id", broker_key]
        elif mode == "resume":
            broker_key = resume_id
            active = await run_in_threadpool(vm_query, "active")
            attach_only = isinstance(active, dict) and resume_id in active
        elif mode == "continue":
            broker_key = "continue:" + cwd
        else:
            broker_key = "fork:" + resume_id + ":" + str(uuid.uuid4())

        config = {
            "cmd": cmd,
            "cwd": cwd,
            "rows": max(1, min(rows, 200)),
            "cols": max(1, min(cols, 400)),
            "env": GUEST_ENV,
            "broker_key": broker_key,
            "attach_only": attach_only,
        }

        print(f"[bridge] terminal start mode={mode} cwd={cwd}", flush=True)
        proc = await asyncio.create_subprocess_exec(
            *pty_arguments(config),
            stdin=asyncio.subprocess.PIPE,
            stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.PIPE,
        )
        stderr_task = asyncio.create_task(collect_stderr(proc.stderr))

        async def pty_to_ws() -> None:
            assert proc is not None and proc.stdout is not None
            while True:
                chunk = await proc.stdout.read(65536)
                if not chunk:
                    break
                await websocket.send_bytes(chunk)

        async def ws_to_pty() -> None:
            assert proc is not None and proc.stdin is not None
            while True:
                message = await websocket.receive()
                if message["type"] == "websocket.disconnect":
                    break
                if message.get("bytes") is not None:
                    await write_frame(proc.stdin, 1, message["bytes"])
                    continue
                text = message.get("text")
                if not text:
                    continue
                try:
                    control = json.loads(text)
                except json.JSONDecodeError:
                    continue
                kind = control.get("type")
                if kind == "resize":
                    new_rows = max(1, min(int(control.get("rows", rows)), 200))
                    new_cols = max(1, min(int(control.get("cols", cols)), 400))
                    await write_frame(
                        proc.stdin,
                        2,
                        struct.pack(">HH", new_rows, new_cols),
                    )
                elif kind == "close":
                    await write_frame(proc.stdin, 3)
                    break

        tasks = [
            asyncio.create_task(pty_to_ws()),
            asyncio.create_task(ws_to_pty()),
        ]
        done, pending = await asyncio.wait(tasks, return_when=asyncio.FIRST_COMPLETED)
        for task in pending:
            task.cancel()

        code = 0
        if proc.returncode is None:
            try:
                if proc.stdin is not None:
                    await write_frame(proc.stdin, 3)
            except Exception:
                pass
            try:
                await asyncio.wait_for(proc.wait(), timeout=2)
            except asyncio.TimeoutError:
                proc.kill()
                await proc.wait()
        code = proc.returncode or 0

        stderr_text = ""
        if stderr_task is not None:
            try:
                stderr_text = await asyncio.wait_for(stderr_task, timeout=1)
            except asyncio.TimeoutError:
                stderr_task.cancel()
        try:
            await websocket.send_text(
                json.dumps(
                    {
                        "type": "exit",
                        "code": code,
                        "stderr": stderr_text[-2000:],
                    }
                )
            )
        except Exception:
            pass
        try:
            await websocket.close()
        except Exception:
            pass
        print(f"[bridge] terminal end code={code}", flush=True)
    except WebSocketDisconnect:
        pass
    except Exception as exc:
        try:
            await websocket.send_text(
                json.dumps({"type": "error", "message": str(exc)})
            )
        except Exception:
            pass
        try:
            await websocket.close()
        except Exception:
            pass
        print(f"[bridge] terminal error: {exc}", flush=True)
    finally:
        if proc is not None and proc.returncode is None:
            try:
                proc.kill()
                await proc.wait()
            except Exception:
                pass
        if stderr_task is not None and not stderr_task.done():
            stderr_task.cancel()
        async with _sessions_lock:
            _active_sessions = max(0, _active_sessions - 1)


@app.websocket("/ws/chat")
async def chat(
    websocket: WebSocket,
    file: str = Query(...),
    cwd: str = Query(default=GUEST_HOME),
    skip: bool = Query(default=True),
) -> None:
    await websocket.accept()
    try:
        first = await asyncio.wait_for(websocket.receive_text(), timeout=5)
        auth = json.loads(first)
        provided = str(auth.get("token", ""))
        if auth.get("type") != "auth" or not secrets.compare_digest(provided, TOKEN):
            await websocket.close(code=4401)
            return
    except Exception:
        try:
            await websocket.close(code=4401)
        except Exception:
            pass
        return

    try:
        await send_json(websocket, {"type": "ready"})
        while True:
            raw = await websocket.receive_text()
            try:
                message = json.loads(raw)
            except json.JSONDecodeError:
                continue
            if message.get("type") != "prompt":
                continue
            prompt = str(message.get("text") or "").strip()
            if not prompt:
                continue
            if len(prompt) > 200000:
                await send_json(websocket, {"type": "error", "message": "prompt too long"})
                continue

            session_id = os.path.splitext(os.path.basename(file))[0]
            active = await run_in_threadpool(vm_query, "active")
            if isinstance(active, dict) and session_id in active:
                sent = await send_shared_prompt(session_id, prompt)
                if not sent:
                    await send_json(
                        websocket,
                        {
                            "type": "error",
                            "message": "会话正在别处运行，且没有接入共享终端；请先在电脑端面板打开该会话。",
                        },
                    )
                    await send_json(websocket, {"type": "turn_end", "code": 1})
                    continue
                await send_json(websocket, {"type": "start", "model": ""})
                await send_json(websocket, {"type": "result", "is_error": False, "result": ""})
                await send_json(websocket, {"type": "turn_end", "code": 0})
                continue

            await send_json(
                websocket,
                {
                    "type": "error",
                    "message": "该会话未在共享终端中运行；请在电脑端面板打开它，或在手机上新建会话。",
                },
            )
            await send_json(websocket, {"type": "turn_end", "code": 1})
    except WebSocketDisconnect:
        pass
    except Exception as exc:
        print(f"[bridge] chat error: {exc}", flush=True)
    finally:
        try:
            await websocket.close()
        except Exception:
            pass


def main() -> None:
    parser = argparse.ArgumentParser(description="Claude Bridge")
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=18787)
    parser.add_argument("--cert", default=str(BASE / "tls" / "bridge-cert.pem"))
    parser.add_argument("--key", default=str(BASE / "tls" / "bridge-key.pem"))
    parser.add_argument("--no-tls", action="store_true")
    parser.add_argument("--print-token", action="store_true")
    args = parser.parse_args()

    if args.print_token:
        print(TOKEN)
        return

    ssl_kwargs: Dict[str, Any] = {}
    if not args.no_tls:
        if not Path(args.cert).exists() or not Path(args.key).exists():
            raise SystemExit(
                f"TLS files not found: {args.cert} / {args.key}; run make-cert.sh"
            )
        ssl_kwargs = {"ssl_certfile": args.cert, "ssl_keyfile": args.key}

    print(f"[bridge] listening on {args.host}:{args.port} tls={not args.no_tls}", flush=True)
    uvicorn.run(
        app,
        host=args.host,
        port=args.port,
        log_level="info",
        access_log=False,
        **ssl_kwargs,
    )


if __name__ == "__main__":
    main()
