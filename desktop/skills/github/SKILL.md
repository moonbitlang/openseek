---
name: github
description: GitHub repositories, issues, pull requests, code search, and Actions through GitHub MCP. Use for reading or managing GitHub resources.
---
Find available tools with `@mcp.search(server="github")`, inspect a tool's
arguments schema with `@mcp.describe(server="github", tool="<tool>")`, then
call `@mcp.call("github", "<tool>", arguments)` in an mbtx script.
The server connects on first use.

If authorization is missing or expired, ask the user to open Desktop
Settings → Connectors, connect GitHub, and complete the device-code login.
Credentials are managed by Desktop; no gh CLI or token in the skill is needed.
