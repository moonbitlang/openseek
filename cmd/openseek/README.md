# OpenSeek CLI (deprecated entry point)

Replace `moonx moonbitlang/openseek/cmd/openseek` with `moonx moonbitlang/openseek`,
or use `moon run . --` from the repository root. Keep the same subcommand and
arguments. The old entry point prints a deprecation warning to stderr but
preserves stdout and exit status.

- [Root README](../../README.md): installation and usage.
- [CLI implementation](../../internal/openseek/README.md): command dispatch,
  argument parsing, and shared setup.
- [CLI cram tests](../../tests/cram/cli.md): executable examples and expected output.

## Package Boundary

Both entry points delegate to `internal/openseek`. The interactive terminal UI
is a separate binary in [`openseek_tui/`](../../openseek_tui/README.md).

This package has no tests of its own; the CLI's tests live with the packages
that own the behavior:

```bash
moon test internal/openseek/options internal/openseek/setup internal/openseek/execution internal/openseek/run internal/openseek/serve internal/openseek/commands --target native
```
