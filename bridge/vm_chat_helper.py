import base64
import json
import os
import signal
import subprocess
import sys
import threading

config = json.loads(base64.b64decode(sys.argv[2]).decode("utf-8"))
os.chdir(config["cwd"])
env = os.environ.copy()
env.update(config.get("env") or {})
cmd = config["cmd"]

cancelled = threading.Event()


def watch_stdin():
    try:
        for line in sys.stdin.buffer:
            if line.strip().lower() == b"cancel":
                break
    except Exception:
        pass
    cancelled.set()


threading.Thread(target=watch_stdin, daemon=True).start()

proc = subprocess.Popen(
    cmd,
    env=env,
    stdin=subprocess.DEVNULL,
    start_new_session=True,
)


def terminate():
    try:
        os.killpg(proc.pid, signal.SIGTERM)
    except Exception:
        pass
    try:
        proc.wait(timeout=3)
        return
    except Exception:
        pass
    try:
        os.killpg(proc.pid, signal.SIGKILL)
    except Exception:
        pass
    try:
        proc.wait(timeout=2)
    except Exception:
        pass


while True:
    try:
        code = proc.wait(timeout=0.5)
        break
    except subprocess.TimeoutExpired:
        if cancelled.is_set():
            terminate()
            sys.exit(130)

sys.exit(code)
