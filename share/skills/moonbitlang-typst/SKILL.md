---
name: typst
description: >-
  Author and compile Typst documents and presentations (including .pptx and PDF
  slide decks) and inspect their contents using the MoonBit port of Typst
  through moonx. Use this skill to create new slides/PPTX or revise
  presentations whenever .typ source is available.
---

# typst.mbt

Run this port with `moonx moonbitlang/typst/cli -- ...`. A
separately installed `typst` executable may be a different implementation.
Read the CLI help for commands, arguments and examples:

```sh
moonx moonbitlang/typst/cli -- --help
moonx moonbitlang/typst/cli -- <command> --help
moonx moonbitlang/typst/cli -- compile deck.typ deck.pptx
moonx moonbitlang/typst/cli -- compile deck.typ deck.pdf
```

To set the PDF `/Creator` field, pass `--pdf-creator "My App"` to `compile` or `watch`. To omit it, pass `--pdf-creator ""`.

For source navigation in a PDF, PPTX or HTML document, pass `--source-map embed` to `compile` or `watch`. Set `--root` to the workspace directory. Maps share project-relative paths and source digests, not source text. If the PDF profile forbids attachments or the map should stay separate, use `--source-map sidecar` and keep `<output>.sourcemap.json` alongside the unchanged output file.

```sh
moonx moonbitlang/typst/cli -- compile --root . --source-map embed main.typ main.pdf
moonx moonbitlang/typst/cli -- watch --root . --source-map sidecar deck.typ deck.pptx
moonx moonbitlang/typst/cli -- compile --root . --features html --source-map sidecar main.typ main.html
```

## Limits not explained by the upstream help

- `--open`, `--timings`, `update` and `completions` are not implemented.
- Package downloads from Typst Universe are not implemented. Imports and
  `init` require packages already present in local package or cache directories.
- Compilation is single-threaded; `--jobs` is accepted but has no effect.
- HTML watching requires `--no-serve`; the built-in HTTP server is unavailable.
- `moonx` runs this CLI on Wasm, where stdout supports text only. Write PDF,
  PNG and PPTX output to files.
- On Wasm, the local time zone is UTC.
