#' Terminal UI Module
#'
#' Creates an interactive terminal widget using xterm.js.
#'
#' @param id Module namespace id
#' @param height CSS height of the terminal (default "400px")
#'
#' @return A Shiny UI tag list
#' @export
#'
#' @examples
#' \dontrun{
#' library(shiny)
#' ui <- fluidPage(
#'   terminal_ui("term1", height = "500px")
#' )
#' server <- function(input, output, session) {
#'   terminal_server("term1", cmd = "bash")
#' }
#' shinyApp(ui, server)
#' }
terminal_ui <- function(id, height = "400px") {
  ns <- shiny::NS(id)

  # xterm.js resources from inst/xterm/
  xterm_css <- system.file("xterm", "xterm.css", package = "shinyterminal")
  xterm_js <- system.file("xterm", "xterm.js", package = "shinyterminal")
  xterm_fit_js <- system.file("xterm", "xterm-addon-fit.js", package = "shinyterminal")

  # Register resource path so Shiny can serve the files
  shiny::addResourcePath("shinyterminal-xterm",
    system.file("xterm", package = "shinyterminal"))

  container_id <- ns("container")
  term_id <- ns("term")

  htmltools::tagList(
    # xterm.js dependencies
    htmltools::singleton(htmltools::tagList(
      htmltools::tags$link(rel = "stylesheet", href = "shinyterminal-xterm/xterm.css"),
      htmltools::tags$script(src = "shinyterminal-xterm/xterm.js"),
      htmltools::tags$script(src = "shinyterminal-xterm/xterm-addon-fit.js")
    )),

    # Terminal container
    htmltools::tags$div(
      id = container_id,
      style = paste0(
        "width:100%; height:", height, "; background-color:#1e1e1e;"
      )
    ),

    # Initialization script
    htmltools::tags$script(htmltools::HTML(sprintf('
      (function() {
        var containerId = "%s";
        var termId = "%s";
        var inputId = "%s";
        var resizeId = "%s";
        var initId = "%s";
        var restartId = "%s";
        var msgChannel = "shinyterminal_output_" + termId;

        // Global registry
        if (!window._shinyterminals) window._shinyterminals = {};

        function b64toBytes(b64) {
          var bin = atob(b64);
          var bytes = new Uint8Array(bin.length);
          for (var i = 0; i < bin.length; i++) {
            bytes[i] = bin.charCodeAt(i);
          }
          return bytes;
        }

        function doInit() {
          if (window._shinyterminals[termId]) return;
          var container = document.getElementById(containerId);
          if (!container) return;

          var term = new Terminal({
            cursorBlink: true,
            fontSize: 14,
            fontFamily: "Menlo, Monaco, \\"Courier New\\", monospace",
            theme: { background: "#1e1e1e", foreground: "#d4d4d4" },
            allowProposedApi: true,
            scrollback: 1000
          });

          var fitAddon = new FitAddon.FitAddon();
          term.loadAddon(fitAddon);
          term.open(container);
          fitAddon.fit();

          var _exited = false;

          term.onData(function(data) {
            if (_exited) {
              // Process exited: Enter key restarts
              if (data === "\\r") {
                _exited = false;
                Shiny.setInputValue(restartId, Math.random(), {priority: "event"});
              }
              return;
            }
            Shiny.setInputValue(inputId, btoa(data), {priority: "event"});
          });

          term.onResize(function(size) {
            Shiny.setInputValue(resizeId,
              {cols: size.cols, rows: size.rows}, {priority: "event"});
          });

          Shiny.addCustomMessageHandler(msgChannel, function(msg) {
            if (msg.type === "data") {
              term.write(b64toBytes(msg.data));
            } else if (msg.type === "exit") {
              _exited = true;
              term.write("\\r\\n\\x1b[33m[Process exited. Press Enter to restart...]\\x1b[0m\\r\\n");
            } else if (msg.type === "restart") {
              _exited = false;
              term.clear();
              term.reset();
            } else if (msg.type === "heartbeat") {
              // keepalive — no-op
            }
          });

          var resizeObserver = new ResizeObserver(function(entries) {
            // Only fit when container has non-zero dimensions
            // (hidden tabs report 0 width/height)
            var rect = entries[0].contentRect;
            if (rect.width > 0 && rect.height > 0) {
              fitAddon.fit();
            }
          });
          resizeObserver.observe(container);

          // Re-fit when a hidden tab becomes visible (e.g., bslib nav_panel)
          var visObserver = new IntersectionObserver(function(entries) {
            if (entries[0].isIntersecting) {
              setTimeout(function() { fitAddon.fit(); }, 50);
            }
          });
          visObserver.observe(container);

          window._shinyterminals[termId] = {term: term, fitAddon: fitAddon};

          // Signal R to start the process
          Shiny.setInputValue(initId, Math.random(), {priority: "event"});

          setTimeout(function() { fitAddon.fit(); }, 100);
        }

        // Init when Shiny is connected
        if (window.Shiny && Shiny.shinyapp && Shiny.shinyapp.isConnected()) {
          setTimeout(doInit, 200);
        } else {
          $(document).on("shiny:connected", function() {
            setTimeout(doInit, 200);
          });
        }
      })();
    ',
      container_id,
      id,  # termId = raw module id (unique per instance)
      ns("input"),
      ns("resize"),
      ns("init"),
      ns("restart")
    )))
  )
}


#' Terminal Server Module
#'
#' Manages the terminal process lifecycle: starts the command in a PTY,
#' polls for output, and handles user input.
#'
#' @param id Module namespace id (must match the id used in `terminal_ui`)
#' @param cmd Command to run (default "bash"). Can be any executable.
#' @param args Character vector of arguments to pass to the command.
#' @param workdir Working directory for the command (default: current directory).
#'
#' @return NULL (called for side effects)
#' @export
#'
#' @examples
#' \dontrun{
#' # Embed a bash terminal
#' terminal_server("term1", cmd = "bash")
#'
#' # Embed Claude Code
#' terminal_server("term1", cmd = "claude", workdir = "/path/to/project")
#'
#' # Embed Python REPL
#' terminal_server("term1", cmd = "python3")
#' }
terminal_server <- function(id, cmd = "bash", args = character(), workdir = getwd()) {
  shiny::moduleServer(id, function(input, output, session) {

    # Start terminal when JS signals init
    shiny::observeEvent(input$init, {
      pty_start(session, id, cmd = cmd, args = args, workdir = workdir)
    })

    # Handle restart request from browser
    shiny::observeEvent(input$restart, {
      msg_channel <- paste0("shinyterminal_output_", id)
      session$sendCustomMessage(msg_channel, list(type = "restart"))
      pty_restart(session, id)
    })

    # Handle terminal input from browser
    shiny::observeEvent(input$input, {
      pty_write(session, id, input$input)
    })

    # Handle terminal resize from browser
    shiny::observeEvent(input$resize, {
      pty_resize(session, id, input$resize$cols, input$resize$rows)
    })

    # Cleanup on session end
    session$onSessionEnded(function() {
      pty_stop(session, id)
    })
  })
}
