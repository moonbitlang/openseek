// The rail's render: a vertical strip of dots in the transcript's left
// gutter, one per user turn. Mounted as a non-scrolling overlay sibling of
// `#transcript` inside `.transcript-stage`, so it stays pinned to the
// viewport without entering the scroll flow.

///|
/// One dot per entry, the active turn highlighted, the hovered dot showing
/// a preview of the prompt and its answer. Below two turns it hides itself —
/// a rail with one stop is noise. `clock` formats an entry's send stamp; the
/// caller owns the locale format, and an empty label drops the time row.
pub fn rail(
  locale~ : @i18n.Locale = English,
  entries : Array[Entry],
  state : State,
  emit : @cmd.Emit[Msg],
  clock~ : (Double) -> String,
) -> @html.Html {
  let ticks : Array[@html.Html] = []
  for entry in entries {
    let mut tick_class = "overview-tick"
    if state.active is Some(key) && key == entry.key {
      tick_class += " active"
    }
    if state.hover is Some(hover) && hover.key == entry.key {
      tick_class += " hovered"
    }
    if entry.failed {
      tick_class += " failed"
    }
    // The mark is a color, so the label carries the same fact in words: a
    // reader who cannot see the color difference between two dots still hears
    // which turns hit errors while arrowing the rail.
    let label = if entry.failed {
      match locale {
        SimplifiedChinese => "\{entry.text}（发生过错误）"
        TraditionalChinese => "\{entry.text}（發生過錯誤）"
        Japanese => "\{entry.text}（エラーあり）"
        English => "\{entry.text} (had errors)"
        Spanish => "\{entry.text} (con errores)"
      }
    } else {
      entry.text
    }
    ticks.push(
      @html.div(class=tick_class, [
        @html.button(
          class="overview-tick-button",
          type_="button",
          on_click=emit(Clicked(entry.key)),
          attrs=@html.Attrs::build()
            .aria_label(label)
            .on_mouseenter(event => {
              let (flip, anchor) = preview_measure(event)
              emit(Entered(entry.key, flip~, anchor~))
            }),
          "",
        ),
      ]),
    )
  }
  // The popover is the nav's child, not the hovered tick's: the rail is a
  // scroll container, and a scroll container clips everything inside it.
  // The hover's enter-time anchor replaces the tick position it can no
  // longer inherit.
  let children : Array[@html.Html] = [@html.div(class="overview-rail", ticks)]
  if state.hover is Some(hover) &&
    entries.iter().find_first(entry => entry.key == hover.key) is Some(entry) {
    children.push(
      preview(locale~, entry, clock, flip=hover.flip, anchor=hover.anchor),
    )
  }
  @html.nav(
    id="transcript-overview",
    class="transcript-overview",
    hidden=entries.length() < 2,
    attrs=@html.Attrs::build()
      .aria_label(
        match locale {
          SimplifiedChinese => "对话概览"
          TraditionalChinese => "對話概覽"
          Japanese => "チャットの概要"
          English => "Conversation overview"
          Spanish => "Resumen de la conversación"
        },
      )
      .on_mouseleave(_ => emit(Left)),
    children,
  )
}

///|
/// Vertical room a full downward preview needs below its tick: three clamped
/// prompt lines, the time row, the failure row, four clamped reply lines,
/// padding, and a breathing margin.
///
/// Budgeted at the large-font setting throughout, not at the default. This
/// number decides whether a preview is clipped or flips above its tick, and
/// the cost of the two errors is not symmetric: reserving too much only flips
/// a preview that would have fitted, while reserving too little cuts content
/// off at the scroller's edge. The previous 170 was the default setting's
/// budget, which the largest text already overran before the failure row
/// existed.
const PREVIEW_RESERVE : Double = 207

///|
/// Whether this tick's preview must open upward, and the tick edge it hangs
/// from, measured against the overlay nav (which spans the transcript stage's
/// full height) at enter time. Flip only when a downward preview cannot fit
/// AND up has more room than down, so a pane too short in both directions
/// keeps the default. The anchor is the flip's hanging edge — top down,
/// bottom up — relative to the nav the popover renders in.
fn preview_measure(event : @dom.MouseEvent) -> (Bool, Double) {
  guard event.target().to_element() is Some(tick) else { return (false, 0) }
  guard tick.closest(".transcript-overview") is Some(nav) else {
    return (false, 0)
  }
  let tick_rect = tick.get_bounding_client_rect()
  let nav_rect = nav.get_bounding_client_rect()
  let below = nav_rect.get_bottom() - tick_rect.get_bottom()
  let above = tick_rect.get_top() - nav_rect.get_top()
  let flip = below < PREVIEW_RESERVE && above > below
  let anchor = if flip {
    tick_rect.get_bottom() - nav_rect.get_top()
  } else {
    tick_rect.get_top() - nav_rect.get_top()
  }
  (flip, anchor)
}

///|
fn preview(
  locale~ : @i18n.Locale = English,
  entry : Entry,
  clock : (Double) -> String,
  flip~ : Bool,
  anchor~ : Double,
) -> @html.Html {
  let children : Array[@html.Html] = [
    @html.div(class="overview-preview-prompt", clamp_preview(entry.text)),
  ]
  if entry.ts is Some(ts) {
    let label = clock(ts)
    if !label.is_empty() {
      children.push(@html.div(class="overview-preview-time", label))
    }
  }
  if entry.failed {
    // The popover is where a reader checks what a mark meant, so it carries
    // the fact in words rather than leaving the tick's color to be decoded.
    children.push(
      @html.div(
        class="overview-preview-failed",
        match locale {
          SimplifiedChinese => "发生过错误"
          TraditionalChinese => "發生過錯誤"
          Japanese => "エラーあり"
          English => "had errors"
          Spanish => "con errores"
        },
      ),
    )
  }
  if entry.reply is Some(reply) {
    children.push(
      @html.div(class="overview-preview-reply", clamp_preview(reply)),
    )
  }
  @html.div(
    class=if flip { "overview-preview flip" } else { "overview-preview" },
    style=["--overview-preview-anchor: \{anchor}px"],
    attrs=@html.Attrs::build().role("tooltip"),
    children,
  )
}

///|
/// Keep the popover's DOM light: the CSS line clamp trims what is shown;
/// this trims what a huge prompt or answer would still force the layout to
/// measure. Cut by characters, so a surrogate pair is never split.
fn clamp_preview(text : String) -> String {
  if text.length() <= 400 {
    return text
  }
  let cut = String::from_iter(text.iter().take(400))
  if cut.length() == text.length() {
    text
  } else {
    cut + "…"
  }
}
