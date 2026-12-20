///|
#derive(Eq)
priv struct MarkdownBlock {
  container : Int32
  child : Int32
}

///|
/// Saved reading target inside a transcript scroller. `Element` identifies the
/// visible stream row (and, when scrolled inside a Markdown body, the visible
/// top-level block) with its offset relative to the scroller's top edge.
/// `PixelOffset` is used only when no stream row can be anchored.
#derive(Eq)
enum ScrollAnchor {
  Element(
    row_id~ : String?,
    row~ : Int32,
    block~ : MarkdownBlock?,
    offset~ : Double,
    fallback_top~ : Double,
  )
  PixelOffset(Double)
}

///|
/// Where the reader is in a transcript. `Pinned` follows the tail as content
/// grows; `Unpinned` remembers the visible row/block anchor left on screen.
#derive(Eq)
pub(all) enum ScrollPosition {
  Pinned
  Unpinned(ScrollAnchor)
}

///|
const ScrollRestoreTolerance : Double = 0.5

///|
/// Consecutive quiet animation frames required before stopping post-render
/// stabilization. The first rAF after `after_render` can run before the
/// browser's `content-visibility: auto` proximity update lays out rows above
/// the restored anchor.
const ScrollRestoreQuietFrames : Int32 = 2

///|
const ScrollRestoreMaxFrames : Int32 = 8

///|
fn is_laid_out(element : @dom.Element) -> Bool {
  let rect = element.get_bounding_client_rect()
  rect.get_height() > 0.0 || rect.get_width() > 0.0
}

///|
// language = javascript
extern "js" fn scroll_pin_threshold(transcript : @dom.Element) -> Double =
  #|(transcript) => {
  #|  if (typeof document === 'undefined' || document.documentElement?.dataset?.seekmoonMobilePlatform !== 'android') return 4.0;
  #|  const stream = transcript.querySelector?.('#stream');
  #|  const margin = stream && typeof getComputedStyle === 'function' ? (parseFloat(getComputedStyle(stream).marginBottom) || 0) : 0;
  #|  return Math.max(32.0, margin - 48.0);
  #|}

///|
/// Whether the scroller sits within a few pixels of its bottom edge.
fn is_scroll_pinned(transcript : @dom.Element) -> Bool {
  transcript.get_scroll_height() -
  transcript.get_scroll_top() -
  transcript.get_client_height() <=
  scroll_pin_threshold(transcript)
}

///|
/// First child in `children` whose bottom edge extends below `viewport_top`.
/// Assumes items are ordered top-to-bottom; falls back to the last child if
/// every item ends at or above `viewport_top`.
fn first_visible_child(
  children : @dom.HTMLCollection,
  viewport_top : Double,
) -> (Int32, @dom.Element)? {
  let length = children.length()
  guard length > 0 else { return None }
  let mut low = 0
  let mut high = length - 1
  let mut found : (Int32, @dom.Element)? = None
  while low <= high {
    let middle = low + (high - low) / 2
    if children.item(middle.to_double()).to_option() is Some(el) &&
      el.get_bounding_client_rect().get_bottom() > viewport_top {
      found = Some((middle, el))
      high = middle - 1
    } else {
      low = middle + 1
    }
  }
  if found is Some(_) {
    found
  } else {
    let last = length - 1
    children.item(last.to_double()).to_option().map(el => (last, el))
  }
}

///|
/// When `viewport_top` falls inside a visible Markdown body of `row_el`,
/// locate the topmost visible top-level block so long replies anchor cleanly
/// across viewport width changes without laying out preceding paragraphs.
fn find_visible_markdown_block(
  row_el : @dom.Element,
  viewport_top : Double,
) -> (MarkdownBlock, @dom.Element)? {
  let markdowns = row_el.query_selector_all(".msg-content.markdown")
  for container in 0..<markdowns.length() {
    guard markdowns.item(container.to_double()).to_option() is Some(md_el) else {
      continue
    }
    let rect = md_el.get_bounding_client_rect()
    guard rect.get_height() > 0.0 &&
      rect.get_top() <= viewport_top &&
      rect.get_bottom() > viewport_top else {
      continue
    }
    if first_visible_child(md_el.get_children(), viewport_top)
      is Some((child, block_el)) {
      return Some(({ container, child, }, block_el))
    }
  }
  None
}

///|
fn capture_anchor(transcript : @dom.Element) -> (ScrollAnchor, @dom.Element?) {
  let top = transcript.get_scroll_top()
  let viewport_top = transcript.get_bounding_client_rect().get_top()
  guard transcript.query_selector("#stream") is Some(stream) &&
    first_visible_child(stream.get_children(), viewport_top)
    is Some((row, row_el)) else {
    return (PixelOffset(top), None)
  }
  let row_id = row_el
    .get_attribute("id")
    .bind(id => if id.is_empty() { None } else { Some(id) })
  let (block, target) = match
    find_visible_markdown_block(row_el, viewport_top) {
    Some((block, block_el)) => (Some(block), block_el)
    None => (None, row_el)
  }
  let offset = target.get_bounding_client_rect().get_top() - viewport_top
  (Element(row_id~, row~, block~, offset~, fallback_top=top), Some(target))
}

///|
fn scroll_position(transcript : @dom.Element) -> ScrollPosition {
  if is_scroll_pinned(transcript) {
    Pinned
  } else {
    Unpinned(capture_anchor(transcript).0)
  }
}

///|
fn refine_to_block(
  row_el : @dom.Element,
  block : MarkdownBlock?,
) -> @dom.Element {
  guard block is Some({ container, child, }) else { return row_el }
  guard row_el
    .query_selector_all(".msg-content.markdown")
    .item(container.to_double())
    .to_option()
    is Some(md_el) &&
    md_el.get_children().item(child.to_double()).to_option() is Some(block_el) &&
    is_laid_out(block_el) else {
    return row_el
  }
  block_el
}

///|
fn resolve_row_by_id(stream : @dom.Element, row_id : String?) -> @dom.Element? {
  guard row_id is Some(id) &&
    @dom.document().get_element_by_id(id).to_option() is Some(el) &&
    stream.contains(el.as_node()) else {
    return None
  }
  Some(el)
}

///|
fn scroll_adjustment_for_delta(current_top : Double, delta : Double) -> Double? {
  if delta.abs() <= ScrollRestoreTolerance {
    None
  } else {
    let next = current_top + delta
    Some(if next < 0.0 { 0.0 } else { next })
  }
}

///|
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
  (transcript.get_scroll_top() - before).abs() > ScrollRestoreTolerance
}

///|
/// Align immediately and re-check across the next few frames so rows entering
/// `content-visibility: auto`'s proximity margin cannot push the anchor off
/// its saved offset. Stops once layout stays quiet or `scrollTop` changes
/// externally (user scroll, programmatic navigation, or scroll anchoring).
fn apply_scroll_anchor(
  transcript : @dom.Element,
  resolve : () -> @dom.Element?,
  offset : Double,
  fallback : () -> Unit,
) -> Unit {
  guard resolve() is Some(initial) else {
    fallback()
    return
  }
  align_scroll_anchor(transcript, initial, offset) |> ignore
  fn step(
    expected_top : Double,
    remaining_frames : Int32,
    quiet_frames : Int32,
  ) -> Unit {
    guard remaining_frames > 0 else { return }
    @dom.window().request_animation_frame(_ => {
      guard transcript.get_is_connected() &&
        (transcript.get_scroll_top() - expected_top).abs() <=
        ScrollRestoreTolerance &&
        resolve() is Some(target) else {
        return
      }
      let moved = align_scroll_anchor(transcript, target, offset)
      let next_quiet = if moved { 0 } else { quiet_frames + 1 }
      if next_quiet < ScrollRestoreQuietFrames {
        step(transcript.get_scroll_top(), remaining_frames - 1, next_quiet)
      }
    })
    |> ignore
  }
  step(transcript.get_scroll_top(), ScrollRestoreMaxFrames, 0)
}

///|
/// Restore a returning conversation to its saved row or Markdown block without
/// laying out offscreen rows on mount.
fn restore_scroll_after_render(anchor : ScrollAnchor) -> @cmd.Cmd {
  @cmd.custom_cmd(
    _ => {
      guard @dom.document().get_element_by_id("transcript").to_option()
        is Some(transcript) else {
        return
      }
      match anchor {
        PixelOffset(top) => transcript.set_scroll_top(top)
        Element(row_id~, row~, block~, offset~, fallback_top~) =>
          apply_scroll_anchor(
            transcript,
            () => {
              guard transcript.query_selector("#stream") is Some(stream) else {
                return None
              }
              let row_el = if resolve_row_by_id(stream, row_id) is Some(el) {
                Some(el)
              } else {
                stream.get_children().item(row.to_double()).to_option()
              }
              row_el.map(el => refine_to_block(el, block))
            },
            offset,
            () => transcript.set_scroll_top(fallback_top),
          )
      }
    },
    kind=@cmd.after_render,
  )
}

///|
/// Keep the current visible row or Markdown block anchored when an older
/// history page prepends above it. Uses the live keyed DOM element (or stable
/// `row_id`) rather than row index because prepending shifts earlier indices.
pub fn preserve_prepend_scroll() -> @cmd.Cmd {
  guard @dom.document().get_element_by_id("transcript").to_option()
    is Some(transcript) else {
    return @cmd.none
  }
  let top = transcript.get_scroll_top()
  let height = transcript.get_scroll_height()
  let (anchor, live_el) = capture_anchor(transcript)
  @cmd.custom_cmd(
    _ => {
      guard @dom.document().get_element_by_id("transcript").to_option()
        is Some(current) else {
        return
      }
      let fallback = () => {
        let next = top + current.get_scroll_height() - height
        current.set_scroll_top(if next < 0.0 { 0.0 } else { next })
      }
      match anchor {
        PixelOffset(_) => fallback()
        Element(row_id~, block~, offset~, ..) =>
          apply_scroll_anchor(
            current,
            () => {
              if live_el is Some(el) &&
                el.get_is_connected() &&
                current.contains(el.as_node()) &&
                is_laid_out(el) {
                return Some(el)
              }
              guard current.query_selector("#stream") is Some(stream) else {
                return None
              }
              resolve_row_by_id(stream, row_id).map(el => {
                refine_to_block(el, block)
              })
            },
            offset,
            fallback,
          )
      }
    },
    kind=@cmd.after_render,
  )
}
