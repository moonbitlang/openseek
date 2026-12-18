# MoonBit 365 workspace

`moonbitlang/moonbit365_workspace` provides workspace paths, file events, Moon IDE queries and [GitHub operations](github/README.md).

| Package | Purpose |
| --- | --- |
| `pathx`, `policy`, `process`, `watch` | File paths, directory exclusions, subprocesses and file events |
| `moon/language`, `moon/remote`, `moon/types` | Moon IDE queries, HTTP editor integration and shared types |
| `github`, `github/repository`, `github/monitor`, `github/types` | Git operations, repositories, pull requests and CI checks |

## Moon IDE and file events

The native `moon/language` package accepts a workspace-ownership lookup and a toolchain resolver. The host supplies them when constructing `MoonCliState`. Requests and replies use the shared `moon/types` package. The native `watch` package opens a filesystem watcher with the selection used by the editor and emits workspace-relative events.

The native `moon/remote` package adapts these queries for an HTTP editor. The host creates one `remote.Workspace` with its authorized root, toolchain paths, file check and event publisher. It passes the operation and request body to `workspace.query`. The package owns request fields, source-qualified locations and diagnostics payloads.

## Paths

`pathx.Path` and `pathx.Absolute` use host filesystem rules. Their `resolve`, `relative`, and `relative_to` operations raise `ResolveError` if a path requires the current directory and it is unavailable. For `Absolute::relative_to`, `None` means the path is outside the root. The root itself is `Some(Relative(""))`.

Native and browser clients share `pathx.Relative`. Only `/` separates components. The empty string names the workspace root. Construct `Relative` directly for workspace paths, and use `Path::to_relative` or `Absolute::relative_to` for host paths. These conversions translate Windows separators to `/` and preserve backslashes in POSIX filenames. Joining a relative path to a host path uses the host's rules, so a literal backslash in a POSIX filename cannot round-trip on Windows. The JS build exposes only `Relative`.
