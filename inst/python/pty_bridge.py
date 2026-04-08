#!/usr/bin/env python3
"""
PTY Bridge for shinyterminal R package.
Bridges a PTY-attached process with stdin/stdout using base64-encoded protocol.

Configuration via environment variables:
  PTY_CMD      - Command to run (default: /bin/bash)
  PTY_ARGS     - Arguments separated by \\x1f (unit separator)
  PTY_WORKDIR  - Working directory (default: current)

Protocol (line-based, newline-delimited):
  stdin:  D:<base64_data>   - terminal input data
          R:<cols>,<rows>   - resize terminal
  stdout: D:<base64_data>   - terminal output data
          X:<exit_code>     - child process exited
"""

import os
import sys
import pty
import select
import base64
import fcntl
import struct
import termios
import signal
import errno

# Read configuration from environment
CMD = os.environ.get("PTY_CMD", "/bin/bash")
ARGS_RAW = os.environ.get("PTY_ARGS", "")
WORKDIR = os.environ.get("PTY_WORKDIR", os.getcwd())
CHUNK_SIZE = 4096

# Parse arguments (separated by unit separator \x1f)
CMD_ARGS = [a for a in ARGS_RAW.split("\x1f") if a] if ARGS_RAW else []


def set_nonblocking(fd):
    flags = fcntl.fcntl(fd, fcntl.F_GETFL)
    fcntl.fcntl(fd, fcntl.F_SETFL, flags | os.O_NONBLOCK)


def set_winsize(fd, cols, rows):
    winsize = struct.pack("HHHH", rows, cols, 0, 0)
    fcntl.ioctl(fd, termios.TIOCSWINSZ, winsize)


def write_output(data):
    encoded = base64.b64encode(data).decode("ascii")
    sys.stdout.write(f"D:{encoded}\n")
    sys.stdout.flush()


def write_exit(code):
    sys.stdout.write(f"X:{code}\n")
    sys.stdout.flush()


def main():
    master_fd, slave_fd = pty.openpty()
    set_winsize(master_fd, 120, 40)

    pid = os.fork()

    if pid == 0:
        # Child process
        os.close(master_fd)
        os.setsid()
        fcntl.ioctl(slave_fd, termios.TIOCSCTTY, 0)

        os.dup2(slave_fd, 0)
        os.dup2(slave_fd, 1)
        os.dup2(slave_fd, 2)
        if slave_fd > 2:
            os.close(slave_fd)

        env = os.environ.copy()
        env["TERM"] = "xterm-256color"
        env["COLORTERM"] = "truecolor"
        # Ensure UTF-8 locale for proper character encoding (including Chinese input)
        if "LANG" not in env or not env["LANG"].endswith("UTF-8"):
            env["LANG"] = "en_US.UTF-8"
        env["LC_ALL"] = env["LANG"]

        # Change to working directory
        try:
            os.chdir(WORKDIR)
        except OSError:
            pass

        # Build argv
        argv = [CMD] + CMD_ARGS

        # Try execvpe (searches PATH)
        try:
            os.execvpe(CMD, argv, env)
        except OSError as e:
            sys.stderr.write(f"Failed to exec {CMD}: {e}\n")
            sys.exit(127)

    # Parent process
    os.close(slave_fd)
    set_nonblocking(master_fd)
    set_nonblocking(sys.stdin.fileno())

    stdin_buf = ""

    def handle_sigchld(signum, frame):
        pass

    signal.signal(signal.SIGCHLD, handle_sigchld)

    try:
        while True:
            # Check if child is still alive
            try:
                wpid, status = os.waitpid(pid, os.WNOHANG)
                if wpid != 0:
                    exit_code = os.WEXITSTATUS(status) if os.WIFEXITED(status) else -1
                    try:
                        remaining = os.read(master_fd, CHUNK_SIZE)
                        if remaining:
                            write_output(remaining)
                    except OSError:
                        pass
                    write_exit(exit_code)
                    break
            except ChildProcessError:
                write_exit(-1)
                break

            try:
                rlist, _, _ = select.select([master_fd, sys.stdin], [], [], 0.05)
            except (select.error, ValueError):
                break

            # Read from PTY master (command output)
            if master_fd in rlist:
                try:
                    data = os.read(master_fd, CHUNK_SIZE)
                    if data:
                        write_output(data)
                    else:
                        write_exit(0)
                        break
                except OSError as e:
                    if e.errno == errno.EIO:
                        write_exit(0)
                        break
                    elif e.errno != errno.EAGAIN:
                        raise

            # Read from stdin (R input)
            if sys.stdin in rlist:
                try:
                    chunk = os.read(sys.stdin.fileno(), CHUNK_SIZE)
                    if not chunk:
                        break
                    stdin_buf += chunk.decode("utf-8", errors="replace")

                    while "\n" in stdin_buf:
                        line, stdin_buf = stdin_buf.split("\n", 1)
                        line = line.strip()

                        if line.startswith("D:"):
                            raw = base64.b64decode(line[2:])
                            os.write(master_fd, raw)
                        elif line.startswith("R:"):
                            parts = line[2:].split(",")
                            if len(parts) == 2:
                                try:
                                    cols, rows = int(parts[0]), int(parts[1])
                                    set_winsize(master_fd, cols, rows)
                                    os.kill(pid, signal.SIGWINCH)
                                except (ValueError, OSError):
                                    pass

                except OSError as e:
                    if e.errno != errno.EAGAIN:
                        break

    except KeyboardInterrupt:
        pass
    finally:
        try:
            os.kill(pid, signal.SIGTERM)
        except OSError:
            pass
        try:
            os.close(master_fd)
        except OSError:
            pass


if __name__ == "__main__":
    main()
