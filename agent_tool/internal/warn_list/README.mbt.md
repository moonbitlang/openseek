# agent_tool/internal/warn_list

Shared `--warn-list` default for standalone `.mbtx` scripts.

Both `agent_tool/mbtx` (with its default `warning: "off"`) and
`agent_tool/internal/auto_check` (backing `edit`, `multi_edit`, and `write` on
`.mbtx` files) pass `WarnOffList` so script compilation and post-edit checks
agree on which diagnostics fail a `.mbtx` script.
