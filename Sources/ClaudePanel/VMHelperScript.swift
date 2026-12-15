let vmHelperPython = #"""
import errno
import fcntl
import hashlib
import json
import os
import pty
import select
import signal
import socket
import struct
import sys
import termios
import time

# Frame protocol for the PTY client/owner:
#   0x01 data, 0x02 resize (rows u16, cols u16), 0x03 detach
# Owner -> client: raw terminal bytes.
DATA, RESIZE, DETACH = b"\x01", b"\x02", b"\x03"


def b64_config():
    return json.loads(__import__("base64").b64decode(sys.argv[2]).decode("utf-8"))


def socket_path(key):
    digest = hashlib.sha256(key.encode("utf-8")).hexdigest()[:24]
    return "/tmp/claude-panel-pty-%d-%s.sock" % (os.getuid(), digest)


def read_exact_fd(fd, count):
    chunks, remaining = [], count
    while remaining > 0:
        chunk = os.read(fd, remaining)
        if not chunk:
            raise EOFError
        chunks.append(chunk)
        remaining -= len(chunk)
    return b"".join(chunks)


def read_exact_socket(sock, count):
    chunks, remaining = [], count
    while remaining > 0:
        chunk = sock.recv(remaining)
        if not chunk:
            raise EOFError
        chunks.append(chunk)
        remaining -= len(chunk)
    return b"".join(chunks)


def read_frame_fd(fd):
    kind = read_exact_fd(fd, 1)
    length = struct.unpack(">I", read_exact_fd(fd, 4))[0]
    return kind, read_exact_fd(fd, length) if length else b""


def read_frame_socket(sock):
    kind = read_exact_socket(sock, 1)
    length = struct.unpack(">I", read_exact_socket(sock, 4))[0]
    return kind, read_exact_socket(sock, length) if length else b""


def set_size(master, pid, rows, cols):
    try:
        fcntl.ioctl(
            master,
            termios.TIOCSWINSZ,
            struct.pack("HHHH", int(rows), int(cols), 0, 0),
        )
        os.kill(pid, signal.SIGWINCH)
    except Exception:
        pass


def spawn(config):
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
        except Exception as exc:
            try:
                os.write(2, ("vm-pty-helper: exec failed: %s\n" % exc).encode())
            finally:
                os._exit(127)
    set_size(master, pid, rows, cols)
    return pid, master


def run_client(sock, stdin_fd, stdout):
    try:
        while True:
            ready, _, _ = select.select([stdin_fd, sock], [], [])
            if stdin_fd in ready:
                try:
                    kind, payload = read_frame_fd(stdin_fd)
                except EOFError:
                    break
                try:
                    sock.sendall(kind + struct.pack(">I", len(payload)) + payload)
                except OSError:
                    break
                if kind == DETACH:
                    break
            if sock in ready:
                try:
                    data = sock.recv(65536)
                except OSError:
                    break
                if not data:
                    break
                try:
                    stdout.write(data)
                    stdout.flush()
                except (BrokenPipeError, OSError):
                    break
    finally:
        try:
            sock.close()
        except OSError:
            pass


def run_owner(listener, config, stdin_fd, stdout):
    pid, master = spawn(config)
    clients = []
    owner_active = True
    path = listener.getsockname()
    try:
        while True:
            watch = [master, listener]
            if owner_active:
                watch.append(stdin_fd)
            watch.extend(clients)
            try:
                ready, _, _ = select.select(watch, [], [])
            except InterruptedError:
                continue

            if listener in ready:
                try:
                    client, _ = listener.accept()
                    clients.append(client)
                except OSError:
                    pass

            if owner_active and stdin_fd in ready:
                try:
                    kind, payload = read_frame_fd(stdin_fd)
                except EOFError:
                    owner_active = False
                    if not clients:
                        break
                    continue
                if kind == DATA:
                    offset = 0
                    while offset < len(payload):
                        try:
                            offset += os.write(master, payload[offset:])
                        except OSError:
                            break
                elif kind == RESIZE and len(payload) == 4:
                    rows, cols = struct.unpack(">HH", payload)
                    set_size(master, pid, rows, cols)
                elif kind == DETACH:
                    owner_active = False
                    if not clients:
                        break

            for client in list(clients):
                if client not in ready:
                    continue
                try:
                    kind, payload = read_frame_socket(client)
                except (EOFError, OSError):
                    clients.remove(client)
                    try:
                        client.close()
                    except OSError:
                        pass
                    continue
                if kind == DATA:
                    offset = 0
                    while offset < len(payload):
                        try:
                            offset += os.write(master, payload[offset:])
                        except OSError:
                            break
                elif kind == RESIZE and len(payload) == 4:
                    rows, cols = struct.unpack(">HH", payload)
                    set_size(master, pid, rows, cols)
                elif kind == DETACH:
                    clients.remove(client)
                    try:
                        client.close()
                    except OSError:
                        pass

            if master in ready:
                try:
                    data = os.read(master, 65536)
                except OSError as exc:
                    if exc.errno == errno.EIO:
                        break
                    raise
                if not data:
                    break
                if owner_active:
                    try:
                        stdout.write(data)
                        stdout.flush()
                    except (BrokenPipeError, OSError):
                        owner_active = False
                for client in list(clients):
                    try:
                        client.sendall(data)
                    except OSError:
                        clients.remove(client)
                        try:
                            client.close()
                        except OSError:
                            pass

            if not owner_active and not clients:
                break
    finally:
        try:
            os.kill(pid, signal.SIGHUP)
        except Exception:
            pass
        try:
            os.waitpid(pid, 0)
        except Exception:
            pass
        for client in clients:
            try:
                client.close()
            except OSError:
                pass
        try:
            os.unlink(path)
        except OSError:
            pass


def main():
    config = b64_config()
    key = config.get("broker_key")
    stdin_fd = sys.stdin.buffer.fileno()
    stdout = sys.stdout.buffer

    if not key:
        # Backward-compatible direct PTY mode.
        pid, master = spawn(config)
        try:
            while True:
                ready, _, _ = select.select([stdin_fd, master], [], [])
                if stdin_fd in ready:
                    try:
                        kind, payload = read_frame_fd(stdin_fd)
                    except EOFError:
                        break
                    if kind == DATA:
                        offset = 0
                        while offset < len(payload):
                            try:
                                offset += os.write(master, payload[offset:])
                            except OSError:
                                break
                    elif kind == RESIZE and len(payload) == 4:
                        rows, cols = struct.unpack(">HH", payload)
                        set_size(master, pid, rows, cols)
                    elif kind == DETACH:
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
        finally:
            try:
                os.kill(pid, signal.SIGHUP)
            except Exception:
                pass
            try:
                os.waitpid(pid, 0)
            except Exception:
                pass
        return

    path = socket_path(key)
    send_text = config.get("send_text")
    sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    try:
        sock.connect(path)
        if send_text is not None:
            payload = ("\x1b[200~" + str(send_text) + "\x1b[201~\r").encode("utf-8")
            sock.sendall(DATA + struct.pack(">I", len(payload)) + payload)
            sock.close()
            return
        run_client(sock, stdin_fd, stdout)
        return
    except OSError:
        try:
            sock.close()
        except OSError:
            pass

    if send_text is not None:
        print("shared PTY session is not running", file=sys.stderr)
        sys.exit(3)

    if config.get("attach_only"):
        print("shared PTY session is not running", file=sys.stderr)
        sys.exit(2)

    # Become the owner. Retry once if another helper won the race.
    for attempt in range(2):
        listener = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        try:
            try:
                os.unlink(path)
            except OSError:
                pass
            listener.bind(path)
            os.chmod(path, 0o600)
            listener.listen(8)
            run_owner(listener, config, stdin_fd, stdout)
            return
        except OSError:
            try:
                listener.close()
            except OSError:
                pass
            if attempt == 0:
                time.sleep(0.15)
                retry = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
                try:
                    retry.connect(path)
                    run_client(retry, stdin_fd, stdout)
                    return
                except OSError:
                    try:
                        retry.close()
                    except OSError:
                        pass
                continue
            raise


if __name__ == "__main__":
    main()

"""#
