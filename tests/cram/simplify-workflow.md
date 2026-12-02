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
$ moonx "$SIMPLIFY" --help > help
```

```mooncram
$ head -1 help
Usage: @builtin/simplify.mbtx [options] [focus...]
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
