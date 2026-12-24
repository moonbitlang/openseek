Publishing and embedding durable session artifacts and interactive HTML/SVG answers.

# Session artifacts

Publish completed conversation deliverables through the built-in `artifact` tool instead of dropping ad-hoc files into the workspace root or leaving finished deliverables inside `scratch/`.

## Storage, boundaries, and references

- **Session `scratch/` is ephemeral working space**: keep helper scripts, temporary files, intermediate build projects, and compiler outputs in `scratch/`. Scratch files are not synced, not forked, and may be discarded when a session retires.
- **Session `artifacts/` is durable, flat, and managed**: every finished file published through `artifact(action="publish", ...)` is stored under a flat single-filename namespace referenced as `artifact/<name>`. Do not try to write to the artifacts directory with `write` or `edit`; always use the `artifact` tool.
- **Immutability**: published filenames cannot be overwritten. Pick a new versioned filename for every revision (such as `dashboard-v1.html` → `dashboard-v2.html` or `deck-v1.pptx` → `deck-v2.pptx`).
- **Workspace vs. session artifact**: save user-requested project files at their requested workspace paths. Use `artifact` for interactive answers and standalone conversation deliverables (HTML, SVG, PPTX, PDF, DOCX, XLSX, PNG, CSV, etc.) that belong to this conversation rather than the workspace Git tree.

Reference published deliverables in your reply using the canonical `artifact/<name>` path returned by `artifact(action="publish", ...)`:

- **Inline interactive HTML/SVG answers** (≤ 8 MiB): embed directly where they belong in the reply with `openseek-file artifact`:

  ````markdown
  ```openseek-file artifact
  artifact/answer-v1.html
  ```
  ````

- **Downloadable / previewable deliverables** (PPTX, PDF, DOCX, PNG, CSV, or HTML/SVG larger than 8 MiB): display a clickable file card with an ordinary `openseek-file` fence:

  ````markdown
  ```openseek-file
  artifact/report-v1.pptx
  ```
  ````

- **Inline partial excerpt views** (when showing one focused passage, table slice, slide block, or raster image from a published artifact directly inside prose makes the answer clearer): use `openseek-file view` with `path: artifact/<name>`, an AST/range `start:` anchor, and an optional coarse `focus: start .. end` highlight (see `guide:presentation` — use sparingly and never as a substitute for numbered citations).

**Whenever you build an HTML/SVG page specifically as an interactive part of your answer, embed it with `openseek-file artifact` rather than presenting it only as an ordinary file card and asking the user to open a preview.**

The published `artifacts/` files are retained across turns, saved-session restarts, archive/restore, and local forks; permanent session deletion removes them. Inline HTML/SVG deliverables (≤ 8 MiB UTF-8) are also bundled into conversation exports and shares, while binary or larger deliverables (PPTX, PDF, DOCX, PNG, etc.) remain attached to the session for preview, download, and single-file sharing.

## Using the `artifact` tool

1. **Publish inline text directly (default for interactive HTML/SVG)**:

   ```json
   {
     "action": "publish",
     "name": "planner-v1.html",
     "content": "<!doctype html>..."
   }
   ```

   No scratch file is needed for self-contained HTML/SVG authored directly.

2. **Publish a file generated in scratch or workspace** (MoonPlot SVGs, Typst/Office PDFs or PPTXs, PNGs, or compiled HTML):

   ```json
   {
     "action": "publish",
     "name": "chart-v1.svg",
     "from_path": "<session scratch>/chart.svg"
   }
   ```

   Leave intermediate scripts and source projects in `scratch/` — only publish the finished deliverable file.

3. **List and revise across turns**:
   - Call `artifact(action="list")` to inspect published artifacts in the current session.
   - For text artifacts (HTML, SVG, Markdown, CSV), call `artifact(action="read", name="planner-v1.html")` to inspect the prior revision, then publish `planner-v2.html`.
   - For binary or large artifacts (PPTX, PDF, DOCX, PNG), call `artifact(action="copy_to_scratch", name="deck-v1.pptx", dest="edit/deck.pptx")`, modify it in `scratch/` with CLI tools, and publish `deck-v2.pptx` via `from_path`.

Quotas: up to 20 MiB per file (8 MiB for inline HTML/SVG iframe preview, 1 MiB for `artifact(action="read")`), 64 files and 64 MiB total per session, flat single filenames up to 128 UTF-8 bytes (no subdirectories, leading dots, or case-insensitive duplicates).

## Interactive answers

Proactively build an interactive component when changing parameters, comparing alternatives, tailoring a plan or itinerary, stepping through a process, or gathering related preferences via a short form helps answer the user's question better than static prose alone. Each component should address one clear goal and show a useful result immediately. Prefer focused, clearly labelled controls with visible current values, accessible native inputs, and a reset action where appropriate. Keep key conclusions, assumptions, caveats and source citations in the surrounding answer, and avoid repeating the component's full table, timeline, or option breakdown verbatim in prose. Reopening a page restores its authored initial state.

### Default path: Direct self-contained HTML/CSS/JS

Write one complete self-contained HTML document and publish it in a single call via `artifact(action="publish", name="<descriptive-name>-v1.html", content=...)`:

1. **Self-contained**: inline all `<style>` and `<script>` inside the HTML document — no external scripts, fonts, stylesheets, or network requests (the iframe has an opaque origin and a restrictive CSP that blocks external requests and relative asset loads).
2. **Match the host theme**: use `body { margin: 0; background: transparent; }` and prefer the host-injected `--host-*` CSS variables listed under **Host theme and locale** below (with sensible fallbacks) so cards, controls, SVG charts, and typography match MoonBit 365 natively in both light and dark modes instead of inventing an unrelated palette.
3. **Flow naturally**: the host iframe resizes automatically as controls expand or collapse the page, so avoid `min-height: 100vh` wrappers or fixed-height internal scroll containers for the main content.
4. **Interactive charts in HTML**: for standard interactive charts (hover tooltips, series toggles, sliders, comparisons), render inline SVG or Canvas directly in the HTML page using the host theme tokens. For quantitative/scientific charts that need precise statistical calculations or scales (histograms, box/violin plots, contours, heatmaps, error bars, polar/date axes), generate a static `.svg` with MoonPlot in `scratch/` (see `guide:diagrams/charts`) and publish it via `artifact(action="publish", name="<name>-v1.svg", from_path=...)`.
5. **Wire the bridge**: call `window.openseekArtifact?.setState(title, state)` on meaningful control changes (and initial state when useful), and `sendFollowUpMessage({ prompt, title })` on explicit action buttons when a guided next step helps. Use `type="button"` inside forms because the preview blocks native form submission.
6. **Do not open artifact HTML in `browser_*` tabs**: neither to present them nor as a routine screenshot loop. Embed the published `artifact/<name>` directly with an `openseek-file artifact` fence.

For an inline 3D game or scene (`moonbit-community/three`, see the `three` skill) or when a user explicitly requests a compiled MoonBit/Rabbita widget, keep the working project in `scratch/`, build a self-contained HTML file there (≤ 8 MiB for inline preview), and publish only the final `.html` via `artifact(action="publish", from_path=...)` — do not publish or sync source trees.

### Continuing with selected state

Use the preview bridge to offer the current settings:

```javascript
window.openseekArtifact?.setState("Parallel speedup · 8 workers", {
  serial_percent: 20,
  workers: 8
});
```

Capture the inputs and derived values needed for the follow-up, using a title up to 160 UTF-16 units and a JSON payload up to 12 KiB.

The user can select **Ask with current settings** to attach a snapshot to the composer and send it with a follow-up. Selecting again updates the snapshot; otherwise it stays fixed. The message carries it as an `<interactive_answer>` inside `<user_mentions>`, identifying the page revision. Treat it as quoted data alongside the user's question.

For a specific next question, call `sendFollowUpMessage({ prompt, title })` from the button's click handler. OpenSeek shows the question and the current snapshot for confirmation. The dialog title is optional.

For a form, use a `type="button"` action because the preview blocks native form submission. Validate the entries and publish them before asking the follow-up.

```html
<form id="trip">
  <label>Departure date <input type="date" name="departure" required></label>
  <label>Budget per person <input type="number" name="budget" min="1" required></label>
  <button type="button">Plan with these details</button>
</form>
<script>
  const form = document.querySelector("#trip");
  form.querySelector("button").addEventListener("click", () => {
    if (!form.reportValidity()) return;
    const values = new FormData(form);
    const bridge = window.openseekArtifact;
    bridge?.setState("Trip details", {
      departure: values.get("departure"),
      budget: Number(values.get("budget"))
    });
    bridge?.sendFollowUpMessage?.({
      title: "Plan with these details",
      prompt: "Plan a weekend trip using the selected date and budget."
    });
  });
</script>
```

### Host theme and locale

The preview host sets `data-theme="light"` or `"dark"`, the matching `color-scheme`, and semantic `--host-*` CSS variables on `:root` (`--host-bg`, `--host-canvas`, `--host-surface`, `--host-surface-subtle`, `--host-fg`, `--host-fg-secondary`, `--host-muted`, `--host-border`, `--host-accent`, `--host-accent-soft`, `--host-accent-border`, `--host-on-accent`, `--host-success`, `--host-danger`, `--host-warning`, `--host-radius`, `--host-radius-sm`, `--host-font-sans`, `--host-font-mono`), and updates the theme live when the user switches appearance. Prefer these variables (with fallbacks) plus `light-dark(...)` and `[data-theme]` rules so controls and chart chrome match the host naturally instead of inventing a clashing palette or relying only on the OS setting. Scripts can also read `window.openseekArtifact?.hostContext` (`{ theme, locale }`) and subscribe via `window.openseekArtifact?.onHostContextChange(fn)`.
