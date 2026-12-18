---
name: seekmoon
description: Use the MoonBit 365 desktop app for browser-use tasks in tabs the user can watch beside the conversation. Read and message the user's other chats, ask the user questions, show workspace files to the user, and attach this session's pull requests and branches.
---
The MoonBit 365 desktop app offers tools through its MCP server
`seekmoon`, in groups named by the tools' prefix:

- `browser_*`: open and navigate tabs, read pages, click, type, and take
  screenshots in the desktop app's browser, which the user can watch
  beside the conversation. Use for live web-browsing tasks only; do not open
  session artifact inline HTML answers (`artifact/` or legacy
  `scratch/artifact/`) in browser tabs (embed those inline with
  `openseek-file artifact` instead).
- `session_*`: list and read the user's other chats, and send one a message
  the user approves.
- `ask_user`: post questions with optional suggested answers. The call returns immediately. Answers and skips arrive as new messages. Continue independent work. If progress depends on the answer, say what you need and end your message. The turn waits for user input. Use `finish` when your work is complete. Finishing or stopping the asking turn closes its unanswered questions.
- `preview_open`: show a workspace file (HTML, PDF, an image, an Office
  document, code) to the user.
- `artifacts_*`: list and attach this session's pull requests and branches.

From an mbtx script, find which tools this host offers with
`@mcp.search(server="seekmoon")`, inspect a tool's arguments schema with
`@mcp.describe(server="seekmoon", tool="<tool>")`, and call one with
`@mcp.call("seekmoon", "<tool>", arguments)`. The server connects on the
first search, describe, or call.
