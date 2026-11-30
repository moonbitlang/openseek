///|
const PptxNotesScriptOpen = "<script type=\"application/json\" class=\"office-pptx-notes\">"

///|
/// Parse the inert speaker-notes script embedded by `office-viewer` for PPTX decks.
fn parse_pptx_notes_from_surface(surface_html : String) -> Map[Int32, String] {
  let notes : Map[Int32, String] = Map([])
  guard surface_html.rev_split_once(PptxNotesScriptOpen) is Some((_, rest)) else {
    return notes
  }
  guard rest.split_once("</script>") is Some((payload, _)) else { return notes }
  let parsed = @json.parse(payload.to_owned()) catch { _ => return notes }
  let raw_slides = match parsed {
    { "slides": Array(slides), .. } => slides
    Array(slides) => slides
    _ => return notes
  }
  for item in raw_slides {
    guard item is Object(fields) else { continue }
    guard fields.get("page") is Some(page_json) &&
      pdf_event_int(page_json) is Some(page) else {
      continue
    }
    guard fields.get("text") is Some(String(raw_text)) else { continue }
    let text = raw_text.trim().to_owned()
    if !text.is_empty() {
      notes[page] = text
    }
  }
  notes
}

///|
fn pptx_slide_notes(
  state : State,
  path : @common.Uri,
  document : @office_viewer.RenderedDocument,
) -> Map[Int32, String] {
  match state.office_slide_notes.get(path) {
    Some(notes) => notes
    None => parse_pptx_notes_from_surface(document.surface_html)
  }
}

///|
fn office_notes_drawer_view(
  locale~ : @i18n.Locale = English,
  dispatch : @cmd.Emit[Msg],
  state : State,
  ctx : Ctx,
) -> @html.Html {
  guard ctx.active_history_diff is None &&
    ctx.active_file is Some(path) &&
    state.docs.get(path) is Some({ state: TabOffice(document~, ..), .. }) &&
    document.kind == PowerPoint &&
    document.item_count > 0 else {
    return @html.div(
      class="office-notes-drawer hidden",
      ([] : Array[@html.Html]),
    )
  }
  let notes = pptx_slide_notes(state, path, document)
  if notes.is_empty() {
    return @html.div(
      class="office-notes-drawer hidden",
      ([] : Array[@html.Html]),
    )
  }
  let current_slide = state.office_slides
    .get(path)
    .unwrap_or(1)
    .clamp(min=1, max=document.item_count)
  let current_note = notes.get(current_slide)
  let open = state.office_notes_open
  @html.section(
    class=if open {
      "office-notes-drawer is-open"
    } else {
      "office-notes-drawer"
    },
    attrs=@html.Attrs::build().aria_label(ui(locale, OfficeSpeakerNotes)),
    [
      @html.button(
        type_="button",
        class="office-notes-toggle",
        attrs=@html.Attrs::build().aria_expanded(open.to_string()),
        on_click=dispatch(OfficeNotesToggled),
        [
          @html.span(
            class="office-notes-chevron",
            attrs=@html.Attrs::build().aria_hidden("true"),
            if open {
              "▾"
            } else {
              "▸"
            },
          ),
          @html.span(
            class="office-notes-heading",
            ui(locale, OfficeSpeakerNotes),
          ),
          if current_note is Some(_) {
            @html.span(
              class="office-notes-badge",
              "\{current_slide} / \{document.item_count}",
            )
          } else {
            @html.nothing
          },
        ],
      ),
      if open {
        @html.div(class="office-notes-body", [
          match current_note {
            Some(text) => @html.p(class="office-notes-text", text)
            None =>
              @html.p(
                class="office-notes-empty",
                ui(locale, OfficeSpeakerNotesEmpty),
              )
          },
        ])
      } else {
        @html.nothing
      },
    ],
  )
}
