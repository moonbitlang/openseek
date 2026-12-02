# Choosing the scope of a shrink run

In OpenSeek, pass each argument to `@builtin/shrink.mbtx` as a separate
element of the mbtx `args` array. For example, this keeps each round on a
local branch, assigns up to four candidates per package per round, and
excludes a directory whose name contains a space.

```json
{"filename":"@builtin/shrink.mbtx","ptc":true,"args":["--no-pr","--max-candidates","4","--exclude","vendor libs"]}
```

The built-in help lists the options before the workflow opens a repository
or starts any workers.

```mooncram
$ SHRINK="$TESTDIR/../../share/workflow/shrink.mbtx"
```

```mooncram
$ moonx "$SHRINK" --help | head -1
Usage: @builtin/shrink.mbtx [options] [focus...]
```

```mooncram
$ moonx "$SHRINK" --max-candidates 0 2>&1 | grep -o -- '--max-candidates takes a number from 1 to 99'
--max-candidates takes a number from 1 to 99
```

If an exclusion is missing its directory, the command exits before starting
the run. The following command saves the diagnostic so its exit status and
first line can both be checked.

```mooncram
$ moonx "$SHRINK" --exclude --no-pr > diagnostic 2>&1
[1]
```

```mooncram
$ grep -F "error: a value is required for '--exclude'" diagnostic
error: a value is required for '--exclude' but none was supplied
```
