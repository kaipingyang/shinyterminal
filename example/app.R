library(shiny)
library(bslib)
library(shinyterminal)

ui <- page_navbar(
  title = "shinyterminal Demo",

  nav_panel("Bash Terminal",
    terminal_ui("bash_term", height = "calc(100vh - 100px)")
  ),

  nav_panel("Claude Code",
    terminal_ui("claude_term", height = "calc(100vh - 100px)")
  ),

  nav_panel("Python REPL",
    terminal_ui("python_term", height = "calc(100vh - 100px)")
  )
)

server <- function(input, output, session) {
  terminal_server("bash_term", cmd = "bash")
  terminal_server("claude_term", cmd = "claude")
  terminal_server("python_term", cmd = "python3")
}

shinyApp(ui, server)
