#!/usr/bin/env python3
"""Standalone test for vm_pty_helper.py through prlctl (no Swift involved)."""
import base64
import json
import os
import select
import struct
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
HELPER = open(os.path.join(HERE, "vm_pty_helper.py"), "rb").read()
BOOTSTRAP = "exec(__import__('base64').b64decode(__import__('sys').argv[1]))"
PLR = "/usr/local/bin/prlctl"
VM_UID = os.environ.get("CLAUDE_PANEL_VM_UID", str(os.getuid()))
VM_USER = os.environ.get("CLAUDE_PANEL_VM_USER", os.environ.get("USER", "user"))
GUEST_HOME = os.environ.get("CLAUDE_PANEL_GUEST_HOME", "/Users/" + VM_USER)


def b64(data: bytes) -> str:
    return base64.b64encode(data).decode("ascii")


def frame(kind: int, payload: bytes = b"") -> bytes:
    return bytes([kind]) + struct.pack(">I", len(payload)) + payload


def resize(rows: int, cols: int) -> bytes:
    return frame(2, struct.pack(">HH", rows, cols))


def data(payload: bytes) -> bytes:
    return frame(1, payload)


def run(cmd, cwd=GUEST_HOME, rows=30, cols=100, send=b"", timeout=15):
    config = {
        "cmd": cmd,
        "cwd": cwd,
        "rows": rows,
        "cols": cols,
        "env": {
            "HOME": GUEST_HOME,
            "USER": VM_USER,
            "LOGNAME": VM_USER,
            "PATH": GUEST_HOME + "/.local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
            "TERM": "xterm-256color",
            "LANG": "en_US.UTF-8",
            "LC_ALL": "en_US.UTF-8",
        },
    }
    bootstrap = 'exec(__import__("base64").b64decode(__import__("sys").argv[1]))'
    payload = "/usr/bin/python3 -c '{}' {} {}".format(
        bootstrap, b64(HELPER), b64(json.dumps(config).encode())
    )
    guest_arg = '"%s"' % payload.replace('"', '\\"')
    args = [
        PLR, "exec", "macOS",
        "/bin/launchctl", "asuser", VM_UID,
        "/usr/bin/su", VM_USER, "-c", guest_arg,
    ]
    proc = subprocess.Popen(
        args, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE
    )
    proc.stdin.write(resize(rows, cols))
    proc.stdin.flush()
    if send:
        proc.stdin.write(data(send))
        proc.stdin.flush()
    out = b""
    err = b""
    deadline = time.time() + timeout
    while time.time() < deadline:
        r, _, _ = select.select(
            [proc.stdout.fileno(), proc.stderr.fileno()], [], [], 0.2
        )
        if proc.stdout.fileno() in r:
            chunk = proc.stdout.read1(65536)
            if chunk:
                out += chunk
        if proc.stderr.fileno() in r:
            chunk = proc.stderr.read1(65536)
            if chunk:
                err += chunk
        if proc.poll() is not None and not r:
            break
    if proc.poll() is None:
        proc.stdin.write(frame(3))
        proc.stdin.flush()
        try:
            proc.wait(timeout=5)
        except subprocess.TimeoutExpired:
            proc.kill()
    return out, err, proc.returncode


def main():
    out, err, code = run(
        ["/bin/zsh", "-c", "echo HELPER_OK; /bin/stty size; exit"]
    )
    print("=== size test rc=%s ===" % code)
    print(out.decode("utf-8", "replace"))
    print("stderr:", err.decode("utf-8", "replace"))
    assert "HELPER_OK" in out.decode("utf-8", "replace"), "no HELPER_OK"
    assert "30 100" in out.decode("utf-8", "replace"), "initial size wrong"

    out, err, code = run(
        ["/bin/cat"], send="中文-test\n".encode("utf-8"), timeout=8
    )
    print("=== data test rc=%s ===" % code)
    print(out.decode("utf-8", "replace"))
    print("stderr:", err.decode("utf-8", "replace"))
    assert "中文-test" in out.decode("utf-8", "replace"), "data not echoed"
    print("ALL OK")


if __name__ == "__main__":
    main()
