// Scoped in-container text Range finder backed by the W3C CSS Custom Highlight
// API (`CSS.highlights`). Operates strictly inside the target reading pane
// (`#transcript`, `#markdown-viewer-host`, or `#semantic-review-host`) without
// mutating DOM nodes or touching sidebar/topbar/find-input chrome.

///|
// language = javascript
extern "js" fn dom_find_supported() -> Bool =
  #|() => typeof CSS !== 'undefined' && !!CSS.highlights && typeof Highlight === 'function'

///|
// language = javascript
extern "js" fn dom_find_clear() -> Unit =
  #|() => {
  #|  if (typeof window === 'object' && window.__openseekDomFind) {
  #|    window.__openseekDomFind.ranges = [];
  #|    window.__openseekDomFind.activeIndex = -1;
  #|    window.__openseekDomFind.anchorRange = null;
  #|  }
  #|  if (typeof CSS !== 'undefined' && CSS.highlights) {
  #|    CSS.highlights.delete('page-find-match');
  #|    CSS.highlights.delete('page-find-active');
  #|  }
  #|}

///|
// language = javascript
extern "js" fn dom_find_search(
  container_id : String,
  query : String,
  new_session : Bool,
  scroll : Bool,
) -> FixedArray[Int32] =
  #|(containerId, query, newSession, shouldScroll) => {
  #|  if (typeof window !== 'object' || typeof document !== 'object' || typeof CSS === 'undefined' || !CSS.highlights || typeof Highlight !== 'function') {
  #|    return [0, 0];
  #|  }
  #|  const st = (window.__openseekDomFind ||= {
  #|    containerId: '',
  #|    ranges: [],
  #|    activeIndex: -1,
  #|    anchorRange: null,
  #|    reveal(root, range) {
  #|      const startEl = range.startContainer.nodeType === 1 ? range.startContainer : range.startContainer.parentElement;
  #|      let vScroller = null;
  #|      let hScroller = null;
  #|      for (let cur = startEl; cur; cur = cur === root ? null : cur.parentElement) {
  #|        const cs = getComputedStyle(cur);
  #|        if (!vScroller && cur.scrollHeight > cur.clientHeight + 1 && /(auto|scroll)/.test(cs.overflowY)) vScroller = cur;
  #|        if (!hScroller && cur.scrollWidth > cur.clientWidth + 1 && /(auto|scroll)/.test(cs.overflowX)) hScroller = cur;
  #|      }
  #|      const rect = range.getBoundingClientRect();
  #|      if (!rect.width && !rect.height) return;
  #|      if (vScroller) {
  #|        const sr = vScroller.getBoundingClientRect();
  #|        const topPad = Math.min(56, sr.height * 0.25);
  #|        const botPad = Math.min(28, sr.height * 0.2);
  #|        if (rect.top < sr.top + topPad || rect.bottom > sr.bottom - botPad) {
  #|          vScroller.scrollTop += (rect.top + rect.height / 2) - (sr.top + sr.height / 2);
  #|        }
  #|      }
  #|      if (hScroller) {
  #|        const sr = hScroller.getBoundingClientRect();
  #|        if (rect.left < sr.left + 16 || rect.right > sr.right - 16) {
  #|          hScroller.scrollLeft += (rect.left + rect.width / 2) - (sr.left + sr.width / 2);
  #|        }
  #|      }
  #|    },
  #|    paint(ranges, activeIdx) {
  #|      if (!ranges.length) {
  #|        CSS.highlights.delete('page-find-match');
  #|        CSS.highlights.delete('page-find-active');
  #|        return;
  #|      }
  #|      const inactive = [];
  #|      for (let i = 0; i < ranges.length; i++) {
  #|        if (i !== activeIdx) inactive.push(ranges[i]);
  #|      }
  #|      if (inactive.length) CSS.highlights.set('page-find-match', new Highlight(...inactive));
  #|      else CSS.highlights.delete('page-find-match');
  #|      if (activeIdx >= 0 && activeIdx < ranges.length) {
  #|        CSS.highlights.set('page-find-active', new Highlight(ranges[activeIdx]));
  #|      } else {
  #|        CSS.highlights.delete('page-find-active');
  #|      }
  #|    },
  #|  });
  #|  const root = document.getElementById(containerId);
  #|  if (!root || !query) {
  #|    st.ranges = [];
  #|    st.activeIndex = -1;
  #|    CSS.highlights.delete('page-find-match');
  #|    CSS.highlights.delete('page-find-active');
  #|    return [0, 0];
  #|  }
  #|  if (newSession || st.containerId !== containerId) {
  #|    st.containerId = containerId;
  #|    st.anchorRange = null;
  #|    st.activeIndex = -1;
  #|  }
  #|  let needle = '';
  #|  for (const ch of query) needle += ch.toLowerCase();
  #|  const needleLen = needle.length;
  #|  if (!needleLen) return [0, 0];
  #|  const MAX_MATCHES = 4000;
  #|  const SKIP_TAGS = new Set(['SCRIPT', 'STYLE', 'SVG', 'NOSCRIPT', 'TEMPLATE']);
  #|  const ranges = [];
  #|  let runChunks = [];
  #|  let runText = '';
  #|  const locateOffset = offset => {
  #|    let lo = 0, hi = runChunks.length - 1;
  #|    while (lo < hi) {
  #|      const mid = (lo + hi) >> 1;
  #|      if (runChunks[mid].end <= offset) lo = mid + 1;
  #|      else hi = mid;
  #|    }
  #|    const c = runChunks[lo];
  #|    return [c.node, offset - c.start];
  #|  };
  #|  const locateEndOffset = offset => {
  #|    let lo = 0, hi = runChunks.length - 1;
  #|    while (lo < hi) {
  #|      const mid = (lo + hi) >> 1;
  #|      if (runChunks[mid].end < offset) lo = mid + 1;
  #|      else hi = mid;
  #|    }
  #|    const c = runChunks[lo];
  #|    return [c.node, offset - c.start];
  #|  };
  #|  const flushRun = () => {
  #|    if (!runText) return;
  #|    if (ranges.length < MAX_MATCHES && runText.length >= needleLen) {
  #|      const lower = runText.toLowerCase();
  #|      if (lower.length === runText.length) {
  #|        let from = 0;
  #|        while (ranges.length < MAX_MATCHES && from <= lower.length - needleLen) {
  #|          const hit = lower.indexOf(needle, from);
  #|          if (hit < 0) break;
  #|          const [sn, so] = locateOffset(hit);
  #|          const [en, eo] = locateEndOffset(hit + needleLen);
  #|          const r = new Range();
  #|          r.setStart(sn, so);
  #|          r.setEnd(en, eo);
  #|          ranges.push(r);
  #|          from = hit + needleLen;
  #|        }
  #|      } else {
  #|        let folded = '';
  #|        const starts = [], ends = [];
  #|        let raw = 0;
  #|        for (const ch of runText) {
  #|          const nextRaw = raw + ch.length;
  #|          const piece = ch.toLowerCase();
  #|          for (let k = 0; k < piece.length; k++) { starts.push(raw); ends.push(nextRaw); }
  #|          folded += piece;
  #|          raw = nextRaw;
  #|        }
  #|        let from = 0;
  #|        while (ranges.length < MAX_MATCHES && from <= folded.length - needleLen) {
  #|          const hit = folded.indexOf(needle, from);
  #|          if (hit < 0) break;
  #|          const [sn, so] = locateOffset(starts[hit]);
  #|          const [en, eo] = locateEndOffset(ends[hit + needleLen - 1]);
  #|          const r = new Range();
  #|          r.setStart(sn, so);
  #|          r.setEnd(en, eo);
  #|          ranges.push(r);
  #|          from = hit + needleLen;
  #|        }
  #|      }
  #|    }
  #|    runChunks = [];
  #|    runText = '';
  #|  };
  #|  let rootSelectable = false;
  #|  for (let cur = root; cur; cur = cur.parentElement) {
  #|    const cs = getComputedStyle(cur);
  #|    const us = cs.userSelect || cs.webkitUserSelect || 'auto';
  #|    if (us !== 'auto') { rootSelectable = us !== 'none'; break; }
  #|  }
  #|  const walk = (el, parentSelectable) => {
  #|    for (let child = el.firstChild; child && ranges.length < MAX_MATCHES; child = child.nextSibling) {
  #|      if (child.nodeType === 3) {
  #|        if (parentSelectable) {
  #|          const val = child.nodeValue;
  #|          if (val) {
  #|            runChunks.push({ node: child, start: runText.length, end: runText.length + val.length });
  #|            runText += val;
  #|          }
  #|        }
  #|      } else if (child.nodeType === 1) {
  #|        if (child.tagName === 'BR') { flushRun(); continue; }
  #|        if (child.hidden || child.getAttribute('aria-hidden') === 'true' || SKIP_TAGS.has(child.tagName)) continue;
  #|        let cs = null;
  #|        if (child.getClientRects().length === 0) {
  #|          cs = getComputedStyle(child);
  #|          if (cs.display !== 'contents') continue;
  #|        }
  #|        if (!cs) cs = getComputedStyle(child);
  #|        const inline = cs.display === 'inline' || cs.display === 'contents';
  #|        const cl = child.classList;
  #|        const us = cs.userSelect || cs.webkitUserSelect || 'auto';
  #|        const sel = cl.contains('margin') ? false : cl.contains('view-lines') ? true : (us === 'auto' ? parentSelectable : us !== 'none');
  #|        if (!inline) flushRun();
  #|        walk(child, sel);
  #|        if (!inline) flushRun();
  #|      }
  #|    }
  #|  };
  #|  walk(root, rootSelectable);
  #|  flushRun();
  #|  st.ranges = ranges;
  #|  const total = ranges.length;
  #|  if (!total) {
  #|    st.activeIndex = -1;
  #|    st.paint([], -1);
  #|    return [0, 0];
  #|  }
  #|  let idx = 0;
  #|  if (st.anchorRange && st.anchorRange.startContainer?.isConnected && root.contains(st.anchorRange.startContainer)) {
  #|    let lo = 0, hi = total;
  #|    while (lo < hi) {
  #|      const mid = (lo + hi) >> 1;
  #|      if (ranges[mid].compareBoundaryPoints(Range.START_TO_START, st.anchorRange) < 0) lo = mid + 1;
  #|      else hi = mid;
  #|    }
  #|    idx = lo < total ? lo : 0;
  #|  } else {
  #|    const rootTop = root.getBoundingClientRect().top + 8;
  #|    let lo = 0, hi = total;
  #|    while (lo < hi) {
  #|      const mid = (lo + hi) >> 1;
  #|      if (ranges[mid].getBoundingClientRect().bottom < rootTop) lo = mid + 1;
  #|      else hi = mid;
  #|    }
  #|    idx = lo < total ? lo : 0;
  #|    const anchor = ranges[idx].cloneRange();
  #|    anchor.collapse(true);
  #|    st.anchorRange = anchor;
  #|  }
  #|  st.activeIndex = idx;
  #|  st.paint(ranges, idx);
  #|  if (shouldScroll) st.reveal(root, ranges[idx]);
  #|  return [idx + 1, total];
  #|}

///|
// language = javascript
extern "js" fn dom_find_step(
  container_id : String,
  backward : Bool,
) -> FixedArray[Int32] =
  #|(containerId, backward) => {
  #|  if (typeof window !== 'object' || typeof document !== 'object' || !window.__openseekDomFind) return [0, 0];
  #|  const st = window.__openseekDomFind;
  #|  const root = document.getElementById(containerId);
  #|  const ranges = st.ranges || [];
  #|  const total = ranges.length;
  #|  if (!root || st.containerId !== containerId || !total) return [0, 0];
  #|  const base = st.activeIndex >= 0 && st.activeIndex < total ? st.activeIndex : 0;
  #|  const idx = (base + (backward ? -1 : 1) + total) % total;
  #|  st.activeIndex = idx;
  #|  const anchor = ranges[idx].cloneRange();
  #|  anchor.collapse(true);
  #|  st.anchorRange = anchor;
  #|  st.paint(ranges, idx);
  #|  st.reveal(root, ranges[idx]);
  #|  return [idx + 1, total];
  #|}
