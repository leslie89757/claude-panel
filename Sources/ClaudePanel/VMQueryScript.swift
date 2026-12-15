let vmQueryPython = #"""
#!/usr/bin/env python3
"""Read-only Claude Code data queries for the panel (runs in the VM)."""
import base64
import datetime
import glob
import json
import os
import pwd
import shutil
import stat as statmod
import subprocess
import sys
import time
import uuid

VM_UID = int(os.environ.get("CLAUDE_PANEL_VM_UID", "501"))
try:
    _vm_pw = pwd.getpwuid(VM_UID)
    VM_USER = os.environ.get("CLAUDE_PANEL_VM_USER", _vm_pw.pw_name)
    HOME = os.environ.get("CLAUDE_PANEL_HOME", _vm_pw.pw_dir)
except Exception:
    VM_USER = os.environ.get("CLAUDE_PANEL_VM_USER", os.environ.get("USER", "user"))
    HOME = os.environ.get("CLAUDE_PANEL_HOME", os.path.expanduser("~"))
CLAUDE = os.path.join(HOME, ".claude")
PROJECTS_DIR = os.path.join(CLAUDE, "projects")
SESSIONS_DIR = os.path.join(CLAUDE, "sessions")
CLAUDE_JSON = os.path.join(HOME, ".claude.json")
CLAUDE_BIN = os.path.join(HOME, ".local/bin/claude")
TRASH_DIR = os.path.join(CLAUDE, "panel-trash")
LAUNCHER_CONFIG_PATHS = [
    "/Volumes/My Shared Files/Home/.claude-panel-launcher.json",
    os.path.join(HOME, ".claude-panel-launcher.json"),
]


def launcher_config():
    for candidate in LAUNCHER_CONFIG_PATHS:
        try:
            with open(candidate, "r", encoding="utf-8") as handle:
                data = json.load(handle)
            if isinstance(data, dict):
                return data
        except Exception:
            continue
    return {}


def out(obj, code=0):
    sys.stdout.write(json.dumps(obj, ensure_ascii=False))
    sys.stdout.write("\n")
    sys.stdout.flush()
    sys.exit(code)


def err(message, code=1):
    out({"error": message}, code)


def load_json_file(path):
    try:
        with open(path, "r", encoding="utf-8", errors="replace") as f:
            return json.load(f)
    except Exception:
        return None


def text_of(content):
    if isinstance(content, str):
        return content
    parts = []
    if isinstance(content, list):
        for block in content:
            if isinstance(block, dict) and block.get("type") == "text":
                parts.append(block.get("text", ""))
    return "\n".join(parts)


def is_tool_result(content):
    return isinstance(content, list) and any(
        isinstance(block, dict) and block.get("type") == "tool_result"
        for block in content
    )


def tool_summary(name, inp):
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


def parse_session(path, full=False):
    stat = os.stat(path)
    info = {
        "file": path,
        "id": os.path.splitext(os.path.basename(path))[0],
        "cwd": None,
        "first_prompt": "",
        "last_prompt": "",
        "updated": stat.st_mtime,
        "size": stat.st_size,
        "user_messages": 0,
        "assistant_messages": 0,
        "tool_calls": 0,
        "compact_count": 0,
        "model": "",
        "branch": "",
        "entrypoint": "",
    }
    nodes = [] if full else None
    try:
        with open(path, "r", encoding="utf-8", errors="replace") as f:
            for index, line in enumerate(f):
                try:
                    entry = json.loads(line)
                except Exception:
                    continue
                if not info["cwd"] and entry.get("cwd"):
                    info["cwd"] = entry["cwd"]
                if not info["branch"] and entry.get("gitBranch"):
                    info["branch"] = entry["gitBranch"]
                if not info["entrypoint"] and entry.get("entrypoint"):
                    info["entrypoint"] = entry["entrypoint"]
                timestamp = entry.get("timestamp")
                kind = entry.get("type")
                if kind == "user":
                    message = entry.get("message") or {}
                    content = message.get("content")
                    if is_tool_result(content):
                        continue
                    text = text_of(content).strip()
                    if text:
                        info["user_messages"] += 1
                        if not info["first_prompt"]:
                            info["first_prompt"] = text[:300]
                        info["last_prompt"] = text[:300]
                        if full:
                            nodes.append({
                                "id": entry.get("uuid") or "u%d" % index,
                                "uuid": entry.get("uuid"),
                                "parent_uuid": entry.get("parentUuid"),
                                "kind": "user",
                                "role": "user",
                                "timestamp": timestamp,
                                "text": text[:6000],
                                "tool_name": "",
                                "tool_summary": "",
                            })
                elif kind == "assistant":
                    message = entry.get("message") or {}
                    if not info["model"] and message.get("model"):
                        info["model"] = message.get("model")
                    has_text = False
                    content = message.get("content") or []
                    if isinstance(content, list):
                        for block in content:
                            if not isinstance(block, dict):
                                continue
                            if block.get("type") == "text" and block.get("text", "").strip():
                                has_text = True
                                if full:
                                    nodes.append({
                                        "id": (entry.get("uuid") or "a%d" % index) + "-t",
                                        "uuid": entry.get("uuid"),
                                        "parent_uuid": entry.get("parentUuid"),
                                        "kind": "assistant",
                                        "role": "assistant",
                                        "timestamp": timestamp,
                                        "text": block["text"][:6000],
                                        "tool_name": "",
                                        "tool_summary": "",
                                    })
                            elif block.get("type") == "tool_use":
                                info["tool_calls"] += 1
                                if full:
                                    name = block.get("name", "tool")
                                    summary = tool_summary(name, block.get("input") or {})
                                    nodes.append({
                                        "id": (entry.get("uuid") or "a%d" % index) + "-tool%d" % len(nodes),
                                        "uuid": entry.get("uuid"),
                                        "parent_uuid": entry.get("parentUuid"),
                                        "kind": "tool",
                                        "role": "tool",
                                        "timestamp": timestamp,
                                        "text": "",
                                        "tool_name": name,
                                        "tool_summary": summary[:800],
                                    })
                    if has_text:
                        info["assistant_messages"] += 1
                elif entry.get("isCompactSummary") or kind == "summary":
                    info["compact_count"] += 1
                    if full:
                        nodes.append({
                            "id": (entry.get("uuid") or "s%d" % index),
                            "uuid": entry.get("uuid"),
                            "parent_uuid": entry.get("parentUuid"),
                            "kind": "compact",
                            "role": "system",
                            "timestamp": timestamp,
                            "text": "会话压缩点",
                            "tool_name": "",
                            "tool_summary": "",
                        })
    except Exception as exc:
        info["error"] = str(exc)

    info["messages"] = info["user_messages"] + info["assistant_messages"]
    if info["first_prompt"]:
        info["title"] = info["first_prompt"].splitlines()[0][:90]
    else:
        info["title"] = "会话 " + info["id"][:8]
    if full:
        info["truncated"] = len(nodes) > 2000
        if info["truncated"]:
            nodes = nodes[-2000:]
        info["nodes"] = nodes
    return info


def session_files():
    files = []
    for root, _dirs, names in os.walk(PROJECTS_DIR):
        for name in names:
            if name.endswith(".jsonl"):
                files.append(os.path.join(root, name))
    return files


def active_sessions():
    active = {}
    for path in glob.glob(os.path.join(SESSIONS_DIR, "*.json")):
        data = load_json_file(path)
        if not isinstance(data, dict):
            continue
        sid = data.get("sessionId") or os.path.splitext(os.path.basename(path))[0].split(".")[0]
        active[sid] = {
            "session_id": sid,
            "pid": data.get("pid"),
            "cwd": data.get("cwd"),
            "status": data.get("status"),
            "name": data.get("name"),
            "entrypoint": data.get("entrypoint"),
            "started_at": data.get("startedAt"),
            "updated_at": data.get("updatedAt"),
        }
    return active


def host_path_for(vm_path):
    prefix = "/Volumes/My Shared Files/Home"
    if vm_path == prefix:
        return HOME
    if vm_path.startswith(prefix + "/"):
        return HOME + vm_path[len(prefix):]
    return None


def cmd_projects():
    known = {}
    config = load_json_file(CLAUDE_JSON) or {}
    for path in (config.get("projects") or {}).keys():
        known[path] = {"path": path, "sessions": 0, "last_activity": 0}

    active = active_sessions()
    sessions = []
    for path in session_files():
        try:
            summary = parse_session(path, full=False)
        except Exception:
            continue
        sessions.append(summary)
        cwd = summary.get("cwd") or HOME
        item = known.setdefault(cwd, {"path": cwd, "sessions": 0, "last_activity": 0})
        item["sessions"] += 1
        item["last_activity"] = max(item["last_activity"], summary["updated"])

    projects = []
    for path, item in known.items():
        name = os.path.basename(path.rstrip("/")) or path
        projects.append({
            "path": path,
            "name": name,
            "session_count": item["sessions"],
            "last_activity": item["last_activity"],
            "host_path": host_path_for(path),
        })
    projects.sort(key=lambda p: (p["last_activity"] or 0, p["session_count"]), reverse=True)
    out({"projects": projects, "active": list(active.values())})


def cmd_sessions(project=None):
    if project is not None and not project.startswith("/"):
        err("invalid project path")
    active = active_sessions()
    sessions = []
    for path in session_files():
        try:
            summary = parse_session(path, full=False)
        except Exception:
            continue
        if project and summary.get("cwd") != project:
            continue
        info = active.get(summary["id"])
        summary["active"] = bool(info)
        summary["active_status"] = (info or {}).get("status")
        summary["active_name"] = (info or {}).get("name")
        if info and info.get("name"):
            summary["title"] = info["name"]
        summary["host_path"] = host_path_for(summary.get("cwd") or "")
        sessions.append(summary)
    sessions.sort(key=lambda s: s["updated"], reverse=True)
    out({"sessions": sessions})


def entry_nodes(entry, index):
    nodes = []
    kind = entry.get("type")
    timestamp = entry.get("timestamp")
    uuid = entry.get("uuid")
    parent_uuid = entry.get("parentUuid")

    if kind == "user":
        message = entry.get("message") or {}
        content = message.get("content")
        if is_tool_result(content):
            return nodes
        text = text_of(content).strip()
        if text:
            nodes.append({
                "id": uuid or "u%d" % index,
                "uuid": uuid,
                "parent_uuid": parent_uuid,
                "kind": "user",
                "role": "user",
                "timestamp": timestamp,
                "text": text[:6000],
                "tool_name": "",
                "tool_summary": "",
            })
    elif kind == "assistant":
        message = entry.get("message") or {}
        content = message.get("content") or []
        if isinstance(content, list):
            for block_index, block in enumerate(content):
                if not isinstance(block, dict):
                    continue
                if block.get("type") == "text" and block.get("text", "").strip():
                    nodes.append({
                        "id": (uuid or "a%d" % index) + "-t%d" % block_index,
                        "uuid": uuid,
                        "parent_uuid": parent_uuid,
                        "kind": "assistant",
                        "role": "assistant",
                        "timestamp": timestamp,
                        "text": block["text"][:6000],
                        "tool_name": "",
                        "tool_summary": "",
                    })
                elif block.get("type") == "tool_use":
                    name = block.get("name", "tool")
                    summary = tool_summary(name, block.get("input") or {})
                    nodes.append({
                        "id": (uuid or "a%d" % index) + "-tool%d" % block_index,
                        "uuid": uuid,
                        "parent_uuid": parent_uuid,
                        "kind": "tool",
                        "role": "tool",
                        "timestamp": timestamp,
                        "text": "",
                        "tool_name": name,
                        "tool_summary": summary[:800],
                    })
    elif entry.get("isCompactSummary") or kind == "summary":
        nodes.append({
            "id": uuid or "s%d" % index,
            "uuid": uuid,
            "parent_uuid": parent_uuid,
            "kind": "compact",
            "role": "system",
            "timestamp": timestamp,
            "text": "会话压缩点",
            "tool_name": "",
            "tool_summary": "",
        })
    return nodes


def read_complete_lines(data):
    parts = data.split(b"\n")
    complete = parts[:-1]
    consumed = sum(len(line) + 1 for line in complete)
    return complete, consumed


def cmd_session_tail(path, offset):
    real = os.path.realpath(path)
    base = os.path.realpath(PROJECTS_DIR)
    if not real.startswith(base + os.sep) or not real.endswith(".jsonl"):
        err("invalid transcript path")
    if not os.path.isfile(real):
        err("transcript not found")
    try:
        offset = int(offset)
    except Exception:
        err("invalid offset")

    size = os.path.getsize(real)
    reset = offset < 0 or offset > size
    if reset:
        offset = 0

    with open(real, "rb") as f:
        f.seek(offset)
        data = f.read()

    complete, consumed = read_complete_lines(data)
    new_offset = offset + consumed
    nodes = []
    for index, raw in enumerate(complete):
        try:
            entry = json.loads(raw.decode("utf-8", "replace"))
        except Exception:
            continue
        nodes.extend(entry_nodes(entry, index))

    if offset == 0 and len(nodes) > 2000:
        nodes = nodes[-2000:]

    summary = None
    if offset == 0:
        try:
            summary = parse_session(real, full=False)
        except Exception:
            summary = None

    sid = os.path.splitext(os.path.basename(real))[0]
    active = active_sessions().get(sid)
    out({
        "nodes": nodes,
        "offset": new_offset,
        "size": size,
        "mtime": os.path.getmtime(real),
        "reset": reset,
        "active": bool(active),
        "active_status": (active or {}).get("status"),
        "active_name": (active or {}).get("name"),
        "summary": summary,
        "host_path": host_path_for((summary or {}).get("cwd") or ""),
    })


def cmd_timeline(path):
    real = os.path.realpath(path)
    base = os.path.realpath(PROJECTS_DIR)
    if not real.startswith(base + os.sep) or not real.endswith(".jsonl"):
        err("invalid transcript path")
    if not os.path.isfile(real):
        err("transcript not found")
    data = parse_session(real, full=True)
    active = active_sessions().get(data["id"])
    data["active"] = bool(active)
    data["active_status"] = (active or {}).get("status")
    data["host_path"] = host_path_for(data.get("cwd") or "")
    out(data)


def cmd_delete_session(path):
    real = os.path.realpath(path)
    base = os.path.realpath(PROJECTS_DIR)
    if not real.startswith(base + os.sep) or not real.endswith(".jsonl"):
        err("invalid transcript path")
    if not os.path.isfile(real):
        err("transcript not found")
    active = active_sessions()
    sid = os.path.splitext(os.path.basename(real))[0]
    if sid in active:
        err("session is currently running; close it before deleting")
    os.makedirs(TRASH_DIR, exist_ok=True)
    target = os.path.join(TRASH_DIR, "%d-%s" % (int(time.time()), os.path.basename(real)))
    shutil.move(real, target)
    out({"moved_to": target})


def cmd_session_index():
    files = []
    for path in session_files():
        try:
            stat = os.stat(path)
        except Exception:
            continue
        files.append({
            "file": path,
            "id": os.path.splitext(os.path.basename(path))[0],
            "mtime": stat.st_mtime,
            "size": stat.st_size,
        })
    out({"files": files, "active": list(active_sessions().values())})


def cmd_session_summaries(paths):
    if not isinstance(paths, list):
        err("invalid paths")
    base = os.path.realpath(PROJECTS_DIR)
    active = active_sessions()
    result = []
    for path in paths:
        real = os.path.realpath(path)
        if not real.startswith(base + os.sep) or not real.endswith(".jsonl"):
            continue
        if not os.path.isfile(real):
            continue
        try:
            summary = parse_session(real, full=False)
        except Exception:
            continue
        info = active.get(summary["id"])
        summary["active"] = bool(info)
        summary["active_status"] = (info or {}).get("status")
        summary["active_name"] = (info or {}).get("name")
        summary["host_path"] = host_path_for(summary.get("cwd") or "")
        result.append(summary)
    out({"sessions": result})


def cmd_fork_session_at(path, node_uuid):
    real = os.path.realpath(path)
    base = os.path.realpath(PROJECTS_DIR)
    if not real.startswith(base + os.sep) or not real.endswith(".jsonl"):
        err("invalid transcript path")
    if not os.path.isfile(real):
        err("transcript not found")
    if not node_uuid:
        err("missing node id")

    rows = []
    try:
        with open(real, "r", encoding="utf-8", errors="replace") as f:
            for line in f:
                try:
                    rows.append(json.loads(line))
                except Exception:
                    continue
    except Exception as exc:
        err(str(exc))

    cut = None
    target = None
    for index, entry in enumerate(rows):
        if entry.get("uuid") == node_uuid:
            cut = index
            target = entry
            break
    if cut is None or target is None:
        err("没有找到这个节点")
    if target.get("type") != "user":
        err("只能在用户提问节点分叉")

    kept = rows[:cut]
    if not any(e.get("type") in ("user", "assistant") for e in kept):
        err("该节点之前没有可恢复的对话")

    new_id = str(uuid.uuid4())
    dst = os.path.join(os.path.dirname(real), new_id + ".jsonl")
    if os.path.exists(dst):
        err("目标会话已存在")

    try:
        with open(dst, "w", encoding="utf-8") as dst_file:
            for entry in kept:
                entry["sessionId"] = new_id
                dst_file.write(json.dumps(entry, ensure_ascii=False, separators=(",", ":")) + "\n")
        source_stat = os.stat(real)
        os.chown(dst, source_stat.st_uid, source_stat.st_gid)
        os.chmod(dst, source_stat.st_mode & 0o777)
    except Exception as exc:
        try:
            os.remove(dst)
        except Exception:
            pass
        err(str(exc))

    summary = parse_session(dst, full=False)
    summary["active"] = False
    summary["active_status"] = None
    summary["active_name"] = None
    summary["host_path"] = host_path_for(summary.get("cwd") or "")
    out({
        "session": summary,
        "session_id": new_id,
        "file": dst,
        "cwd": summary.get("cwd"),
        "kept_lines": len(kept),
        "source_file": real,
    })


def cmd_git_status(path):
    if not os.path.isdir(path):
        err("path not found")
    try:
        proc = subprocess.run(
            ["/usr/bin/git", "-C", path, "status", "--short", "--branch"],
            capture_output=True, text=True, timeout=10,
        )
    except Exception as exc:
        err(str(exc))
    out({"path": path, "status": proc.stdout, "stderr": proc.stderr, "code": proc.returncode})


def cmd_path_exists(path):
    out({"path": path, "exists": os.path.isdir(path)})


def cmd_search(term):
    term = term.strip()
    if not term:
        err("empty search term")
    needle = term.lower()
    active = active_sessions()
    matches = []
    for path in session_files():
        try:
            hit = None
            with open(path, "r", encoding="utf-8", errors="replace") as f:
                for line in f:
                    index = line.lower().find(needle)
                    if index >= 0:
                        start = max(0, index - 90)
                        end = min(len(line), index + len(term) + 90)
                        hit = line[start:end].replace("\\n", " ").replace("\\t", " ")
                        break
            if hit is None:
                continue
            summary = parse_session(path, full=False)
            info = active.get(summary["id"])
            matches.append({
                "session_id": summary["id"],
                "file": path,
                "title": (info or {}).get("name") or summary.get("title"),
                "cwd": summary.get("cwd"),
                "updated": summary["updated"],
                "snippet": hit[:320],
                "host_path": host_path_for(summary.get("cwd") or ""),
            })
            if len(matches) >= 50:
                break
        except Exception:
            continue
    matches.sort(key=lambda item: item["updated"], reverse=True)
    out({"matches": matches})


def cmd_worktree_add(repo, branch, path):
    repo = os.path.abspath(repo)
    path = os.path.abspath(path)
    if not os.path.isdir(repo):
        err("仓库目录不存在")
    if os.path.exists(path):
        err("worktree 路径已存在")
    if not branch or branch.startswith("-") or " " in branch or ".." in branch:
        err("分支名不合法")
    check = subprocess.run(
        ["/usr/bin/sudo", "-u", VM_USER, "-H",
         "/usr/bin/git", "-C", repo, "rev-parse", "--show-toplevel"],
        capture_output=True, text=True, timeout=15,
    )
    if check.returncode != 0:
        err("不是 git 仓库")

    parent = os.path.dirname(path)
    subprocess.run(
        ["/usr/bin/sudo", "-u", VM_USER, "-H", "/bin/mkdir", "-p", parent],
        capture_output=True, text=True, timeout=15,
    )
    proc = subprocess.run(
        ["/usr/bin/sudo", "-u", VM_USER, "-H",
         "/usr/bin/git", "-C", repo, "worktree", "add", "-b", branch, path],
        capture_output=True, text=True, timeout=120,
    )
    if proc.returncode != 0:
        err((proc.stderr or proc.stdout or "git worktree add failed").strip())
    out({"path": path, "branch": branch, "output": (proc.stdout or "").strip()})


def cmd_capabilities():
    env = os.environ.copy()
    env.update({
        "HOME": HOME,
        "PATH": HOME + "/.local/bin:/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin",
        "LANG": "en_US.UTF-8",
        "LC_ALL": "en_US.UTF-8",
    })
    version = ""
    help_text = ""
    try:
        proc = subprocess.run([CLAUDE_BIN, "--version"], capture_output=True, text=True, timeout=10, env=env)
        version = (proc.stdout or proc.stderr or "").strip().splitlines()[0]
    except Exception as exc:
        version = "error: %s" % exc
    try:
        proc = subprocess.run([CLAUDE_BIN, "--help"], capture_output=True, text=True, timeout=20, env=env)
        help_text = (proc.stdout or "") + "\n" + (proc.stderr or "")
    except Exception as exc:
        help_text = "error: %s" % exc

    def has(flag):
        return flag in help_text

    sdk = False
    try:
        check = subprocess.run(
            [sys.executable, "-c", "import claude_agent_sdk"],
            capture_output=True, text=True, timeout=10, env=env,
        )
        sdk = check.returncode == 0
    except Exception:
        sdk = False

    launcher_status = ""
    status_command = launcher_config().get("status_command")
    if isinstance(status_command, list) and status_command:
        try:
            proc = subprocess.run(
                [str(part) for part in status_command],
                capture_output=True, text=True, timeout=8, env=env,
            )
            launcher_status = ((proc.stdout or "") + (proc.stderr or "")).strip()
        except Exception as exc:
            launcher_status = "error: %s" % exc

    out({
        "version": version,
        "flags": {
            "continue": has("--continue"),
            "resume": has("--resume"),
            "fork_session": has("--fork-session"),
            "session_id": has("--session-id"),
            "resume_session_at": has("--resume-session-at"),
        },
        "sdk_available": sdk,
        "launcher_status": launcher_status,
        "help_excerpt": help_text[:4000],
    })


ARTIFACT_IMAGE_EXTS = {
    ".png", ".jpg", ".jpeg", ".gif", ".webp", ".bmp",
    ".tiff", ".tif", ".heic", ".heif", ".ico", ".icns",
}
ARTIFACT_TEXT_EXTS = {
    ".txt", ".md", ".markdown", ".json", ".jsonl", ".yaml", ".yml",
    ".toml", ".csv", ".tsv", ".log", ".xml", ".html", ".htm", ".css",
    ".scss", ".sass", ".less", ".js", ".mjs", ".cjs", ".ts", ".tsx",
    ".jsx", ".vue", ".svelte", ".py", ".swift", ".m", ".mm", ".c", ".h",
    ".cpp", ".hpp", ".java", ".kt", ".go", ".rs", ".rb", ".php", ".sql",
    ".sh", ".zsh", ".bash", ".fish", ".env", ".ini", ".cfg", ".conf",
    ".plist", ".lock", ".svg", ".graphql", ".proto", ".diff", ".patch",
}
ARTIFACT_FILE_EXTS = {
    ".zip", ".tar", ".gz", ".tgz", ".bz2", ".xz", ".7z", ".rar",
    ".doc", ".docx", ".xls", ".xlsx", ".ppt", ".pptx", ".key",
    ".pages", ".numbers", ".epub", ".mp4", ".mov", ".m4v", ".mp3",
    ".wav", ".sketch", ".fig", ".dmg", ".pkg", ".ipa", ".apk",
}
ARTIFACT_TEXT_NAMES = {
    "makefile", "dockerfile", "readme", "license", "procfile", "gemfile",
    "rakefile", "podfile", ".gitignore", ".dockerignore", ".editorconfig",
}
ARTIFACT_BUNDLE_SUFFIXES = (
    ".photoslibrary", ".musiclibrary", ".tvlibrary", ".imovielibrary",
    ".aplibrary", ".fcpbundle", ".sparsebundle", ".app", ".framework",
    ".bundle", ".xcarchive", ".xcworkspace", ".xcodeproj",
)
ARTIFACT_EXCLUDED_DIRS = {
    ".git", ".hg", ".svn", "node_modules", "Library", ".Trash", ".cache",
    ".npm", ".nvm", ".local", ".venv", "venv", "env", ".conda", "build",
    "dist", ".build", "DerivedData", "Pods", "target", ".next", ".turbo",
    "coverage", "__pycache__", ".gradle", ".idea", ".vscode", ".m2",
    ".cargo", ".rustup", ".claude", ".ssh", ".gnupg",
}


def artifact_kind(path):
    name = os.path.basename(path)
    ext = os.path.splitext(name)[1].lower()
    if ext in ARTIFACT_IMAGE_EXTS:
        return "image"
    if ext == ".pdf":
        return "pdf"
    if ext in ARTIFACT_TEXT_EXTS or name.lower() in ARTIFACT_TEXT_NAMES:
        return "text"
    if ext in ARTIFACT_FILE_EXTS:
        return "file"
    return "skip"


def parse_timestamp(value):
    if value is None:
        return None
    text = str(value).strip()
    if not text:
        return None
    try:
        return float(text)
    except Exception:
        pass
    try:
        return datetime.datetime.fromisoformat(text.replace("Z", "+00:00")).timestamp()
    except Exception:
        return None


def transcript_first_timestamp(path):
    first = None
    try:
        with open(path, "r", encoding="utf-8", errors="replace") as handle:
            for line in handle:
                try:
                    entry = json.loads(line)
                except Exception:
                    continue
                stamp = parse_timestamp(entry.get("timestamp"))
                if stamp is not None:
                    first = stamp if first is None else min(first, stamp)
    except Exception:
        return None
    return first


def transcript_tool_paths(path):
    paths = set()
    try:
        with open(path, "r", encoding="utf-8", errors="replace") as handle:
            for line in handle:
                try:
                    entry = json.loads(line)
                except Exception:
                    continue
                message = entry.get("message") or {}
                content = message.get("content")
                if not isinstance(content, list):
                    continue
                for block in content:
                    if not isinstance(block, dict) or block.get("type") != "tool_use":
                        continue
                    if block.get("name") not in ("Write", "Edit", "MultiEdit", "NotebookEdit"):
                        continue
                    tool_input = block.get("input") or {}
                    for key in ("file_path", "notebook_path", "path"):
                        value = tool_input.get(key)
                        if isinstance(value, str) and value.startswith("/"):
                            paths.add(value)
    except Exception:
        return paths
    return paths


def cmd_session_artifacts(transcript, limit="80"):
    real = os.path.realpath(transcript)
    base = os.path.realpath(PROJECTS_DIR)
    if not real.startswith(base + os.sep) or not real.endswith(".jsonl"):
        err("invalid transcript path")
    if not os.path.isfile(real):
        err("transcript not found")

    try:
        limit = max(1, min(int(limit), 200))
    except Exception:
        limit = 80

    info = parse_session(real, full=False)
    root = os.path.realpath(info.get("cwd") or HOME)
    if not os.path.isdir(root):
        root = HOME

    files = []
    seen = set()
    for raw_path in transcript_tool_paths(real):
        full = os.path.realpath(raw_path)
        if full in seen:
            continue
        if not (
            full.startswith(root + os.sep)
            or full.startswith(HOME + os.sep)
            or full.startswith("/private/tmp/claude-")
            or full.startswith("/tmp/claude-")
        ):
            continue
        try:
            file_stat = os.stat(full)
        except Exception:
            continue
        if not statmod.S_ISREG(file_stat.st_mode):
            continue
        if file_stat.st_size > 100 * 1024 * 1024:
            continue
        kind = artifact_kind(full)
        if kind == "skip":
            continue
        seen.add(full)
        files.append({
            "path": full,
            "name": os.path.basename(full),
            "kind": kind,
            "size": file_stat.st_size,
            "mtime": file_stat.st_mtime,
            "host_path": host_path_for(full),
        })

    files.sort(key=lambda item: item["mtime"], reverse=True)
    truncated = len(files) > limit
    if truncated:
        files = files[:limit]

    out({
        "root": root,
        "files": files,
        "truncated": truncated,
    })


def cmd_artifact_read(path, root, max_bytes="6291456"):
    try:
        max_bytes = max(1024, min(int(max_bytes), 16 * 1024 * 1024))
    except Exception:
        max_bytes = 6 * 1024 * 1024

    real = os.path.realpath(path)
    real_root = os.path.realpath(root or HOME)
    allowed = (
        real == real_root
        or real.startswith(real_root + os.sep)
        or real.startswith(HOME + os.sep)
        or real.startswith("/private/tmp/claude-")
        or real.startswith("/tmp/claude-")
    )
    if not allowed:
        err("path outside session workspace")
    if not os.path.isfile(real):
        err("file not found")
    size = os.path.getsize(real)
    if size > max_bytes:
        err("文件过大，无法预览（%.1f MB）" % (size / 1048576.0))

    with open(real, "rb") as handle:
        data = handle.read()
    kind = artifact_kind(real)
    if kind == "image" or kind == "pdf":
        out({
            "path": real,
            "kind": kind,
            "size": size,
            "base64": base64.b64encode(data).decode("ascii"),
        })

    try:
        text = data.decode("utf-8")
    except UnicodeDecodeError:
        err("二进制文件，暂不支持预览")

    truncated = False
    if len(text) > 300000:
        text = text[:300000]
        truncated = True
    out({
        "path": real,
        "kind": "text",
        "size": size,
        "text": text,
        "truncated": truncated,
    })


def cmd_session_usage(transcript):
    real = os.path.realpath(transcript)
    base = os.path.realpath(PROJECTS_DIR)
    if not real.startswith(base + os.sep) or not real.endswith(".jsonl"):
        err("invalid transcript path")
    if not os.path.isfile(real):
        err("transcript not found")

    size = os.path.getsize(real)
    chunk = 1024 * 1024
    scanned = 0
    position = size
    found = None
    while position > 0 and scanned < 8 * 1024 * 1024:
        start = max(0, position - chunk)
        with open(real, "rb") as handle:
            handle.seek(start)
            data = handle.read(position - start)
        lines = data.split(b"\n")
        if start > 0:
            lines = lines[1:]
        for raw in reversed(lines):
            try:
                entry = json.loads(raw.decode("utf-8", "replace"))
            except Exception:
                continue
            message = entry.get("message") or {}
            usage = message.get("usage")
            if entry.get("type") == "assistant" and isinstance(usage, dict):
                if "input_tokens" in usage or "output_tokens" in usage:
                    found = (entry, message, usage)
                    break
        if found is not None:
            break
        scanned += position - start
        position = start

    if found is None:
        err("no usage data found")

    entry, message, usage = found
    input_tokens = int(usage.get("input_tokens") or 0)
    cache_creation = int(usage.get("cache_creation_input_tokens") or 0)
    cache_read = int(usage.get("cache_read_input_tokens") or 0)
    output_tokens = int(usage.get("output_tokens") or 0)
    out({
        "model": message.get("model") or "",
        "input_tokens": input_tokens,
        "cache_creation_input_tokens": cache_creation,
        "cache_read_input_tokens": cache_read,
        "output_tokens": output_tokens,
        "context_tokens": input_tokens + cache_creation + cache_read,
        "timestamp": entry.get("timestamp"),
    })


def _iso_epoch(value):
    if not value:
        return None
    try:
        return datetime.datetime.fromisoformat(str(value).replace("Z", "+00:00")).timestamp()
    except Exception:
        return None


def _account_usage_payload():
    try:
        with open(CLAUDE_JSON, "r", encoding="utf-8") as handle:
            config = json.load(handle)
    except Exception:
        config = {}
    account = config.get("oauthAccount") or {}
    cached = config.get("cachedUsageUtilization") or {}
    utilization = cached.get("utilization") or {}
    five = utilization.get("five_hour") or {}
    week = utilization.get("seven_day") or {}

    def percent(entry):
        raw = entry.get("utilization")
        if raw is None:
            raw = entry.get("utilization_precise")
        try:
            return int(round(float(raw or 0)))
        except Exception:
            return 0

    plan_raw = account.get("organizationType") or ""
    plan = {
        "claude_pro": "Pro",
        "claude_max": "Max",
        "claude_team": "Team",
        "claude_enterprise": "Enterprise",
    }.get(plan_raw, plan_raw.replace("claude_", "").replace("_", " ").title())
    fetched = cached.get("fetchedAtMs")
    return {
        "email": account.get("emailAddress") or "",
        "plan": plan,
        "session_percent": percent(five),
        "session_resets_at": _iso_epoch(five.get("resets_at")),
        "week_percent": percent(week),
        "week_resets_at": _iso_epoch(week.get("resets_at")),
        "fetched_at": (float(fetched) / 1000.0) if fetched else None,
        "has_data": bool(five or week),
    }


def cmd_refresh_account_usage():
    payload = _account_usage_payload()
    env = {
        "HOME": HOME,
        "PATH": HOME + "/.local/bin:/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin",
        "LANG": "en_US.UTF-8",
        "LC_ALL": "en_US.UTF-8",
    }
    command = [
        "/bin/launchctl", "asuser", str(VM_UID),
        "/usr/bin/sudo", "-u", VM_USER, "/usr/bin/env", "HOME=" + HOME,
        CLAUDE_BIN, "-p", "/usage", "--no-session-persistence",
        "--output-format", "stream-json", "--verbose",
    ]
    limits = None
    failure = ""
    try:
        proc = subprocess.run(
            command, capture_output=True, text=True, timeout=60, env=env, cwd=HOME,
        )
        for line in (proc.stdout or "").splitlines():
            try:
                entry = json.loads(line)
            except Exception:
                continue
            report = entry.get("usage_report") or {}
            rate_limits = report.get("rate_limits") or {}
            if rate_limits.get("limits"):
                limits = rate_limits["limits"]
                break
        if limits is None and proc.returncode != 0:
            lines = (proc.stderr or "").strip().splitlines()
            failure = lines[-1][:240] if lines else "usage refresh failed"
    except Exception as exc:
        failure = str(exc)[:240]

    if limits:
        for limit in limits:
            kind = limit.get("kind") or ""
            group = limit.get("group") or ""
            try:
                percent = int(round(float(limit.get("percent") or 0)))
            except Exception:
                percent = 0
            resets = _iso_epoch(limit.get("resets_at"))
            if kind == "session" or group == "session":
                payload["session_percent"] = percent
                if resets is not None:
                    payload["session_resets_at"] = resets
            elif kind == "weekly_all" or group == "weekly":
                payload["week_percent"] = percent
                if resets is not None:
                    payload["week_resets_at"] = resets
        payload["has_data"] = True
        payload["fetched_at"] = time.time()
        payload.pop("error", None)
        payload.pop("stale", None)
    else:
        payload["stale"] = True
        if failure:
            payload["error"] = failure
    out(payload)


def main():
    if len(sys.argv) < 2:
        err("missing operation")
    op = sys.argv[1]
    args = sys.argv[2:]
    if op.startswith("b64:"):
        try:
            payload = json.loads(base64.b64decode(op[4:]).decode("utf-8"))
            op = payload.get("op", "")
            args = payload.get("args") or []
        except Exception as exc:
            err("bad arguments: %s" % exc)

    if op == "projects":
        cmd_projects()
    elif op == "sessions":
        cmd_sessions(args[0] if args else None)
    elif op == "active":
        out(active_sessions())
    elif op == "timeline" and args:
        cmd_timeline(args[0])
    elif op == "session_tail" and len(args) >= 2:
        cmd_session_tail(args[0], args[1])
    elif op == "session_usage" and args:
        cmd_session_usage(args[0])
    elif op == "refresh_account_usage":
        cmd_refresh_account_usage()
    elif op == "delete_session" and args:
        cmd_delete_session(args[0])
    elif op == "git_status" and args:
        cmd_git_status(args[0])
    elif op == "path_exists" and args:
        cmd_path_exists(args[0])
    elif op == "search" and args:
        cmd_search(args[0])
    elif op == "session_index":
        cmd_session_index()
    elif op == "session_summaries" and args:
        cmd_session_summaries(args)
    elif op == "fork_session_at" and len(args) >= 2:
        cmd_fork_session_at(args[0], args[1])
    elif op == "worktree_add" and len(args) >= 3:
        cmd_worktree_add(args[0], args[1], args[2])
    elif op == "capabilities":
        cmd_capabilities()
    elif op == "session_artifacts" and args:
        cmd_session_artifacts(args[0], args[1] if len(args) > 1 else "80")
    elif op == "artifact_read" and len(args) >= 2:
        cmd_artifact_read(
            args[0],
            args[1],
            args[2] if len(args) > 2 else "6291456",
        )
    else:
        err("unknown operation")


if __name__ == "__main__":
    main()

"""#
