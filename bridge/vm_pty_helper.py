import errno
import fcntl
import json
import os
import pty
import select
import signal
import struct
import sys
import termios

# Frame protocol (host -> helper on stdin):
#   0x01 data    : payload = user keystrokes
#   0x02 resize  : payload = big-endian uint16 rows, uint16 cols
#   0x03 close   : payload empty
# Helper -> host stdout: raw terminal output.

config = json.loads(
    __import__("base64").b64decode(sys.argv[2]).decode("utf-8")
)
command = config["cmd"]
cwd = config.get("cwd") or os.environ.get("HOME") or "/"
rows = int(config.get("rows", 24))
cols = int(config.get("cols", 80))
env = os.environ.copy()
env.update(config.get("env") or {})

pid, master = pty.fork()
if pid == 0:
    try:
        os.chdir(cwd)
        os.execvpe(command[0], command, env)
    except Exception as exc:  # noqa: BLE001
        try:
            os.write(2, ("vm-pty-helper: exec failed: %s\n" % exc).encode())
        finally:
            os._exit(127)


def set_size(new_rows, new_cols):
    try:
        fcntl.ioctl(
            master,
            termios.TIOCSWINSZ,
            struct.pack("HHHH", int(new_rows), int(new_cols), 0, 0),
        )
        os.kill(pid, signal.SIGWINCH)
    except Exception:  # noqa: BLE001
        pass


set_size(rows, cols)

stdin_fd = sys.stdin.buffer.fileno()
stdout = sys.stdout.buffer


def read_exact(count):
    chunks = []
    remaining = count
    while remaining > 0:
        chunk = os.read(stdin_fd, remaining)
        if not chunk:
            raise EOFError
        chunks.append(chunk)
        remaining -= len(chunk)
    return b"".join(chunks)


while True:
    try:
        ready, _, _ = select.select([stdin_fd, master], [], [])
    except InterruptedError:
        continue

    if stdin_fd in ready:
        try:
            frame_type = read_exact(1)
            length = struct.unpack(">I", read_exact(4))[0]
            payload = read_exact(length) if length else b""
        except EOFError:
            break
        if frame_type == b"\x01":
            offset = 0
            while offset < len(payload):
                try:
                    offset += os.write(master, payload[offset:])
                except OSError:
                    break
        elif frame_type == b"\x02" and len(payload) == 4:
            new_rows, new_cols = struct.unpack(">HH", payload)
            set_size(new_rows, new_cols)
        elif frame_type == b"\x03":
            break

    if master in ready:
        try:
            data = os.read(master, 65536)
        except OSError as exc:
            if exc.errno == errno.EIO:
                break
            raise
        if not data:
            break
        try:
            stdout.write(data)
            stdout.flush()
        except BrokenPipeError:
            break

try:
    os.kill(pid, signal.SIGHUP)
except Exception:  # noqa: BLE001
    pass
try:
    os.waitpid(pid, 0)
except Exception:  # noqa: BLE001
    pass
