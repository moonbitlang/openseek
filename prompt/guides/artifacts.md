Creating, packaging, and embedding session artifacts and interactive HTML/SVG answers.

# Session file artifacts

Write a completed file with ordinary code, then reference or embed it in the final answer.

## Storage and references

Write completed conversation artifacts under `<session scratch>/artifact/`, using the actual scratch path shown in Environment and its existing write permissions. Do not drop ad-hoc interactive answer files (such as `index.html`) into the workspace root unless the user explicitly asked for a workspace file; user-requested project files still belong at the requested workspace paths. Pass paths explicitly to scripts and create the directory when needed.

Use a new descriptive filename for every revision. Embed an interactive HTML/SVG answer directly where it belongs in the reply:

````markdown
```openseek-file artifact
scratch/artifact/answer-v1.html
```
````

Paths beginning with `scratch/artifact/` resolve within the owning session. Adding `artifact` to the fence info embeds self-contained HTML/SVG directly inside the reply in an isolated iframe once the final answer is confirmed (the same marker also works for workspace paths). An ordinary `openseek-file` fence displays a clickable file card, including for HTML, and stays the right choice for non-HTML deliverables or workspace HTML project files that should not render inline. **Whenever you build an HTML/SVG page specifically as an interactive part of your answer, embed it with `openseek-file artifact` rather than presenting it only as an ordinary file card and asking the user to open a preview.**

The artifact subtree is retained across calls, saved-session restarts and archive/restore. A fork copies it into its own scratch directory; working projects outside that subtree stay with the original session. Permanent session deletion removes its retained files.

## Interactive answers

Proactively build an interactive component when changing parameters, comparing alternatives, tailoring a plan or itinerary, stepping through a process, or gathering related preferences via a short form helps answer the user's question better than static prose alone. Each component should address one clear goal and show a useful result immediately. Prefer focused, clearly labelled controls with visible current values, accessible native inputs, and a reset action where appropriate. Keep key conclusions, assumptions, caveats and source citations in the surrounding answer, and avoid repeating the component's full table, timeline, or option breakdown verbatim in prose. Choose controls that directly support the explanation. Reopening a page restores its authored initial state.

### Choose the authoring path

Both paths produce a self-contained `.html` file under `<session scratch>/artifact/` rendered in the same inline iframe with the same theme sync and `window.openseekArtifact` bridge. Pick the path that fits the component:

1. **MoonBit/Rabbita + MoonPlot** — use for numerical models and simulations, interactive data charts (MoonPlot), non-trivial state logic, or calculations that benefit from static type checking and unit tests.
2. **Direct self-contained HTML/CSS/JS** — use for lightweight, presentation- or input-oriented components where a full MoonBit build is unnecessary overhead, such as preference/intake forms, adjustable travel itineraries or schedules, side-by-side plan comparisons, interactive checklists, or simple client-side filters/calculators.

### Path 1: MoonBit/Rabbita (author, check, build, embed)

Generate ordinary MoonBit/Rabbita source files with local state and events.

The starter files under `<bundled-resources>/artifact/rabbita/` are `moon.mod`, `moon.pkg`, `model.mbt`, `main.mbt`, `model_wbtest.mbt`, `bridge.mbt` and `index.html`. Read these files directly.

Run installed helpers from `<bundled-resources>/artifact/` by setting `filename` and `args`. The mbtx tool's `source` field is for authoring a new script.

For a fresh project, call `init.mbtx` with `args=["<session scratch>", "<bundled-resources>/artifact/rabbita", "linear"]`. Use the actual scratch path from Environment. The script copies the starter to `component-work/linear` in scratch and prints the project path.

Write generated text to fresh files in a staging directory in scratch, using normal file tools or mbtx file I/O. Then call `write.mbtx` with `args=[SCRATCH_DIRECTORY, PROJECT, "model.mbt", MODEL_SOURCE_FILE, "main.mbt", VIEW_SOURCE_FILE, ...]`. Each `SOURCE_FILE` is the absolute path of an existing scratch file. Apply related files in one batch, then check the project. You can also use mbtx file I/O for scratch files and normal edit/write tools for workspace sources.

1. Adapt the question, model and view in the scratch working project to the user's question. The `rabbita/` starter illustrates Amdahl's law with two inputs, an immediate answer and an interactive MoonPlot chart. Clicking a point selects its worker count for the answer and follow-up. Adapt the chart, data and state to the question.
2. Run `moon -C PROJECT check --target js --deny-warn` and relevant model tests (`moon -C PROJECT test --target js` when a JS runtime is available).
3. Package the project with `build.mbtx` as described below, then insert its printed `openseek-file artifact` fence where the component answers the question.

### Path 2: Direct self-contained HTML/CSS/JS

For lightweight interactive pages or forms, write one complete self-contained HTML file directly to `<session scratch>/artifact/<descriptive-name>-v1.html` (create the directory if needed; pick a new filename such as `-v2.html` for revisions):

1. Inline all `<style>` and `<script>` inside the HTML document — no external scripts, fonts, stylesheets, or network requests (the iframe CSP blocks them).
2. Blend into the conversation surface and follow the host theme: use `body { margin: 0; background: transparent; }` and prefer the host-injected `--host-*` CSS variables (`--host-surface`, `--host-surface-subtle`, `--host-fg`, `--host-muted`, `--host-border`, `--host-accent`, `--host-accent-soft`, `--host-on-accent`, `--host-radius`, `--host-radius-sm`, `--host-font-sans`, `--host-font-mono`, with sensible fallbacks) so cards, buttons, and typography match MoonBit 365 natively in both light and dark modes instead of inventing an unrelated page palette.
3. Let the content flow naturally with the conversation: the host iframe resizes automatically as controls expand or collapse the page, so avoid `min-height: 100vh` wrappers or fixed-height internal scroll containers for the main content.
4. Wire `window.openseekArtifact?.setState(title, state)` on meaningful control changes (and initial state when useful), and `sendFollowUpMessage({ prompt, title })` on explicit action buttons when a guided next step helps. Use `type="button"` inside forms because the preview blocks native form submission.
5. Keep the script clean and verify proportionally without opening desktop browser tabs: **do not open `scratch/artifact/` HTML files in `browser_*` tabs** (neither to present them nor as a routine test or screenshot loop). If needed, do a quick static check, and embed the finished file directly with an `openseek-file artifact` fence referencing `scratch/artifact/<descriptive-name>-v1.html`. When state or calculations are complex enough to need automated runtime tests, choose Path 1 (MoonBit/Rabbita) instead.

### Continuing with selected state

Use the preview bridge to offer the current settings:

```javascript
window.openseekArtifact?.setState("Parallel speedup · 8 workers", {
  serial_percent: 20,
  workers: 8
});
```

`rabbita/bridge.mbt` demonstrates publishing state after rendering and on state updates. Adapt the title and JSON fields to the question; the bridge is optional. Capture the inputs and derived values needed for the follow-up, using a title up to 160 UTF-16 units and a JSON payload up to 12 KiB.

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

## Self-contained HTML

Embed the scripts, styles, data, images and fonts needed to reopen the file. External requests and relative asset loads are unavailable in the isolated preview. The iframe has an opaque origin, scripts enabled and a restrictive content security policy. The inline preview limit is 8 MiB.

The optional `build.mbtx` recipe packages an ordinary MoonBit JS application:

```text
filename="<bundled-resources>/artifact/build.mbtx"
args=[PROJECT_DIRECTORY, "<session scratch>/artifact", "answer-v1.html"]
```

The recipe creates the output directory. Keep working projects and build caches outside `scratch/artifact/`.

Use IIFE executable output. An optional `index.html` contains inline styles, the application's mount element and exactly one `<!-- openseek:script -->` marker. The recipe replaces that marker with the compiled executable. The default template supplies a minimal document with an `app` mount.

The recipe snapshots regular source files, checks that exact snapshot with `moon check --target js --deny-warn`, builds it, escapes embedded script text, and enforces the size limit. Successful builds publish the page and its source revision together.

Every successful build publishes two sibling outputs:

```text
answer-v1.html
answer-v1.html.source/
```

The retained source contains regular files and directories, excluding caches. Copy it into a fresh working directory before editing and publishing a revision.

Every mbtx script compiles to Wasm before its entry point runs. The HTML application compiles separately for JavaScript and runs inside the preview.
