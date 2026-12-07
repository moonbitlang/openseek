# agent_tool/wasm_policy

Pure, role-agnostic sandbox policy definitions for `mbtx` Wasm runs
(`moonrun --policy`).

Each agent role package (`agent`, `agent_worker`, `agent_explore`,
`agent_review`, `agent_approval`) constructs a `@wasm_policy.Policy` specifying:

- whether the guest Wasm program may write inside the workspace root;
- whether guest networking (DNS, outbound connections, loopback bind) is
  enabled;
- which child-process command prefixes are admitted (`commands`), plus
  optional per-program caveats (`notes`) rendered directly into the `mbtx` tool
  description.

`Policy::to_document` merges those role declarations with runtime-owned
invariants (`tmp_dir`, `extra_roots`, `TMPDIR`, and caller-supplied `extra_env`)
so callers cannot accidentally drop or override runtime isolation.
