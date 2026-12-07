# Choosing the scope of a simplify sweep

In Desktop or the TUI, `/simplify 4 --no-pr -- pattern matching` sets both
the scout count and the per-round package limit to four. To use the same
arguments with the mbtx tool, pass `["4", "--no-pr", "--", "pattern matching"]`.

Use `/simplify --help` to see the options. The script can print help outside
a repository, before it starts any scouts.

```mooncram
$ SIMPLIFY="$TESTDIR/../../share/workflow/simplify.mbtx"
```

```mooncram
$ moonx "$SIMPLIFY" --help
Usage: @builtin/simplify.mbtx [options] [focus...]

Sweep MoonBit packages from the repository root with OpenSeek subagents.
A leading width (1-16) sets both --scouts and --max-prs.
Each accepted package gets its own pull request. Publishing fetches the base
from origin and requires gh authentication. With --no-pr the sweep uses
cached origin refs (HEAD in a local-only repository) and keeps local branches.

Arguments:
  focus...  Emphasis for scouts and workers. Use -- before literal numbers or options.

Options:
  -h, --help           Show help information.
  --[no-]pr            Publish accepted changes (default).
  --path <path>        Sweep packages under this directory (repeatable).
  --scouts <scouts>    Number of scouts (1-16, default 16).
  --max-prs <max-prs>  Packages to attempt per round (1-16, default 16).
  --rounds <rounds>    Maximum rounds (1-4, default 4).
```

Each `--path` requires a directory. A following workflow flag leaves that
value missing and the sweep exits before starting.

```mooncram
$ moonx "$SIMPLIFY" --path --no-pr > diagnostic 2>&1
[1]
```

```mooncram
$ grep -F "a value is required for '--path'" diagnostic
error: a value is required for '--path' but none was supplied
```
