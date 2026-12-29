///|
/// Focus `#page-find-input` after render, optionally selecting its text so a
/// fresh Cmd/Ctrl+F chord lets the reader type a replacement query immediately.
pub fn focus_input_after_render(select~ : Bool = false) -> @cmd.Cmd {
  @cmd.custom_cmd(
    _ => focus_find_input_ffi(InputId, select),
    kind=@cmd.after_render,
  )
}

///|
/// Return a non-empty single-line DOM selection only when both endpoints lie
/// inside `container_id`.
pub fn selection_seed_in(container_id : String) -> String? {
  let seed = selection_seed_in_ffi(container_id)
  if seed.is_empty() {
    None
  } else {
    Some(seed)
  }
}

///|
/// Clear any active CSS Custom Highlights and re-collapse `<details>` or
/// Markdown sections that were temporarily expanded only to show a find match.
pub fn clear_dom_find() -> Unit {
  clear_dom_find_ffi()
}

///|
/// Scan `container_id` for case-insensitive literal occurrences of `query`,
/// paint non-mutating `CSS.highlights`, selectively expand only the active
/// match's folded ancestor, and optionally scroll it into view with context.
pub fn dom_find_command(
  container_id : String,
  scope : String,
  query : String,
  target_index : Int32,
  scroll~ : Bool,
  emit : @cmd.Emit[Msg],
) -> @cmd.Cmd {
  @cmd.custom_cmd(
    scheduler => {
      run_dom_find_ffi(container_id, query, target_index, scroll, (
        current,
        total,
      ) => scheduler.add(emit(Counted(scope~, query~, current~, total~))))
    },
    kind=@cmd.after_render,
  )
}

///|
// language = javascript
extern "js" fn focus_find_input_ffi(id : String, select : Bool) -> Unit =
  #|(id, select) => {
  #|  if (typeof document !== "object") return;
  #|  const el = document.getElementById(id);
  #|  if (!el) return;
  #|  el.focus({ preventScroll: true });
  #|  if (select && typeof el.select === "function") el.select();
  #|}

///|
// language = javascript
extern "js" fn selection_seed_in_ffi(container_id : String) -> String =
  #|id => {
  #|  if (typeof window !== "object" || typeof document !== "object") return "";
  #|  const root = document.getElementById(id);
  #|  const sel = window.getSelection?.();
  #|  if (!root || !sel || sel.isCollapsed || !sel.anchorNode || !sel.focusNode) return "";
  #|  if (!root.contains(sel.anchorNode) || !root.contains(sel.focusNode)) return "";
  #|  const text = sel.toString();
  #|  if (!text || text.length > 200 || text.includes("\n") || text.includes("\r")) return "";
  #|  return text;
  #|}

///|
// language = javascript
extern "js" fn clear_dom_find_ffi() -> Unit =
  #|() => {
  #|  if (typeof window !== "object") return;
  #|  if (typeof CSS !== "undefined" && CSS.highlights) {
  #|    CSS.highlights.delete("openseek-find-match");
  #|    CSS.highlights.delete("openseek-find-current");
  #|  }
  #|  const st = window.__openseekPageFind;
  #|  if (!st) return;
  #|  for (const d of st.tempDetails) {
  #|    if (d.isConnected) d.open = false;
  #|  }
  #|  st.tempDetails.clear();
  #|  for (const el of st.tempMarkdown) {
  #|    if (el.isConnected) el.setAttribute("data-markdown-section-hidden", "true");
  #|  }
  #|  st.tempMarkdown.clear();
  #|}

///|
// language = javascript
extern "js" fn run_dom_find_ffi(
  container_id : String,
  query : String,
  target_index : Int32,
  scroll : Bool,
  report : (Int32, Int32) -> Unit,
) -> Unit =
  #|(id, query, targetIndex, scroll, report) => {
  #|  if (typeof window !== "object" || typeof document !== "object") {
  #|    report(0, 0);
  #|    return;
  #|  }
  #|  const st = (window.__openseekPageFind ||= {
  #|    tempDetails: new Set(),
  #|    tempMarkdown: new Set(),
  #|  });
  #|  const restoreTemp = keepNode => {
  #|    for (const d of Array.from(st.tempDetails)) {
  #|      if (!d.isConnected || !keepNode || !d.contains(keepNode)) {
  #|        if (d.isConnected) d.open = false;
  #|        st.tempDetails.delete(d);
  #|      }
  #|    }
  #|    for (const el of Array.from(st.tempMarkdown)) {
  #|      if (!el.isConnected || !keepNode || !el.contains(keepNode)) {
  #|        if (el.isConnected) el.setAttribute("data-markdown-section-hidden", "true");
  #|        st.tempMarkdown.delete(el);
  #|      }
  #|    }
  #|  };
  #|  const clearHighlights = () => {
  #|    if (typeof CSS !== "undefined" && CSS.highlights) {
  #|      CSS.highlights.delete("openseek-find-match");
  #|      CSS.highlights.delete("openseek-find-current");
  #|    }
  #|  };
  #|  const root = document.getElementById(id);
  #|  const needle = query ? Array.from(query).map(ch => ch.toLowerCase()).join("") : "";
  #|  if (!root || !needle) {
  #|    clearHighlights();
  #|    restoreTemp(null);
  #|    report(0, 0);
  #|    return;
  #|  }
  #|  const skipSelector =
  #|    "script, style, noscript, svg, .margin, .line-numbers, .visually-hidden, .page-find-bar, [aria-hidden='true'], [hidden], .hidden, .moonbit-viewer-surface-hidden";
  #|  const ranges = [];
  #|  const maxMatches = 5000;
  #|  const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
  #|  let node;
  #|  while ((node = walker.nextNode()) && ranges.length < maxMatches) {
  #|    const text = node.nodeValue;
  #|    if (!text) continue;
  #|    const parent = node.parentElement;
  #|    if (!parent || parent.closest(skipSelector)) continue;
  #|    const lower = text.toLowerCase();
  #|    if (lower.length === text.length) {
  #|      let from = 0;
  #|      while (ranges.length < maxMatches) {
  #|        const hit = lower.indexOf(needle, from);
  #|        if (hit < 0) break;
  #|        const range = document.createRange();
  #|        range.setStart(node, hit);
  #|        range.setEnd(node, hit + needle.length);
  #|        ranges.push(range);
  #|        from = hit + Math.max(1, needle.length);
  #|      }
  #|    } else {
  #|      let folded = "";
  #|      const ends = [];
  #|      let rawOffset = 0;
  #|      for (const ch of text) {
  #|        const nextRaw = rawOffset + ch.length;
  #|        const piece = ch.toLowerCase();
  #|        for (let i = 0; i < piece.length; i++) {
  #|          folded += piece[i];
  #|          ends.push([rawOffset, nextRaw]);
  #|        }
  #|        rawOffset = nextRaw;
  #|      }
  #|      let from = 0;
  #|      while (ranges.length < maxMatches) {
  #|        const hit = folded.indexOf(needle, from);
  #|        if (hit < 0) break;
  #|        const start = ends[hit][0];
  #|        const end = ends[hit + needle.length - 1][1];
  #|        const range = document.createRange();
  #|        range.setStart(node, start);
  #|        range.setEnd(node, end);
  #|        ranges.push(range);
  #|        from = hit + Math.max(1, needle.length);
  #|      }
  #|    }
  #|  }
  #|  if (ranges.length === 0) {
  #|    clearHighlights();
  #|    restoreTemp(null);
  #|    report(0, 0);
  #|    return;
  #|  }
  #|  const idx = ((targetIndex % ranges.length) + ranges.length) % ranges.length;
  #|  const active = ranges[idx];
  #|  restoreTemp(active.startContainer);
  #|  let ancestor = active.startContainer.parentElement;
  #|  while (ancestor && ancestor !== root) {
  #|    if (ancestor.tagName === "DETAILS" && !ancestor.open) {
  #|      ancestor.open = true;
  #|      st.tempDetails.add(ancestor);
  #|    }
  #|    if (ancestor.getAttribute("data-markdown-section-hidden") === "true") {
  #|      ancestor.removeAttribute("data-markdown-section-hidden");
  #|      st.tempMarkdown.add(ancestor);
  #|    }
  #|    ancestor = ancestor.parentElement;
  #|  }
  #|  if (typeof CSS !== "undefined" && CSS.highlights && typeof Highlight !== "undefined") {
  #|    const others = ranges.filter((_, i) => i !== idx);
  #|    if (others.length > 0) {
  #|      CSS.highlights.set("openseek-find-match", new Highlight(...others));
  #|    } else {
  #|      CSS.highlights.delete("openseek-find-match");
  #|    }
  #|    CSS.highlights.set("openseek-find-current", new Highlight(active));
  #|  }
  #|  if (scroll) {
  #|    let scroller = root;
  #|    let cur = active.startContainer.parentElement;
  #|    while (cur && cur !== root) {
  #|      const style = window.getComputedStyle(cur);
  #|      if (
  #|        (style.overflowY === "auto" || style.overflowY === "scroll") &&
  #|        cur.scrollHeight > cur.clientHeight + 1
  #|      ) {
  #|        scroller = cur;
  #|        break;
  #|      }
  #|      cur = cur.parentElement;
  #|    }
  #|    const rect = active.getBoundingClientRect();
  #|    const box = scroller.getBoundingClientRect();
  #|    if (rect.height > 0 && box.height > 0) {
  #|      const pad = 28;
  #|      if (rect.top < box.top + pad || rect.bottom > box.bottom - pad) {
  #|        const leadIn = Math.min(box.height / 3, Math.max(32, (box.height - rect.height) / 2));
  #|        scroller.scrollTop += rect.top - box.top - leadIn;
  #|      }
  #|    }
  #|  }
  #|  report(idx + 1, ranges.length);
  #|}
