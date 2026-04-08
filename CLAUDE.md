# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What This Is

`shinyterminal` is an R package that embeds interactive terminal sessions (bash, python, claude, etc.) inside Shiny apps using xterm.js. The key feature is that all communication routes through Shiny's own WebSocket — no extra ports needed — so it works behind corporate proxies (Posit Workbench / Posit Connect).

## Development Commands

```bash
# Install the package locally (from the repo root)
R CMD INSTALL .

# Generate documentation (after editing roxygen comments)
Rscript -e 'roxygen2::roxygenise()'

# Run the example app (must install package first)
Rscript example/app.R

# Run tests
Rscript -e 'testthat::test_local()'

# Check package (CRAN-style)
R CMD check .
```

## Architecture

Three-layer stack: **Browser (xterm.js)** ↔ **R Server (Shiny)** ↔ **Python PTY bridge** ↔ **CLI process**

- **R layer** (`R/terminal_module.R`, `R/pty_bridge.R`): Shiny module pattern with `terminal_ui()` + `terminal_server()` as the public API. The server uses `processx` to manage the Python bridge subprocess and polls output every 50ms via `invalidateLater()`.
- **Python layer** (`inst/python/pty_bridge.py`): Allocates a real PTY via `pty.openpty()` + `os.fork()`. This exists because R's `processx` cannot allocate PTYs. Uses stdlib only — no pip dependencies.
- **JS layer** (`inst/xterm/`): Vendored xterm.js + fit addon. Renders terminal output and captures keystrokes.

### R ↔ Python Protocol (line-based, newline-delimited over processx pipes)

| Direction | Format | Purpose |
|-----------|--------|---------|
| R → Python | `D:<base64>` | Terminal input (keystrokes) |
| R → Python | `R:<cols>,<rows>` | Resize terminal |
| Python → R | `D:<base64>` | Terminal output |
| Python → R | `X:<exit_code>` | Child process exited |

### Per-terminal state

Stored in `session$userData$.shinyterminal[[id]]` as a list with `proc` (processx handle) and `active` (boolean). Multiple independent terminals per app are supported.

### Python config

The bridge receives its command via env vars: `PTY_CMD`, `PTY_ARGS` (unit-separator `\x1f` delimited), `PTY_WORKDIR`.

## Key Constraints

- **Linux/macOS only** — depends on POSIX `pty` module and `os.fork()`
- **Python 3 required** at runtime (stdlib only, no pip install)
- The xterm.js files in `inst/xterm/` are vendored — update them by downloading new releases, not via npm
- `find_python()` searches `python3` then `python` on PATH, then hardcoded `/usr/bin/python3` and `/usr/local/bin/python3`
