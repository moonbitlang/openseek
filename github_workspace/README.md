# GitHub workspace

`moonbitlang/github_workspace` runs Git and GitHub pull request operations for a caller-supplied working directory. Import it as `@workspace` and pass an absolute native path.

```moonbit
let state = @workspace.branch(cwd)
let pr = @workspace.current_pull_request(cwd, branch_hint?=state.branch)
```

`branch` reports the checked-out branch and diffstat. `current_pull_request` and `checkout_status` inspect the checkout. `list`, `pull_request`, `pull_request_summary` and `pull_request_summaries` read GitHub inventory and PR details. `checkout` accepts an explicit choice for local changes. `recorded_pull_request_base` reads the current branch’s recorded PR merge base using local Git. `review`, `review_file` and `mutate_review` read and update reviews at the selected revision. `pull_request_checks_batch` reads a CI snapshot per PR URL.

The native `moonbitlang/github_workspace/repository` package lists accessible
repositories, looks up a repository, pages through its branches and clones a
selected branch into an existing empty directory. The caller supplies an
optional GitHub token, the destination, and any workspace limits. Listing
repositories also takes the OAuth client ID and returns the organization
authorization URL. Public repositories support lookup and cloning without a token.

The `moonbitlang/github_workspace/types` package contains the shared data types and their JSON codecs for native, Wasm and JS callers.

For concurrent workspaces with separate logins, pass a complete child environment to `pull_request_checks_batch(cwd, urls, env~)`. Its `PATH` selects the `gh` executable, and `HOME` or `GH_CONFIG_DIR` selects its configuration. Batch and paginated lookups use the same environment. Omit `env` to use the host's normal executable discovery and login.

The host supplies Git and `gh` and manages authentication. The module uses the current `gh` login. Callers own session lookup, review drafts, polling and notifications.

The module supports MoonBit native and Wasm with a host that provides filesystem and subprocess access.

The `moonbitlang/github_workspace/monitor` package tracks the PRs attached to one session. The host supplies a monotonic millisecond clock, executes the queries returned by `due`, and passes their snapshots to `record`. Each notice has its own delivery ticket. Call `settle` when delivery completes. While one PR waits for a receipt, the other PRs continue polling and reporting. Separate monitor instances can share a batch query when their GitHub credentials match.
