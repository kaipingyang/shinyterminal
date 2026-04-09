# shinyterminal

Embed interactive terminal sessions inside Shiny applications using [xterm.js](https://xtermjs.org/). Works behind corporate proxies (Posit Workbench, Posit Connect) by routing all communication through Shiny's own WebSocket — no extra ports needed.

## Features

- Full PTY support: colors, cursor movement, tab completion, Ctrl+C, window resizing
- Supports any CLI tool: `bash`, `python3`, `claude`, etc.
- Multiple independent terminals in one app
- Proxy-friendly: single port, no external WebSocket server
- No pip dependencies — uses Python stdlib only

## Installation

```r
# install.packages("pak")
pak::pkg_install("kaipingyang/shinyterminal")
```

Or from source:

```r
R CMD INSTALL .
```

**System requirements:** Python 3 (standard library), Linux or macOS.

## Quick Start

```r
library(shiny)
library(shinyterminal)

ui <- fluidPage(
  terminal_ui("term1", height = "500px")
)

server <- function(input, output, session) {
  terminal_server("term1", cmd = "bash")
}

shinyApp(ui, server)
```

## Multiple Terminals

```r
library(shiny)
library(bslib)
library(shinyterminal)

ui <- page_navbar(
  title = "shinyterminal Demo",
  nav_panel("Bash",   terminal_ui("bash_term",   height = "calc(100vh - 100px)")),
  nav_panel("Claude", terminal_ui("claude_term",  height = "calc(100vh - 100px)")),
  nav_panel("Python", terminal_ui("python_term",  height = "calc(100vh - 100px)"))
)

server <- function(input, output, session) {
  terminal_server("bash_term",   cmd = "bash")
  terminal_server("claude_term", cmd = "claude")
  terminal_server("python_term", cmd = "python3")
}

shinyApp(ui, server)
```

## API

### `terminal_ui(id, height = "400px")`

Creates the terminal widget in the UI. `id` must match the corresponding `terminal_server()` call.

### `terminal_server(id, cmd = "bash", args = character(), workdir = getwd())`

Starts the terminal process on the server. Arguments:

| Param | Description |
|-------|-------------|
| `id` | Module namespace id |
| `cmd` | Executable to run (default: `"bash"`) |
| `args` | Character vector of arguments |
| `workdir` | Working directory (default: `getwd()`) |

## Architecture

Three-layer stack: **Browser (xterm.js)** ↔ **R (Shiny)** ↔ **Python PTY bridge** ↔ **CLI process**

```
Browser          Shiny WebSocket (single port)          Server
────────────────────────────────────────────────────────────
xterm.js   ◄──────────────────────────────────►   R (Shiny)
                                                      │
                                               processx pipes
                                                      │
                                               Python pty_bridge.py
                                                      │
                                                  PTY (forkpty)
                                                      │
                                               bash / python / claude
```

R cannot allocate PTYs directly, so a small Python bridge (`inst/python/pty_bridge.py`) uses `pty.openpty()` + `os.fork()` to create a real PTY. Data flows as base64-encoded lines over processx pipes. See [`inst/doc/architecture.md`](inst/doc/architecture.md) for full details.

## Limitations

- Linux / macOS only (requires POSIX `pty` module)
- Python 3 must be on `PATH`

## License

MIT
