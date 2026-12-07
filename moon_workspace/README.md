# Moon workspace

SeekMoon Desktop and cloud-agents use this module for Moon IDE queries and workspace file events.

The native `language` package accepts a workspace-ownership lookup and a toolchain resolver. The host supplies them when constructing `MoonCliState`. Requests and replies use the shared `types` package. The native `watch` package opens a filesystem watcher with the selection used by the editor and emits workspace-relative events.

`pathx` uses host filesystem rules. Its `resolve`, `relative`, and `relative_to` operations raise `ResolveError` if a path requires the current directory and it is unavailable. For `Absolute::relative_to`, `None` means the path is outside the root; the root itself is `Some(Relative(""))`.

The native `remote` package adapts these queries for an HTTP editor. The host creates one `remote.Workspace` with its authorized root, toolchain paths, file check and event publisher. It passes the operation and request body to `workspace.query`. The package owns request fields, source-qualified locations and diagnostics payloads.
