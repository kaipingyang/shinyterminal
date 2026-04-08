# shinyterminal Architecture

## Overview

shinyterminal embeds interactive terminal sessions inside Shiny applications.
All communication routes through Shiny's own WebSocket, requiring no additional
ports — making it work behind corporate proxies like Posit Workbench and Posit Connect.

## Technical Flow

```
┌─────────────────────────────────────────────────────────┐
│                    Browser (User)                        │
│                                                         │
│  ┌─────────────────────────────────────────────────┐    │
│  │              xterm.js Terminal Widget             │    │
│  │  ┌──────────┐  ┌───────────┐  ┌──────────────┐  │    │
│  │  │ Keyboard  │  │ Render    │  │ Window       │  │    │
│  │  │ Input     │  │ Output    │  │ Resize       │  │    │
│  │  └────┬─────┘  └─────▲─────┘  └──────┬───────┘  │    │
│  │       │              │               │           │    │
│  └───────┼──────────────┼───────────────┼───────────┘    │
│          │ btoa()       │ b64toBytes()  │               │
│          ▼              │               ▼               │
│   Shiny.setInputValue   │    Shiny.setInputValue        │
│    ("terminal_input")   │     ("terminal_resize")       │
└──────────┬──────────────┼───────────────┬───────────────┘
           │              │               │
     ══════╪══════════════╪═══════════════╪════════════════
       Corporate Proxy (Posit Workbench / Connect)
       Only proxies Shiny's own port — no extra ports needed
     ══════╪══════════════╪═══════════════╪════════════════
           │              │               │
     Shiny WebSocket (bidirectional, single port)
           │              │               │
┌──────────┼──────────────┼───────────────┼───────────────┐
│          ▼              │               ▼               │
│  ┌─────────────────────────────────────────────────┐    │
│  │              R Server (Shiny)                    │    │
│  │                                                  │    │
│  │  observeEvent       sendCustomMessage            │    │
│  │  (input$input) ──┐  ("terminal_output") ◄──┐     │    │
│  │                  │                         │     │    │
│  │  observeEvent    │  invalidateLater(50ms)  │     │    │
│  │  (input$resize)─┐│  poll stdout ──────────►│     │    │
│  │                 ││                               │    │
│  │  pty_write()  ◄─┘│  pty_poll_start()             │    │
│  │  pty_resize() ◄──┘                               │    │
│  └─────────┬────────────────────▲───────────────────┘    │
│            │                    │                        │
│      processx                processx                    │
│      write_input()           read_output_lines()         │
│      (stdin pipe)            (stdout pipe)                │
│            │                    │                        │
│  ┌─────────▼────────────────────┴───────────────────┐    │
│  │         Python pty_bridge.py                      │    │
│  │                                                   │    │
│  │  stdin ──► base64 decode ──► os.write(master_fd)  │    │
│  │  stdout ◄── base64 encode ◄── os.read(master_fd)  │    │
│  │  "R:cols,rows" ──► set_winsize() + SIGWINCH       │    │
│  │                                                   │    │
│  │         master_fd (PTY master)                    │    │
│  └─────────────────────┬────────────────────────────┘    │
│                        │                                 │
│                  PTY (pseudo-terminal)                    │
│                        │                                 │
│  ┌─────────────────────▼────────────────────────────┐    │
│  │         CLI Process (claude / bash / python)      │    │
│  │                                                   │    │
│  │  Full interactive terminal:                       │    │
│  │  colors, cursor, tab completion, Ctrl+C, etc.     │    │
│  └───────────────────────────────────────────────────┘    │
│                                                          │
│                    Linux Server                          │
└──────────────────────────────────────────────────────────┘
```

## Data Flow Protocol

All data between R and Python uses a line-based, newline-delimited protocol:

| Direction | Format | Description |
|-----------|--------|-------------|
| R → Python | `D:<base64>` | Terminal input (keystrokes) |
| R → Python | `R:<cols>,<rows>` | Resize terminal |
| Python → R | `D:<base64>` | Terminal output (rendered text) |
| Python → R | `X:<exit_code>` | Child process exited |

Base64 encoding ensures binary-safe transport over processx text pipes.

## Why Python?

R's `processx` does not support PTY (pseudo-terminal) allocation.
Interactive CLI tools like Claude Code require a PTY for:
- ANSI color codes and cursor movement
- Line editing (arrow keys, backspace)
- Signal handling (Ctrl+C, Ctrl+Z)
- Terminal size awareness (SIGWINCH)

Python's `pty` module (stdlib, no pip install needed) provides `forkpty()`
which allocates a real PTY. This is the only component that cannot be
implemented in pure R without writing a C extension.

### Future: Pure R (no Python)

To remove the Python dependency, a C extension calling `forkpty()` could
replace `pty_bridge.py`. This would make the package CRAN-compatible.

## Key Design Decisions

1. **50ms polling** — `invalidateLater(50)` gives responsive-feeling updates
   while keeping CPU usage low. Imperceptible latency for interactive typing.

2. **Base64 encoding** — Avoids binary framing issues over processx text pipes.
   Small overhead (~33%) is negligible for terminal I/O volumes.

3. **Shiny Module pattern** — `terminal_ui()` + `terminal_server()` follows
   standard Shiny conventions. Multiple independent terminals in one app.

4. **No extra ports** — Everything routes through Shiny's httpuv WebSocket.
   This is the key feature that makes it work behind enterprise proxies.
