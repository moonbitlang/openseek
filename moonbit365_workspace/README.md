# MoonBit 365 workspace

`moonbitlang/moonbit365_workspace` provides workspace paths, file events, Moon IDE queries and [GitHub operations](github/README.md).

| Package | Purpose |
| --- | --- |
| `types` | Host-scoped project identifiers, project display names and conversation locations |
| `conversation` | Native working directories for individual standalone conversations |
| `worktree`, `worktree/types` | Native Git worktree lifecycle and cross-platform request, reply and event codecs |
| `git`, `fsx` | Git subprocesses, repository queries, filesystem operations and advisory locks |
| `json_object` | Required and optional JSON field readers with precise error paths for protocol codecs |
| `pathx`, `policy`, `process`, `watch` | File paths, directory exclusions, subprocesses and file events |
| `moon/language`, `moon/remote`, `moon/types` | Moon IDE queries, HTTP editor integration and shared types |
| `github`, `github/repository`, `github/monitor`, `github/types` | Git operations, repositories, pull requests and CI checks |

## Conversation locations

A host assigns each project an opaque `ProjectId`. Keep the host alongside the ID when combining projects from different environments. A display name can change or match another project's name.

`Location` records whether a conversation is standalone, uses a project's main checkout or uses a worktree within that project. A missing checkout or an offline host leaves this association intact. Multiple conversations can share a location, so a location alone cannot identify a conversation.

## Standalone conversations

The host supplies a dedicated root and the conversation's stable ID. Call `conversation.ensure_directory(root, id)` when a message or attachment first needs files. It creates `<root>/<id>` on demand and reuses it when the conversation resumes. Opening an empty draft needs no filesystem operation.

Archiving keeps the files. After the user confirms permanent deletion, call `conversation.remove_directory(root, id)` to remove just that conversation's directory and its contents. A missing directory needs no cleanup. Both operations reject a file or symbolic link in place of the directory.

## Worktrees

Create a `worktree.Registry` with a function mapping a checkout root to its metadata directory and an atomic text writer. The registry keeps `worktrees.json` and its sidecar lock together. The metadata directory can live outside the repository. Checkouts live under `.worktrees/<name>` in the repository.

The host supplies registered roots, checkout settings, the placement mutex, and access to session records and running engines. It validates session IDs before creation. The shared code checks which conversations still hold a checkout, including those with live records in that project. Archiving the last holder releases the checkout and retains its placement and recovery reference. A failed record lookup prevents removal.

## Moon IDE and file events

The native `moon/language` package accepts a workspace-ownership lookup and a toolchain resolver. The host supplies them when constructing `MoonCliState`. Requests and replies use the shared `moon/types` package. The native `watch` package opens a filesystem watcher with the selection used by the editor and emits workspace-relative events.

The native `moon/remote` package adapts these queries for an HTTP editor. The host creates one `remote.Workspace` with its authorized root, toolchain paths, file check and event publisher. It passes the operation and request body to `workspace.query`. The package owns request fields, source-qualified locations and diagnostics payloads.

## Paths

`pathx.Path` and `pathx.Absolute` use host filesystem rules. Their `resolve`, `relative`, and `relative_to` operations raise `ResolveError` if a path requires the current directory and it is unavailable. For `Absolute::relative_to`, `None` means the path is outside the root. The root itself is `Some(Relative(""))`.

Native and browser clients share `pathx.Relative`. Only `/` separates components. The empty string names the workspace root. Construct `Relative` directly for workspace paths, and use `Path::to_relative` or `Absolute::relative_to` for host paths. These conversions translate Windows separators to `/` and preserve backslashes in POSIX filenames. Joining a relative path to a host path uses the host's rules, so a literal backslash in a POSIX filename cannot round-trip on Windows. The JS build exposes only `Relative`.
