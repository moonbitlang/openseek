---
name: typst
description: >-
  Author and compile Typst documents and presentations (including .pptx and PDF
  slide decks) and inspect their contents using the MoonBit port of Typst
  through moonx. Use this skill to create new slides/PPTX or revise
  presentations whenever .typ source is available.
---

# typst.mbt

Run this port with `moonx moonbitlang/typst/cmd -- ...`
(`moonbitlang/typst/cli` is the same program, kept for compatibility). A
separately installed `typst` executable may be a different implementation.
Read the CLI help for commands, arguments and examples:

```sh
moonx moonbitlang/typst/cmd -- --help
moonx moonbitlang/typst/cmd -- <command> --help
moonx moonbitlang/typst/cmd -- compile --source-map embed deck.typ deck.pptx
moonx moonbitlang/typst/cmd -- compile --source-map embed deck.typ deck.pdf
```

Pass `--source-map embed` by default when compiling PDF or PPTX outputs so the
generated artifact embeds `typst.sourcemap.json` linking rendered text back to
its `.typ` source without leaving extra sidecar files in the workspace. When
compiling from a subdirectory or writing outputs outside the `.typ` directory,
pass `--root <workspace-root>` so embedded source paths resolve from the
workspace root.

## Limits not explained by the upstream help

- `--open`, `--timings`, `update` and `completions` are not implemented.
- Package downloads from Typst Universe are not implemented. Imports and
  `init` require packages already present in local package or cache directories.
- Compilation is single-threaded; `--jobs` is accepted but has no effect.
- HTML watching requires `--no-serve`; the built-in HTTP server is unavailable.
- `moonx` runs this CLI on Wasm, where stdout supports text only. Write PDF,
  PNG and PPTX output to files.
- On Wasm, the local time zone is UTC, and file watching cannot detect
  replacement of a symlink's target.
