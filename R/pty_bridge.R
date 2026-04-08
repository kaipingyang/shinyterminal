#' @importFrom processx process
#' @importFrom jsonlite base64_enc base64_dec
NULL

#' Find Python 3 binary
#' @return Path to python3 executable
#' @keywords internal
find_python <- function() {
  # Check common locations
  candidates <- c(
    Sys.which("python3"),
    Sys.which("python"),
    "/usr/bin/python3",
    "/usr/local/bin/python3"
  )
  candidates <- candidates[nzchar(candidates)]

  for (p in candidates) {
    if (file.exists(p)) return(p)
  }

  stop(
    "Python 3 not found. shinyterminal requires Python 3 with the `pty` module ",
    "(standard library on Linux/macOS).",
    call. = FALSE
  )
}

#' Get path to pty_bridge.py script
#' @return Absolute path to the bundled pty_bridge.py
#' @keywords internal
pty_bridge_script <- function() {
  system.file("python", "pty_bridge.py", package = "shinyterminal", mustWork = TRUE)
}

#' Start a PTY-bridged process
#'
#' Launches the Python pty_bridge.py script which creates a pseudo-terminal
#' and runs the specified command inside it.
#'
#' @param session Shiny session object
#' @param id Terminal instance id (e.g., "term1")
#' @param cmd Command to run (e.g., "bash", "claude", "python3")
#' @param args Character vector of arguments to pass to cmd
#' @param workdir Working directory for the command
#' @return The processx process object (invisibly)
#' @keywords internal
pty_start <- function(session, id, cmd = "bash", args = character(), workdir = getwd()) {
  python_bin <- find_python()
  bridge_script <- pty_bridge_script()

  # Pass command config via environment variables
  env <- c(
    "current",
    PTY_CMD = cmd,
    PTY_ARGS = paste(args, collapse = "\x1f"),  # unit separator
    PTY_WORKDIR = workdir
  )

  proc <- processx::process$new(
    command = python_bin,
    args = c(bridge_script),
    stdin = "|",
    stdout = "|",
    stderr = "|",
    env = env,
    supervise = TRUE
  )

  # Store per-terminal state
  if (is.null(session$userData$.shinyterminal)) {
    session$userData$.shinyterminal <- list()
  }
  session$userData$.shinyterminal[[id]] <- list(
    proc = proc,
    active = TRUE,
    cmd = cmd,
    args = args,
    workdir = workdir
  )

  # Start polling for output
  pty_poll_start(session, id)

  invisible(proc)
}

#' Poll terminal output and send to browser
#' @param session Shiny session object
#' @param id Terminal instance id
#' @keywords internal
pty_poll_start <- function(session, id) {
  msg_channel <- paste0("shinyterminal_output_", id)
  heartbeat_counter <- 0L

  shiny::observe({
    shiny::invalidateLater(50, session)

    term <- session$userData$.shinyterminal[[id]]
    if (is.null(term) || !isTRUE(term$active)) return()

    proc <- term$proc
    if (!proc$is_alive()) {
      session$userData$.shinyterminal[[id]]$active <- FALSE
      session$sendCustomMessage(msg_channel,
        list(type = "exit", data = ""))
      return()
    }

    had_output <- FALSE
    tryCatch({
      poll_result <- proc$poll_io(timeout = 0)

      if (poll_result[["output"]] == "ready") {
        had_output <- TRUE
        lines <- proc$read_output_lines(n = 100)
        for (line in lines) {
          if (startsWith(line, "D:")) {
            b64_data <- substring(line, 3)
            session$sendCustomMessage(msg_channel,
              list(type = "data", data = b64_data))
          } else if (startsWith(line, "X:")) {
            session$userData$.shinyterminal[[id]]$active <- FALSE
            session$sendCustomMessage(msg_channel,
              list(type = "exit", data = substring(line, 3)))
          }
        }
      }

      if (poll_result[["error"]] == "ready") {
        err_lines <- proc$read_error_lines(n = 10)
        if (length(err_lines) > 0) {
          message("[shinyterminal:", id, "] ", paste(err_lines, collapse = "\n"))
        }
      }
    }, error = function(e) {
      message("[shinyterminal:", id, "] poll error: ", conditionMessage(e))
    })

    # Heartbeat: send a keepalive message every ~30s (600 * 50ms) when idle
    if (had_output) {
      heartbeat_counter <<- 0L
    } else {
      heartbeat_counter <<- heartbeat_counter + 1L
      if (heartbeat_counter >= 600L) {
        heartbeat_counter <<- 0L
        session$sendCustomMessage(msg_channel, list(type = "heartbeat"))
      }
    }
  })
}

#' Write input data to terminal
#' @param session Shiny session object
#' @param id Terminal instance id
#' @param data Base64-encoded input data from browser
#' @keywords internal
pty_write <- function(session, id, data) {
  term <- session$userData$.shinyterminal[[id]]
  if (is.null(term) || !term$proc$is_alive()) return()
  term$proc$write_input(paste0("D:", data, "\n"))
}

#' Resize terminal
#' @param session Shiny session object
#' @param id Terminal instance id
#' @param cols Number of columns
#' @param rows Number of rows
#' @keywords internal
pty_resize <- function(session, id, cols, rows) {
  term <- session$userData$.shinyterminal[[id]]
  if (is.null(term) || !term$proc$is_alive()) return()
  term$proc$write_input(paste0("R:", cols, ",", rows, "\n"))
}

#' Restart a terminal using its saved configuration
#' @param session Shiny session object
#' @param id Terminal instance id
#' @keywords internal
pty_restart <- function(session, id) {
  term <- session$userData$.shinyterminal[[id]]
  if (is.null(term)) return()

  cmd <- term$cmd
  args <- term$args
  workdir <- term$workdir

  # Stop the old process
  pty_stop(session, id)

  # Start fresh with same parameters
  pty_start(session, id, cmd = cmd, args = args, workdir = workdir)
}

#' Stop a terminal or all terminals
#' @param session Shiny session object
#' @param id Terminal instance id, or NULL to stop all
#' @keywords internal
pty_stop <- function(session, id = NULL) {
  if (is.null(id)) {
    ids <- names(session$userData$.shinyterminal)
    for (tid in ids) pty_stop(session, tid)
    return()
  }

  term <- session$userData$.shinyterminal[[id]]
  if (!is.null(term)) {
    session$userData$.shinyterminal[[id]]$active <- FALSE
    tryCatch({
      if (term$proc$is_alive()) {
        term$proc$signal(tools::SIGTERM)
        term$proc$wait(timeout = 3000)
        if (term$proc$is_alive()) term$proc$kill()
      }
    }, error = function(e) {
      message("[shinyterminal:", id, "] stop error: ", conditionMessage(e))
    })
    session$userData$.shinyterminal[[id]] <- NULL
  }
}
