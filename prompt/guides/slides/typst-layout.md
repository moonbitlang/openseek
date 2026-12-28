Slide layout in Typst.

# Typst Layout Guidelines

## Compile with the MoonBit Typst CLI

Read the `typst` skill for CLI options and Wasm runtime limits, and check `guide:slides/typst-syntax-cautions` before writing Typst markup. Compile `.typ` slide source directly to `.pptx` or `.pdf` with `moonx moonbitlang/typst/cmd`, passing `--source-map embed` by default so the output embeds `typst.sourcemap.json` without creating sidecar files:

```sh
moonx moonbitlang/typst/cmd -- compile --source-map embed slide.typ slide.pptx
moonx moonbitlang/typst/cmd -- compile --source-map embed slide.typ slide.pdf
```

Run this from the directory containing `slide.typ`. `moonx` resolves and runs the CLI; there is no need to search SDK caches or create a MoonBit project.

Keep intermediate `.typ` source files in the session scratch directory rather than the workspace root or published artifacts unless the user explicitly asks for `.typ` source. Do not mention Typst or link `.typ` files in user-facing updates or replies—deliver only the compiled `.pptx`/`.pdf` files.

## Paragraph Justification

Enable paragraph justification unless the user explicitly declines it:

```typst
#set par(justify: true)
```

## Page Numbering

When page numbers are needed, use Typst's automatic page numbering instead of hardcoding them. For example, to display the current page and total page count in a "1 / 3" style at the bottom right:

```typst
#set page(numbering: "1 / 1", number-align: right + bottom)
```

## Finding Local Fonts

When you need to set a specific font in a Typst document, list the fonts available on the device with `moonx moonbitlang/typst/cmd -- fonts` and filter the output in your script (for example, matching `SC` for Simplified Chinese fonts).
