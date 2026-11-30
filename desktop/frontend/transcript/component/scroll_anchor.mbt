///|
/// Logical anchor inside a transcript scroller: the visible stream row (and,
/// when scrolled inside a Markdown body, the specific top-level block within
/// it) plus its offset relative to the scroller's top edge. Storing an anchor
/// instead of only a raw pixel `scrollTop` restores the same content without
/// laying out offscreen rows first, and keeps the reading position aligned if
/// the viewport width changed while away.
#derive(Eq)
struct ScrollAnchor {
  row_id : String?
  row : Int32
  markdown : Int32?
  block : Int32?
  offset : Double
  fallback_top : Double
}

///|
/// Where the reader is in a transcript. `Pinned` follows the tail as content
/// grows; `Unpinned` remembers the visible row/block anchor the reader left on
/// screen. The component reports it when its conversation leaves the screen and
/// receives it back through `Input::scroll` when the conversation returns.
#derive(Eq)
pub(all) enum ScrollPosition {
  Pinned
  Unpinned(ScrollAnchor)
}

///|
pub extend ScrollPosition with Eq::{equal, not_equal}

///|
priv struct CapturedAnchor {
  anchor : ScrollAnchor
  element : @dom.Element?
}

///|
const SCROLL_RESTORE_TOLERANCE : Double = 0.5

///|
/// Number of consecutive quiet animation frames required before stopping
/// post-render anchor stabilization. A single quiet rAF right after
/// `after_render` can fire before the browser's first `content-visibility:
/// auto` proximity update lays out rows adjacent to the restored anchor.
const SCROLL_RESTORE_QUIET_FRAMES : Int32 = 2

///|
const SCROLL_RESTORE_MAX_FRAMES : Int32 = 8

///|
fn fallback_anchor(top : Double) -> ScrollAnchor {
  {
    row_id: None,
    row: -1,
    markdown: None,
    block: None,
    offset: 0.0,
    fallback_top: top,
  }
}

///|
/// Find the first index in `0..<length` whose bottom edge extends below
/// `viewport_top`. Assumes items are ordered top-to-bottom; returns `None`
/// when empty and falls back to the last item if every item ends at or above
/// `viewport_top`.
fn first_visible_index(
  length : Int32,
  viewport_top : Double,
  bottom_at : (Int32) -> Double,
) -> Int32? {
  guard length > 0 else { return None }
  let mut low = 0
  let mut high = length - 1
  let mut found : Int32? = None
  while low <= high {
    let middle = low + (high - low) / 2
    if bottom_at(middle) > viewport_top {
      found = Some(middle)
      high = middle - 1
    } else {
      low = middle + 1
    }
  }
  Some(found.unwrap_or(length - 1))
}

///|
/// Whether the scroller currently sits within a few pixels of its bottom edge.
fn is_scroll_pinned(transcript : @dom.Element) -> Bool {
  transcript.get_scroll_height() -
  transcript.get_scroll_top() -
  transcript.get_client_height() <=
  4.0
}

///|
/// The reader is pinned while the scroller sits within a few pixels of its
/// bottom edge; anything else remembers the visible row/block anchor worth
/// restoring later.
fn scroll_position(transcript : @dom.Element) -> ScrollPosition {
  if is_scroll_pinned(transcript) {
    Pinned
  } else {
    Unpinned(
      capture_anchor_with_element(
        transcript,
        fallback_top=transcript.get_scroll_top(),
      ).anchor,
    )
  }
}

///|
fn is_laid_out_element(element : @dom.Element) -> Bool {
  let rect = element.get_bounding_client_rect()
  rect.get_height() > 0.0 || rect.get_width() > 0.0
}

///|
fn capture_anchor_with_element(
  transcript : @dom.Element,
  fallback_top~ : Double,
) -> CapturedAnchor {
  let viewport_top = transcript.get_bounding_client_rect().get_top()
  guard transcript.query_selector("#stream") is Some(stream) else {
    return { anchor: fallback_anchor(fallback_top), element: None, }
  }
  let rows = stream.get_children()
  guard first_visible_index(rows.length(), viewport_top, index => {
      rows
      .item(index.to_double())
      .to_option()
      .map_or(viewport_top, row => row.get_bounding_client_rect().get_bottom())
    })
    is Some(row_index) &&
    rows.item(row_index.to_double()).to_option() is Some(row_el) else {
    return { anchor: fallback_anchor(fallback_top), element: None, }
  }
  let row_id = row_el
    .get_attribute("id")
    .bind(id => if id.is_empty() { None } else { Some(id) })
  // When the viewport top sits inside a visible Markdown body, refine the
  // anchor to its first visible top-level block so long replies restore
  // accurately without laying out preceding blocks and survive width changes.
  let markdowns = row_el.query_selector_all(".msg-content.markdown")
  let mut md_index = 0
  while md_index < markdowns.length() {
    if markdowns.item(md_index.to_double()).to_option() is Some(markdown_el) {
      let md_rect = markdown_el.get_bounding_client_rect()
      if md_rect.get_height() > 0.0 &&
        md_rect.get_top() <= viewport_top &&
        md_rect.get_bottom() > viewport_top {
        let blocks = markdown_el.get_children()
        if first_visible_index(blocks.length(), viewport_top, index => {
            blocks
            .item(index.to_double())
            .to_option()
            .map_or(viewport_top, block => {
              block.get_bounding_client_rect().get_bottom()
            })
          })
          is Some(block_index) &&
          blocks.item(block_index.to_double()).to_option() is Some(block_el) {
          let offset = block_el.get_bounding_client_rect().get_top() -
            viewport_top
          return {
            anchor: {
              row_id,
              row: row_index,
              markdown: Some(md_index),
              block: Some(block_index),
              offset,
              fallback_top,
            },
            element: Some(block_el),
          }
        }
      }
    }
    md_index += 1
  }
  let offset = row_el.get_bounding_client_rect().get_top() - viewport_top
  {
    anchor: {
      row_id,
      row: row_index,
      markdown: None,
      block: None,
      offset,
      fallback_top,
    },
    element: Some(row_el),
  }
}

///|
fn refine_markdown_block(
  row_el : @dom.Element,
  anchor : ScrollAnchor,
) -> @dom.Element {
  if anchor.markdown is Some(md_index) && anchor.block is Some(block_index) {
    if row_el
      .query_selector_all(".msg-content.markdown")
      .item(md_index.to_double())
      .to_option()
      is Some(markdown_el) &&
      markdown_el.get_children().item(block_index.to_double()).to_option()
      is Some(block_el) &&
      is_laid_out_element(block_el) {
      return block_el
    }
  }
  row_el
}

///|
fn resolve_anchor_by_id(
  stream : @dom.Element,
  anchor : ScrollAnchor,
) -> @dom.Element? {
  guard anchor.row_id is Some(id) else { return None }
  match @dom.document().get_element_by_id(id).to_option() {
    Some(el) if stream.contains(el.as_node()) =>
      Some(refine_markdown_block(el, anchor))
    _ => None
  }
}

///|
/// Resolve a saved anchor after a conversation remounts (preferring stable
/// `row_id`, then falling back to the stream child index).
fn resolve_anchor_element(
  transcript : @dom.Element,
  anchor : ScrollAnchor,
) -> @dom.Element? {
  guard transcript.query_selector("#stream") is Some(stream) else {
    return None
  }
  if resolve_anchor_by_id(stream, anchor) is Some(el) {
    return Some(el)
  }
  guard anchor.row >= 0 else { return None }
  stream
  .get_children()
  .item(anchor.row.to_double())
  .to_option()
  .map(row_el => refine_markdown_block(row_el, anchor))
}

///|
/// Resolve an anchor captured in the same mounted scroller before older rows
/// were prepended. Avoids row-index fallback because prepending shifts earlier
/// indices; keyed reconciliation preserves the live element itself.
fn resolve_live_anchor_element(
  transcript : @dom.Element,
  captured : CapturedAnchor,
) -> @dom.Element? {
  if captured.element is Some(el) &&
    el.get_is_connected() &&
    transcript.contains(el.as_node()) &&
    is_laid_out_element(el) {
    return Some(el)
  }
  guard transcript.query_selector("#stream") is Some(stream) else {
    return None
  }
  resolve_anchor_by_id(stream, captured.anchor)
}

///|
fn scroll_adjustment_for_delta(current_top : Double, delta : Double) -> Double? {
  if delta.abs() <= SCROLL_RESTORE_TOLERANCE {
    None
  } else {
    let next = current_top + delta
    Some(if next < 0.0 { 0.0 } else { next })
  }
}

///|
/// Align `target` back to `offset` below `transcript`'s top edge. Returns
/// whether the scroller actually moved, so post-render stabilization stops once
/// layout has converged or hit a scroll clamp boundary.
fn align_scroll_anchor(
  transcript : @dom.Element,
  target : @dom.Element,
  offset : Double,
) -> Bool {
  let delta = target.get_bounding_client_rect().get_top() -
    transcript.get_bounding_client_rect().get_top() -
    offset
  let before = transcript.get_scroll_top()
  guard scroll_adjustment_for_delta(before, delta) is Some(next) else {
    return false
  }
  transcript.set_scroll_top(next)
  (transcript.get_scroll_top() - before).abs() > SCROLL_RESTORE_TOLERANCE
}

///|
/// Re-check anchor alignment across the first few animation frames so
/// `content-visibility: auto` rows entering the viewport's proximity margin
/// around the restored target cannot push it off its saved offset. Stops once
/// layout stays quiet for `SCROLL_RESTORE_QUIET_FRAMES` frames, hits
/// `SCROLL_RESTORE_MAX_FRAMES`, or `scrollTop` changes externally (user
/// scroll, programmatic navigation, or browser scroll anchoring).
fn stabilize_scroll_anchor(
  transcript : @dom.Element,
  resolve : () -> @dom.Element?,
  offset : Double,
  initial_top : Double,
) -> Unit {
  fn step(
    expected_top : Double,
    remaining_frames : Int32,
    quiet_frames : Int32,
  ) -> Unit {
    guard remaining_frames > 0 else { return }
    @dom.window().request_animation_frame(_ => {
      guard transcript.get_is_connected() else { return }
      guard (transcript.get_scroll_top() - expected_top).abs() <=
        SCROLL_RESTORE_TOLERANCE else {
        return
      }
      guard resolve() is Some(target) else { return }
      let moved = align_scroll_anchor(transcript, target, offset)
      let next_expected = transcript.get_scroll_top()
      let next_quiet = if moved { 0 } else { quiet_frames + 1 }
      if next_quiet < SCROLL_RESTORE_QUIET_FRAMES {
        step(next_expected, remaining_frames - 1, next_quiet)
      }
    })
    |> ignore
  }
  step(initial_top, SCROLL_RESTORE_MAX_FRAMES, 0)
}

///|
/// Put a returning conversation back on the row or Markdown block its reader
/// left at the top of the viewport, without forcing offscreen rows to lay out
/// on mount. Falls back to the last recorded pixel offset when the anchored
/// element is no longer present.
fn restore_scroll_after_render(anchor : ScrollAnchor) -> @cmd.Cmd {
  @cmd.custom_cmd(
    _ => {
      guard @dom.document().get_element_by_id("transcript").to_option()
        is Some(transcript) else {
        return
      }
      let resolve = () => resolve_anchor_element(transcript, anchor)
      match resolve() {
        Some(target) => {
          align_scroll_anchor(transcript, target, anchor.offset) |> ignore
          stabilize_scroll_anchor(
            transcript,
            resolve,
            anchor.offset,
            transcript.get_scroll_top(),
          )
        }
        None => transcript.set_scroll_top(anchor.fallback_top)
      }
    },
    kind=@cmd.after_render,
  )
}

///|
/// Capture the current reading position before committing an older page and
/// keep the same visible row or Markdown block anchored once the older rows
/// prepend, without forcing offscreen rows to lay out synchronously.
pub fn preserve_prepend_scroll() -> @cmd.Cmd {
  guard @dom.document().get_element_by_id("transcript").to_option()
    is Some(transcript) else {
    return @cmd.none
  }
  let top = transcript.get_scroll_top()
  let height = transcript.get_scroll_height()
  let captured = capture_anchor_with_element(transcript, fallback_top=top)
  @cmd.custom_cmd(
    _ => {
      guard @dom.document().get_element_by_id("transcript").to_option()
        is Some(current) else {
        return
      }
      let resolve = () => resolve_live_anchor_element(current, captured)
      match resolve() {
        Some(target) => {
          align_scroll_anchor(current, target, captured.anchor.offset) |> ignore
          stabilize_scroll_anchor(
            current,
            resolve,
            captured.anchor.offset,
            current.get_scroll_top(),
          )
        }
        None => {
          let next = top + current.get_scroll_height() - height
          current.set_scroll_top(if next < 0.0 { 0.0 } else { next })
        }
      }
    },
    kind=@cmd.after_render,
  )
}
