///|
// An external change reloads the viewer. Capture the next open paragraph
// before that reload replaces its input, even if it has not blurred yet.
extern "js" fn active_pdf_draft(surface_id : String) -> String =
  #|id => typeof document === "object" ? document.getElementById(id)?.__openSeekPdfEditor?.draft() ?? "" : ""

///|
fn mount_pdf_edit_overlay_cmd(
  dispatch : @cmd.Emit[Msg],
  state : State,
  ctx : Ctx,
  path : @common.Uri,
  sig : String,
  document : PdfDocument,
  lines : Array[@protocol.PdfEditableLine],
) -> @cmd.Cmd {
  let owner = ctx.owner
  let epoch = state.surface_epoch(owner)
  let generation = document.generation
  let lines_json = Json::array(
    [
      for i, line in lines => {
        {
          "index": Json(i),
          "page": Json(line.page),
          "line_id": Json(line.line_id),
          "text": Json(line.text),
          "editable": Json(line.editable),
          "trimmed_min_x": Json(line.trimmed_min_x),
          "trimmed_min_y": Json(line.trimmed_min_y),
          "trimmed_max_x": Json(line.trimmed_max_x),
          "trimmed_max_y": Json(line.trimmed_max_y),
        }
      }
    ],
  ).stringify()
  let pending_json = Json::array(
    [
      for (_, edit) in document.write.queue() => Json::string(edit.line_id)
    ],
  ).stringify()
  let edit_label = ui(ctx.locale, PdfEditTextLineLabel)
  let readonly_label = ui(ctx.locale, PdfEditLineReadOnly)
  guard owner is @interop.Host(host) else { return @cmd.none }
  let preview_error = ui(ctx.locale, PdfPreviewFailed)
  @cmd.custom_cmd(
    scheduler => {
      mount_pdf_text_edit_overlay(
        OfficeSurfaceId,
        () => pdf_preview_renderer(load_pdf_renderer()),
        lines_json,
        pending_json,
        document.write is Restoring(_, _),
        edit_label,
        readonly_label,
        preview_error,
        i => PdfInput::new(lines[i]),
        (input, found) => {
          if pdf_match_line(input.line, lines) is Some(i) {
            input.line = lines[i]
            found(i)
          }
        },
        PdfInput::update,
        input => pdf_caret_layout(input.line, input.line.text).stringify(),
        (input, epsilon) => {
          let edit = input.edit(path.path, sig)
          let original = input.line
          @js.Promise::from_async(() => {
            let reply = @interop.bridge_request(
              host.channel,
              @commands.fs_preview_pdf_text,
              edit,
            )
            match reply {
              PdfTextPreview(data_base64~, lines~) => {
                let block = pdf_preview_block(
                  original,
                  lines,
                  edit.replacement_text,
                )
                let area = pdf_preview_region(original, block, epsilon)
                let layout = pdf_caret_layout(
                  block.unwrap_or(original),
                  edit.replacement_text,
                )
                let result : Json = {
                  "kind": "preview",
                  "data_base64": Json(data_base64),
                  "block": layout,
                  "area": Json(area),
                }
                result.stringify()
              }
              PdfTextConflict(..) =>
                @protocol.EditPdfTextReply::PdfTextRefused(
                  message=ui(ctx.locale, PdfEditConflict),
                )
                .to_json()
                .stringify()
              _ => reply.to_json().stringify()
            }
          })
        },
        input => {
          let edit = input.edit(path.path, sig)
          scheduler.add(
            dispatch(
              PdfTextEditCommitted(owner~, epoch~, path~, generation~, edit~),
            ),
          )
        },
        () => scheduler.add(dispatch(PdfEditUndoRequested)),
        () => scheduler.add(dispatch(PdfEditRedoRequested)),
      )
    },
    kind=@cmd.after_render,
  )
}

///|
extern "js" fn clear_pdf_pending_history(surface_id : String) -> Unit =
  #|id => {
  #|  const host = typeof document === "object" ? document.getElementById(id) : null;
  #|  if (!host) return;
  #|  delete host.__openSeekPdfEditor?.pendingHistory;
  #|  for (const el of Array.from(host.querySelectorAll(".pdf-inplace-hot-swap-preview"))) {
  #|    if (el.parentNode) el.parentNode.removeChild(el);
  #|  }
  #|}

///|
extern "js" fn mount_pdf_text_edit_overlay(
  surface_id : String,
  create_renderer : () -> @js.Value,
  lines_json : String,
  pending_json : String,
  restoring : Bool,
  edit_label : String,
  readonly_label : String,
  preview_error : String,
  open_input : (Int32) -> PdfInput,
  rematch : (PdfInput, (Int32) -> Unit) -> Unit,
  update_input : (PdfInput, String, Int32) -> Unit,
  original_layout : (PdfInput) -> String,
  preview : (PdfInput, Double) -> @js.Promise[String],
  on_commit : (PdfInput) -> Unit,
  on_undo : () -> Unit,
  on_redo : () -> Unit,
) -> Unit =
  #|(surfaceId, createRenderer, linesJson, pendingJson, restoring, editLabel, readonlyLabel, previewError, openInput, rematch, updateInput, originalLayout, preview, onCommit, onUndo, onRedo) => {
  #|  if (typeof document !== "object") return;
  #|  const host = document.getElementById(surfaceId);
  #|  if (!host) return;
  #|  const lines = JSON.parse(linesJson);
  #|  const pending = new Set(JSON.parse(pendingJson));
  #|  const session = host.__officeViewerPdf;
  #|  if (host.__openSeekPdfEditor?.refresh(session, lines, pending, restoring, openInput, rematch, preview, onCommit)) return;
  #|  host.__openSeekPdfEditor?.dispose();
  #|  const controller = {};
  #|  host.__openSeekPdfEditor = controller;
  #|  host.dataset.pdfEditMode = "true";
  #|  let disposed = false;
  #|  const renderer = createRenderer();
  #|  const isBusy = () => restoring || pending.size > 0 || Boolean(session?.editSwap);
  #|  const byPage = new Map();
  #|  const indexLines = rows => {
  #|    byPage.clear();
  #|    for (const line of rows) {
  #|      const list = byPage.get(line.page) || [];
  #|      list.push(line);
  #|      byPage.set(line.page, list);
  #|    }
  #|  };
  #|  indexLines(lines);
  #|  const stopSurfaceBubble = (ev) => {
  #|    ev.stopPropagation();
  #|  };
  #|  const bindEditLayerIsolation = (layer) => {
  #|    if (layer.dataset.isolated === "true") return;
  #|    layer.dataset.isolated = "true";
  #|    for (const evtName of ["pointerdown", "mousedown", "click", "dblclick", "keydown", "keyup"]) {
  #|      layer.addEventListener(evtName, stopSurfaceBubble);
  #|    }
  #|  };
  #|  // PDF coordinates drive both hit testing and painting, including page rotation.
  #|  const geometry = (page, viewport) => {
  #|    const sx = page.clientWidth / viewport.width;
  #|    const sy = page.clientHeight / viewport.height;
  #|    const point = (x, y) => {
  #|      const [px, py] = viewport.convertToViewportPoint(x, y);
  #|      return [px * sx, py * sy];
  #|    };
  #|    const rect = (l, b, r, t) => {
  #|      const [x, y] = point(l, b), [xx, yy] = point(r, t);
  #|      return { left: Math.min(x, xx), top: Math.min(y, yy), width: Math.abs(xx-x), height: Math.abs(yy-y) };
  #|    };
  #|    return { rect, viewport };
  #|  };
  #|  const position = (el, rect) => {
  #|    for (const key of ["left", "top", "width", "height"]) el.style[key] = rect[key] + "px";
  #|  };
  #|  const bounds = (geom, line) => geom.rect(line.trimmed_min_x, line.trimmed_min_y, line.trimmed_max_x, line.trimmed_max_y);
  #|  const projectCarets = (block, geom) => {
  #|    const stops = [];
  #|    for (const span of block.spans) {
  #|      for (const [index, x] of span.carets) {
  #|        const rect = geom.rect(x, span.min_y, x, span.max_y);
  #|        if (geom.viewport.rotation % 180 !== 0) rect.height = 1.5;
  #|        else rect.width = 1.5;
  #|        stops.push({ ...rect, index, row: span.line_index, x, span });
  #|      }
  #|    }
  #|    return stops;
  #|  };
  #|  const distance = (r, x, y) =>
  #|    Math.hypot(Math.max(r.left-x, 0, x-r.left-r.width), Math.max(r.top-y, 0, y-r.top-r.height));
  #|  const nearest = (list, score) => list.reduce((a,b) => score(a) <= score(b) ? a : b);
  #|  let activeInput = null;
  #|  const layoutBoxes = () => {
  #|    if (disposed) return;
  #|    const session = host.__officeViewerPdf;
  #|    const viewer = session?.viewer;
  #|    if (!viewer) return;
  #|    const pages = host.querySelectorAll(".pdfViewer .page[data-page-number]");
  #|    for (const pageEl of pages) {
  #|      const pageNum = Number.parseInt(pageEl.dataset.pageNumber || "", 10);
  #|      if (!Number.isInteger(pageNum) || pageNum < 1) continue;
  #|      const pageView = viewer.getPageView?.(pageNum - 1);
  #|      const viewport = pageView?.viewport;
  #|      if (!viewport || typeof viewport.convertToViewportPoint !== "function") continue;
  #|      // The retained canvas wrapper survives a page redraw without detaching
  #|      // the focused textarea or interrupting its input method.
  #|      const wrapper = pageEl.querySelector(".canvasWrapper");
  #|      if (!wrapper) continue;
  #|      let layer = wrapper.querySelector(":scope > .pdf-inplace-edit-layer");
  #|      if (!layer) {
  #|        layer = document.createElement("div");
  #|        layer.className = "pdf-inplace-edit-layer";
  #|        wrapper.appendChild(layer);
  #|      }
  #|      bindEditLayerIsolation(layer);
  #|      const pageLines = byPage.get(pageNum) || [];
  #|      const seen = new Set();
  #|      for (let pageLineIndex = 0; pageLineIndex < pageLines.length; pageLineIndex++) {
  #|        const line = pageLines[pageLineIndex];
  #|        seen.add(line.line_id);
  #|        const geom = geometry(pageEl, viewport);
  #|        const trimmed = bounds(geom, line);
  #|        let box = layer.querySelector(`[data-pdf-edit-line="${CSS.escape(line.line_id)}"]`);
  #|        if (!box) {
  #|          box = document.createElement("button");
  #|          box.type = "button";
  #|          box.dataset.pdfEditLine = line.line_id;
  #|          box.dataset.pdfEditPage = String(line.page);
  #|          layer.appendChild(box);
  #|        }
  #|        box.className = line.editable ? "pdf-inplace-line-box" : "pdf-inplace-line-box readonly";
  #|        box.disabled = restoring || !line.editable || pending.has(line.line_id);
  #|        box.title = line.editable ? line.text : readonlyLabel;
  #|        box.setAttribute("aria-label", line.editable ? `${editLabel}: ${line.text}` : `${readonlyLabel}: ${line.text}`);
  #|        box.style.left = `${trimmed.left - 1}px`;
  #|        box.style.top = `${trimmed.top - 0.5}px`;
  #|        box.style.width = `${trimmed.width + 2}px`;
  #|        box.style.height = `${trimmed.height + 1}px`;
  #|        box.onpointerdown = line.editable ? ev => {
  #|          if (!activeInput || ev.button !== 0 || disposed || box.disabled) return;
  #|          ev.preventDefault();
  #|          activeInput.commit();
  #|          openInlineEditor(pageEl, layer, box, line, geometry(pageEl, viewport), {x: ev.clientX, y: ev.clientY});
  #|        } : null;
  #|        box.onclick = line.editable ? (ev) => {
  #|          ev.preventDefault();
  #|          ev.stopPropagation();
  #|          if (disposed || box.disabled) return;
  #|          const clickPt = ev.detail > 0 ? { x: ev.clientX, y: ev.clientY } : null;
  #|          const latestGeom = geometry(pageEl, viewport);
  #|          openInlineEditor(pageEl, layer, box, line, latestGeom, clickPt);
  #|        } : null;
  #|        if (activeInput?.line === line && activeInput.el.isConnected) {
  #|          activeInput.box = box;
  #|          box.style.visibility = "hidden";
  #|          activeInput.relayout(geom);
  #|        }
  #|      }
  #|      for (const child of Array.from(layer.querySelectorAll("[data-pdf-edit-line]"))) {
  #|        if (!seen.has(child.dataset.pdfEditLine)) child.remove();
  #|      }
  #|    }
  #|  };
  #|  const closeActiveInput = (restoreFocus, keepPreview = false) => {
  #|    const active = activeInput;
  #|    if (!active) return;
  #|    activeInput = null;
  #|    active.close(keepPreview);
  #|    active.box.style.visibility = "";
  #|    if (restoreFocus && !disposed) active.box.focus({ preventScroll: true });
  #|  };
  #|  const openInlineEditor = (pageEl, layer, box, line, geom, clickPt) => {
  #|    if (disposed || restoring || pending.has(line.line_id) || activeInput?.line === line) return;
  #|    closeActiveInput(false);
  #|    const model = openInput(line.index);
  #|    const original = JSON.parse(originalLayout(model));
  #|    const editor = document.createElement("textarea");
  #|    editor.className = "pdf-inplace-edit-input";
  #|    editor.dataset.pdfEditInput = line.line_id;
  #|    editor.setAttribute("aria-label", editLabel);
  #|    editor.spellcheck = false;
  #|    editor.wrap = "off";
  #|    editor.value = line.text;
  #|    const frame = document.createElement("div");
  #|    frame.className = "pdf-inplace-frame";
  #|    const feedback = document.createElement("div");
  #|    feedback.className = "pdf-inplace-feedback";
  #|    feedback.setAttribute("role", "status");
  #|    const marks = document.createElement("div");
  #|    marks.className = "pdf-inplace-marks";
  #|    let canvas = document.createElement("canvas");
  #|    canvas.className = "pdf-inplace-preview";
  #|    canvas.hidden = true;
  #|    layer.append(canvas, frame, marks, feedback, editor);
  #|    box.style.visibility = "hidden";
  #|    let block = original, rendered = line.text;
  #|    let stops = [], composing = false, finished = false;
  #|    let revision = 0, queued = false, busy = false;
  #|    let job, preferredRow;
  #|    const focusOffset = () => editor.selectionDirection === "backward" ? editor.selectionStart : editor.selectionEnd;
  #|    // Two visual rows can share one logical offset at a soft wrap.
  #|    const stopAt = index => nearest(stops, s =>
  #|      Math.abs(s.index - index) * 2 + (s.row === preferredRow ? 0 : 1));
  #|    const paintSelection = () => {
  #|      if (finished || !stops.length) return;
  #|      const caret = stopAt(focusOffset());
  #|      editor.style.left = caret.left + "px";
  #|      editor.style.top = caret.top + "px";
  #|      editor.style.height = caret.height + "px";
  #|      feedback.style.left = caret.left + "px";
  #|      feedback.style.top = caret.top + caret.height + "px";
  #|      marks.replaceChildren();
  #|      const mark = (rect, cls) => {
  #|        const el = document.createElement("div");
  #|        el.className = cls;
  #|        position(el, rect);
  #|        marks.appendChild(el);
  #|      };
  #|      const { selectionStart: start, selectionEnd: end } = editor;
  #|      if (start === end || rendered !== editor.value) {
  #|        mark(caret, "pdf-inplace-caret");
  #|        return;
  #|      }
  #|      for (let i = 1; i < stops.length; i++) {
  #|        const a = stops[i-1], b = stops[i];
  #|        if (a.span !== b.span || a.index >= end || b.index <= start) continue;
  #|        mark(geom.rect(a.x, a.span.min_y, b.x, a.span.max_y), "pdf-inplace-selection");
  #|      }
  #|    };
  #|    const layout = () => {
  #|      stops = projectCarets(block, geom);
  #|      const rect = bounds(geom, block);
  #|      position(frame, rect);
  #|      paintSelection();
  #|    };
  #|    const hit = pt => {
  #|      const r = layer.getBoundingClientRect();
  #|      const x = (pt.x - r.left) * layer.clientWidth / r.width;
  #|      const y = (pt.y - r.top) * layer.clientHeight / r.height;
  #|      const stop = nearest(stops, s => distance(s, x, y));
  #|      preferredRow = stop.row;
  #|      return stop.index;
  #|    };
  #|    const select = (from, to) => {
  #|      editor.setSelectionRange(Math.min(from, to), Math.max(from, to), from > to ? "backward" : "forward");
  #|      paintSelection();
  #|    };
  #|    let anchor;
  #|    frame.onpointerdown = ev => {
  #|      ev.preventDefault();
  #|      if (finished || composing) return;
  #|      frame.setPointerCapture(ev.pointerId);
  #|      const at = hit(ev);
  #|      anchor = ev.shiftKey ? (editor.selectionDirection === "backward" ? editor.selectionEnd : editor.selectionStart) : at;
  #|      select(anchor, at);
  #|    };
  #|    frame.onpointermove = ev => {
  #|      if (frame.hasPointerCapture(ev.pointerId)) select(anchor, hit(ev));
  #|    };
  #|    frame.ondblclick = ev => {
  #|      const at = hit(ev);
  #|      const word = new Intl.Segmenter(undefined, {granularity:"word"}).segment(editor.value).containing(at);
  #|      if (word) select(word.index, word.index + word.segment.length);
  #|    };
  #|    editor.addEventListener("selectionchange", paintSelection);
  #|    editor.addEventListener("select", paintSelection);
  #|    // One in-flight page, one pending draft. Render off screen and publish
  #|    // the pixels and their matching caret map together, only for the latest edit.
  #|    const render = async () => {
  #|      if (busy || finished || !queued) return;
  #|      queued = false;
  #|      busy = true;
  #|      const seq = revision;
  #|      const current = () => !finished && seq === revision && layer.isConnected;
  #|      const text = editor.value;
  #|      job = {};
  #|      try {
  #|        const source = pageEl.querySelector(".canvasWrapper > canvas:not(.hiddenCanvasElement)");
  #|        const viewport = geom.viewport;
  #|        const epsilon = 0.01 / (viewport.scale * Math.max(source.width/viewport.width,source.height/viewport.height));
  #|        const reply = JSON.parse(await preview(model,epsilon));
  #|        if (!current()) return;
  #|        if (reply.kind !== "preview") {
  #|          feedback.textContent = reply.message || previewError;
  #|          return;
  #|        }
  #|        const next = await renderer.paint(job, reply.data_base64, reply.area, viewport, source, current);
  #|        if (!current()) return;
  #|        next.className = canvas.className;
  #|        canvas.replaceWith(next);
  #|        canvas = next;
  #|        rendered = text;
  #|        block = reply.block;
  #|        feedback.textContent = "";
  #|        layout();
  #|      } catch (err) {
  #|        if (current()) feedback.textContent = previewError;
  #|      } finally {
  #|        job = null;
  #|        busy = false;
  #|        if (queued) render();
  #|      }
  #|    };
  #|    const schedulePreview = () => {
  #|      revision++;
  #|      job?.task?.cancel();
  #|      queued = false;
  #|      if (composing) return;
  #|      feedback.textContent = "";
  #|      if (editor.value === line.text) {
  #|        canvas.hidden = true;
  #|        block = original;
  #|        rendered = line.text;
  #|        layout();
  #|        return;
  #|      }
  #|      queued = true;
  #|      queueMicrotask(render);
  #|    };
  #|    const close = keepPreview => {
  #|      finished = true;
  #|      queued = false;
  #|      job?.task?.cancel();
  #|      editor.remove();
  #|      frame.remove();
  #|      marks.remove();
  #|      feedback.remove();
  #|      if (keepPreview && !canvas.hidden) {
  #|        canvas.classList.add("pdf-inplace-hot-swap-preview");
  #|        canvas.dataset.pending = line.line_id;
  #|      }
  #|      else canvas.remove();
  #|    };
  #|    const commit = () => {
  #|      if (disposed || finished || editor.readOnly) return;
  #|      if (editor.value === line.text) {
  #|        closeActiveInput(true);
  #|        return;
  #|      }
  #|      finished = true;
  #|      pending.add(line.line_id);
  #|      activeInput.box.disabled = true;
  #|      closeActiveInput(false, true);
  #|      onCommit(model);
  #|    };
  #|    editor.oncompositionstart = () => { composing = true; schedulePreview(); };
  #|    editor.oncompositionupdate = ev => { feedback.textContent = ev.data; };
  #|    editor.oncompositionend = () => { composing = false; schedulePreview(); };
  #|    editor.oninput = () => {
  #|      updateInput(model, editor.value, editor.selectionStart);
  #|      schedulePreview();
  #|    };
  #|    editor.onpaste = ev => {
  #|      ev.preventDefault();
  #|      const text = ev.clipboardData.getData("text/plain").replace(/[\r\n]+/g, " ");
  #|      if (!text) return;
  #|      editor.setRangeText(text, editor.selectionStart, editor.selectionEnd, "end");
  #|      editor.oninput();
  #|    };
  #|    editor.onkeydown = ev => {
  #|      if (composing || ev.isComposing || ev.keyCode === 229) return;
  #|      if (ev.key === "Enter" || ev.key === "Escape") {
  #|        ev.preventDefault();
  #|        if (ev.key === "Enter") commit();
  #|        else closeActiveInput(true);
  #|        return;
  #|      }
  #|      if (["ArrowUp", "ArrowDown", "Home", "End"].includes(ev.key) && !ev.metaKey && !ev.ctrlKey) {
  #|        const focus = stopAt(focusOffset());
  #|        const row = focus.row + (ev.key === "ArrowUp" ? -1 : ev.key === "ArrowDown" ? 1 : 0);
  #|        const candidates = stops.filter(s => s.row === row);
  #|        if (!candidates.length) return;
  #|        ev.preventDefault();
  #|        const to = ev.key === "Home" ? candidates[0] : ev.key === "End" ? candidates.at(-1) :
  #|          nearest(candidates, s => Math.abs(s.x - focus.x));
  #|        const from = editor.selectionDirection === "backward" ? editor.selectionEnd : editor.selectionStart;
  #|        preferredRow = to.row;
  #|        select(ev.shiftKey ? from : to.index, to.index);
  #|      }
  #|    };
  #|    editor.onblur = commit;
  #|    activeInput = {
  #|      line, box, el: editor, close, commit,
  #|      refresh(rows) {
  #|        let match;
  #|        rematch(model, i => { match = rows[i]; });
  #|        if (!match) {
  #|          // Keep the text selectable for recovery instead of writing to
  #|          // a block whose identity changed during the preceding save.
  #|          feedback.textContent = previewError;
  #|          editor.readOnly = true;
  #|          return;
  #|        }
  #|        line = this.line = match;
  #|        editor.dataset.pdfEditInput = line.line_id;
  #|        schedulePreview();
  #|      },
  #|      relayout(next) {
  #|        const changed = geom.viewport !== next.viewport;
  #|        geom = next;
  #|        layout();
  #|        if (changed && !finished) schedulePreview();
  #|      },
  #|    };
  #|    layout();
  #|    editor.focus({ preventScroll: true });
  #|    if (clickPt) {
  #|      const index = hit(clickPt);
  #|      select(index, index);
  #|    } else select(0, editor.value.length);
  #|  };
  #|  const runHistory = (kind) => {
  #|    if (kind === "redo") onRedo();
  #|    else onUndo();
  #|  };
  #|  // An undo/redo pressed while a save is in flight runs once the save and
  #|  // page hot swap settle; a failed save discards it (clear_pdf_pending_history).
  #|  const flushPendingHistory = () => {
  #|    if (disposed || isBusy() || activeInput) return false;
  #|    const kind = controller.pendingHistory;
  #|    if (!kind) return false;
  #|    delete controller.pendingHistory;
  #|    runHistory(kind);
  #|    return true;
  #|  };
  #|  const onWindowKeyDown = (ev) => {
  #|    if (disposed) return;
  #|    if (!isBusy() && activeInput) return;
  #|    const tgt = ev.target;
  #|    if (tgt instanceof Element) {
  #|      if (tgt.tagName === "INPUT" || tgt.tagName === "TEXTAREA" || tgt.closest('[contenteditable="true"]')) {
  #|        return;
  #|      }
  #|    }
  #|    if (!(ev.metaKey || ev.ctrlKey) || ev.altKey) return;
  #|    const k = (ev.key || "").toLowerCase();
  #|    let kind = null;
  #|    if (k === "z" && ev.shiftKey) kind = "redo";
  #|    else if (k === "y" && ev.ctrlKey && !ev.metaKey && !ev.shiftKey) kind = "redo";
  #|    else if (k === "z" && !ev.shiftKey) kind = "undo";
  #|    if (!kind) return;
  #|    ev.preventDefault();
  #|    if (isBusy()) {
  #|      controller.pendingHistory = kind;
  #|      return;
  #|    }
  #|    runHistory(kind);
  #|  };
  #|  // Capture phase: the edit layer stops keydown bubbling, and closing an
  #|  // editor (Escape or an unchanged commit) returns focus to its line box.
  #|  window.addEventListener("keydown", onWindowKeyDown, true);
  #|  let frame = 0;
  #|  const scheduleLayout = () => {
  #|    if (disposed || frame) return;
  #|    frame = requestAnimationFrame(() => {
  #|      frame = 0;
  #|      layoutBoxes();
  #|    });
  #|  };
  #|  const eventBus = host.__officeViewerPdf?.bus || host.__officeViewerPdf?.eventBus;
  #|  const busEvents = ["pagerendered", "scalechanging", "rotationchanging", "pagesloaded"];
  #|  if (eventBus && typeof eventBus.on === "function") {
  #|    for (const name of busEvents) eventBus.on(name, scheduleLayout);
  #|  }
  #|  let observer = null;
  #|  const pdfViewerEl = host.querySelector(".pdfViewer");
  #|  if (pdfViewerEl && typeof MutationObserver === "function") {
  #|    observer = new MutationObserver((records) => {
  #|      if (disposed) return;
  #|      for (const rec of records) {
  #|        if (rec.target instanceof Element && rec.target.closest(".pdf-inplace-edit-layer")) continue;
  #|        scheduleLayout();
  #|        return;
  #|      }
  #|    });
  #|    observer.observe(pdfViewerEl, { childList: true, subtree: true });
  #|  }
  #|  controller.draft = () => activeInput && activeInput.el.value !== activeInput.line.text ?
  #|    activeInput.el.value : "";
  #|  controller.refresh = (current, rows, nextPending, nextRestoring, nextOpen, nextRematch, nextPreview, nextCommit) => {
  #|    if (disposed || current !== session) return false;
  #|    preview = nextPreview;
  #|    onCommit = nextCommit;
  #|    openInput = nextOpen;
  #|    rematch = nextRematch;
  #|    restoring = nextRestoring;
  #|    pending.clear();
  #|    for (const id of nextPending) pending.add(id);
  #|    for (const canvas of host.querySelectorAll(".pdf-inplace-hot-swap-preview")) {
  #|      if (!pending.has(canvas.dataset.pending)) delete canvas.dataset.pending;
  #|    }
  #|    indexLines(rows);
  #|    activeInput?.refresh(rows);
  #|    layoutBoxes();
  #|    return true;
  #|  };
  #|  controller.afterRefresh = () => {
  #|    for (const el of host.querySelectorAll(".pdf-inplace-hot-swap-preview")) {
  #|      if (!el.dataset.pending) el.remove();
  #|    }
  #|    layoutBoxes();
  #|    flushPendingHistory();
  #|  };
  #|  controller.dispose = () => {
  #|    disposed = true;
  #|    renderer.dispose();
  #|    delete host.__openSeekPdfEditor;
  #|    window.removeEventListener("keydown", onWindowKeyDown, true);
  #|    if (frame) cancelAnimationFrame(frame);
  #|    frame = 0;
  #|    if (eventBus && typeof eventBus.off === "function") {
  #|      for (const name of busEvents) eventBus.off(name, scheduleLayout);
  #|    }
  #|    if (observer) observer.disconnect();
  #|    closeActiveInput(false);
  #|    delete host.dataset.pdfEditMode;
  #|    for (const layer of host.querySelectorAll(".pdf-inplace-edit-layer")) layer.remove();
  #|  };
  #|  layoutBoxes();
  #|  flushPendingHistory();
  #|}

///|
extern "js" fn dispose_pdf_text_edit_overlay(surface_id : String) -> Unit =
  #|id => {
  #|  const host = typeof document === "object" ? document.getElementById(id) : null;
  #|  host?.__openSeekPdfEditor?.dispose();
  #|}
