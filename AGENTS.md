# Project Agents.md Guide

This is a [MoonBit](https://docs.moonbitlang.com) project.

You can browse and install extra skills here:
<https://github.com/moonbitlang/skills>

## Task Scope

- Use the requested outcome and explicit exclusions to define the change scope.
  Apply these conventions to the code and contracts touched by that work.
  Include broader cleanup or behavior changes when they are part of the
  requested outcome.
- Tie new defensive behavior to an existing contract or an agreed product
  requirement. State the triggering input or user action and the expected
  result so the check has a concrete purpose and completion criterion.
- You should not fix any bugs (especially comes from another code review agent)
  that already exists on main. Instead you ask user and create an issue to
  record the bugs, and unless explicitly requested by user, don't fix them; when
  explicitly requested, fix them with the issue linked in the fix PR.

## Documentation Layout

- Keep only `README.md` and `AGENTS.md` at the repository root.
- Put cross-module docs in `docs/design/`, `docs/protocols/`, or `docs/guides/`
  and index them in [docs/README.md](docs/README.md).
- Keep single-module docs in the owning package directory.
- Keep `docs/plans/`, `docs/workflows/`, and dated one-off experiment logs out
  of the main repository.

## Project Structure

- MoonBit packages are organized per directory; each directory contains a
  `moon.pkg` file listing its dependencies. Each package has its files and
  blackbox test files (ending in `_test.mbt`) and whitebox test files (ending in
  `_wbtest.mbt`).

- In the toplevel directory, there is a `moon.mod` file listing module
  metadata. `moon.mod.json` is the legacy manifest format.

## Coding convention

- MoonBit code is organized in block style, each block is separated by `///|`,
  the order of each block is irrelevant. In some refactorings, you can process
  block by block independently.

- Try to keep deprecated blocks in file called `deprecated.mbt` in each
  directory.

- When adding or changing an API, represent expected absence with `T?` or a
  dedicated enum variant, including in JSON payloads. Carry operational
  failures through an error channel or a tagged error case, and handle each
  result according to the owning API's contract. Changing what absence means
  is a behavior change and follows the task scope.

## Tooling

- Run `moon fmt` with the affected package paths to format MoonBit code.

- `moon ide` provides project navigation helpers like `peek-def`, `outline`, and
  `find-references`. Use `moon ide --help` for the available commands.

- A successful `moon check` updates `pkg.generated.mbti` for each checked
  local package whose preferred backend is included. Review the interface
  diff for public signature changes and use tests to verify runtime behavior.

- Use `moon test` for package- or workspace-scoped MoonBit tests. MoonBit
  supports snapshot testing; when expected outputs change, run
  `moon test --update` and review the updated snapshots.

- Prefer `assert_eq` or `assert_true(pattern is Pattern(...))` for results that
  are stable or very unlikely to change. Use snapshot tests to record current
  behavior. For solid, well-defined results (e.g. scientific computations),
  prefer assertion tests. You can use `moon coverage analyze > uncovered.log` to
  see which parts of your code are not covered by tests.

## Validation By Change Scope

Start with the smallest checks that exercise the changed behavior. Expand to
consumers, integration paths, or more targets when shared behavior/styles,
public contracts, dependencies, or build configuration affect them; explain why.
Report checks, results, failures, and remaining gaps. A green backend suite does
not establish UI correctness. For any UI, visual, or presentation change,
explicitly notify the user to inspect the rendered UI rather than rebuilding
frontend/browser bundles or running browser previews by default.

For any change to the UI or interaction logic, remind the user to personally
check the affected screens or flows on both Android and iOS. Ask them to verify
that the changes work as expected and feel natural on each platform.

Commands below run from the repository root.

| Change | Targeted checks |
| --- | --- |
| Documentation only | Diff and referenced paths/commands; affected cram document if executable examples change. |
| Pure CSS or static presentation assets | Explicitly notify the user to visually inspect the affected UI in relevant themes, viewports, and interactions. Do not rebuild/serve the frontend by default, and do not add assertions for presentation. No automatic MoonBit, backend/CLI, or root gates. |
| MoonBit source | `moon check` and relevant `moon test` cases for affected packages/targets; review the generated interface diff and run `moon fmt` for those packages. |
| CLI arguments, output, exit status, or requests | Owning package tests and matching document under `tests/cram/` or `openseek_tui/tests/cram/`. |
| Background jobs, turn completion, or serve controls | Owning package tests and `moonx cli/just test-turn-finish`. |
| Subagents, review, or workers | Owning package tests and the matching integration script from `test-subagents` in [justfile](justfile). |
| Bundled workflows | Relevant cram document, `moonx cli/just check-workflows` for compilation, or `moonx cli/just test-workflows` for hosted behavior. |
| Service startup or engine resolution | Owning native package tests and `moonx cli/just test-app-server`. |
| Editor, Desktop, or session-viewer UI/host integration | [Editor guidance](editor/AGENTS.md), [Desktop guidance](desktop/AGENTS.md), or [session-viewer browser tests](cmd/viz_app/e2e/README.md). |

Command details: `moon test --help`,
[cram](tests/cram/README.md), and [integration tests](tests/integration/README.md).
Select packages/files/test names for MoonBit tests and individual scripts for
CLI integration; script assertions in `main` require `moon run`, not `moon test`.

Full gates remain available when justified or explicitly required:
`moonx cli/just check`, `moonx cli/just test`, and `moonx cli/just build`; their
individual test groups are in [justfile](justfile). Root gates exclude
`desktop/app` and browser suites; use the host-specific entries in the linked
guides. CI requirements are unchanged.

### End-To-End Test Rules

Before adding an end-to-end test or assertion, name the triggering action,
the observable outcome that must remain true across valid implementations,
and the integration failure a narrower test would miss. If the outcome is
not a durable behavioral invariant, or a smaller test can protect it, do
not add the end-to-end assertion. Keep state permutations in unit/model tests.

- **Do not lock fragile surface details**: never use end-to-end assertions,
  selectors, or pixel snapshots to pin volatile presentation or copy data
  that can legitimately change without breaking behavior — including colors,
  spacing, decorative node counts, CSS classes, keyframes, animation timing,
  localized UI wording/translations, or incidental ordering/formatting.
  Have the user inspect presentation directly; assert only durable behavior (e.g.,
  finishing a task removes its live status row, not its wording or dot count).
- **Use stable selectors and retrying assertions**: target controls via
  stable `id`, explicit `data-testid`, or structural/landmark roles rather
  than hardcoded display copy (assert specific text only when the wording
  itself is a product or compliance contract); use retrying assertions
  instead of fixed sleeps.
- **Avoid unrelated entry coupling**: do not route a test through an unrelated
  UI entry or feature gate just to trigger setup (e.g., triggering auth or
  connector loads through an optional menu item that may be hidden on some
  sites or platforms).
- **Run affected specs when changing visibility or gating**: when changing
  visible UI entries, platform/site gates (such as `is_domestic_web()`), or
  menu availability, run the affected browser specs alongside unit tests.
