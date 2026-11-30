///|
fn pdf_viewer_toolbar(
  locale~ : @i18n.Locale = English,
  dispatch : @cmd.Emit[Msg],
  state : State,
  ctx : Ctx,
) -> @html.Html {
  guard active_pdf_document(state, ctx) is Some((path, document, _)) else {
    return @html.nothing
  }
  let ready = document.status is PdfReady
  let pref = office_zoom_preference(state, path, @office_viewer.Pdf)
  let fit_active = pref.fit_width
  let fit_page_active = pref.fit_page
  let invert_active = state.pdf_invert_dark
  let annotation_pending = state.has_pinned_office_selection(ctx) ||
    state.pending_pdf_capture(ctx) is Some(_)
  let pages = document.pages.map(pages => pages.to_string()).unwrap_or("…")
  let controls = [
    @html.button(
      type_="button",
      class="office-viewer-control",
      disabled=!ready || document.page <= 1,
      title=ui(locale, PdfPreviousPage),
      attrs=@html.Attrs::build().aria_label(ui(locale, PdfPreviousPage)),
      on_click=dispatch(PdfPageChanged((document.page - 1).to_string())),
      "‹",
    ),
    @html.input(
      input_type=Number,
      class="pdf-page-input",
      min=1,
      value=document.page.to_string(),
      on_change=dispatch.map(value => PdfPageChanged(value)),
      attrs=@html.Attrs::build()
        .aria_label(ui(locale, PdfPageNumber))
        .disabled(!ready),
    ),
    @html.span(class="pdf-page-total", "/ \{pages}"),
    @html.button(
      type_="button",
      class="office-viewer-control",
      disabled=!ready ||
        document.pages.map(pages => document.page >= pages).unwrap_or(true),
      title=ui(locale, PdfNextPage),
      attrs=@html.Attrs::build().aria_label(ui(locale, PdfNextPage)),
      on_click=dispatch(PdfPageChanged((document.page + 1).to_string())),
      "›",
    ),
    @html.button(
      type_="button",
      class=if fit_active {
        "office-viewer-control active"
      } else {
        "office-viewer-control"
      },
      disabled=!ready,
      title=ui(locale, PdfFitWidth),
      attrs=@html.Attrs::build()
        .aria_label(ui(locale, PdfFitWidth))
        .aria_pressed(fit_active.to_string()),
      on_click=dispatch(PdfFitWidth),
      "↔",
    ),
    @html.button(
      type_="button",
      class=if fit_page_active {
        "office-viewer-control active"
      } else {
        "office-viewer-control"
      },
      disabled=!ready,
      title=ui(locale, PdfFitPage),
      attrs=@html.Attrs::build()
        .aria_label(ui(locale, PdfFitPage))
        .aria_pressed(fit_page_active.to_string()),
      on_click=dispatch(PdfFitPage),
      "⤢",
    ),
    @html.button(
      type_="button",
      class="office-viewer-control",
      disabled=!ready,
      title=ui(locale, PdfRotateCounterClockwise),
      attrs=@html.Attrs::build().aria_label(
        ui(locale, PdfRotateCounterClockwise),
      ),
      on_click=dispatch(PdfRotatedCounterClockwise),
      "↺",
    ),
    @html.button(
      type_="button",
      class="office-viewer-control",
      disabled=!ready,
      title=ui(locale, PdfRotate),
      attrs=@html.Attrs::build().aria_label(ui(locale, PdfRotate)),
      on_click=dispatch(PdfRotated),
      "↻",
    ),
    @html.button(
      type_="button",
      class=if invert_active {
        "office-viewer-control active"
      } else {
        "office-viewer-control"
      },
      disabled=!ready,
      title=ui(locale, PdfInvertColors),
      attrs=@html.Attrs::build()
        .aria_label(ui(locale, PdfInvertColors))
        .aria_pressed(invert_active.to_string()),
      on_click=dispatch(PdfInvertToggled),
      "◐",
    ),
  ]
  controls.push(
    @html.button(
      type_="button",
      class="icon-button pdf-capture-button",
      disabled=!ready || annotation_pending,
      title=ui(
        locale,
        if annotation_pending {
          PdfCapturePendingAnnotation
        } else {
          PdfCapture
        },
      ),
      attrs=@html.Attrs::build().aria_label(ui(locale, PdfCapture)),
      on_click=dispatch(PdfCaptureRequested),
      @icons.icon(@icons.icon_device_camera),
    ),
  )
  if !state.office_query.is_empty() {
    controls.push(
      @html.span(
        class="pdf-search-count",
        match document.search {
          Some((current, total)) => "\{current} / \{total}"
          None => ui(locale, PdfSearching)
        },
      ),
    )
    let no_matches = !ready ||
      document.search.map(pair => pair.1 == 0).unwrap_or(true)
    controls.push(
      @html.button(
        type_="button",
        class="office-viewer-control",
        disabled=no_matches,
        title=ui(locale, PdfPreviousMatch),
        attrs=@html.Attrs::build().aria_label(ui(locale, PdfPreviousMatch)),
        on_click=dispatch(PdfFind(true)),
        "‹",
      ),
    )
    controls.push(
      @html.button(
        type_="button",
        class="office-viewer-control",
        disabled=no_matches,
        title=ui(locale, PdfNextMatch),
        attrs=@html.Attrs::build().aria_label(ui(locale, PdfNextMatch)),
        on_click=dispatch(PdfFind(false)),
        "›",
      ),
    )
  }
  @html.div(
    class="office-viewer-toolbar pdf-viewer-toolbar",
    attrs=@html.Attrs::build().role("group").aria_label(ui(locale, PdfControls)),
    controls,
  )
}

///|
fn pdf_password_dialog(
  locale~ : @i18n.Locale = English,
  dispatch : @cmd.Emit[Msg],
  state : State,
  ctx : Ctx,
) -> @html.Html {
  let document = active_pdf_document(state, ctx).map(tuple => tuple.1)
  let incorrect = document
    .map(document => document.status is PdfPasswordRequired(incorrect=true))
    .unwrap_or(false)
  @rui.dialog(
    id="pdf-password-dialog",
    class="dialog-size-small",
    show_close=false,
    on_cancel=dispatch(PdfPasswordCancelled),
    attrs=@html.Attrs::build().aria_labelledby("pdf-password-title"),
    [
      @rui.dialog_header(
        @rui.dialog_title(id="pdf-password-title", ui(locale, PdfUnlockTitle)),
      ),
      @html.form(
        attrs=@html.Attrs::build().on_submit(event => {
          event.prevent_default()
          dispatch(PdfPasswordSubmitted)
        }),
        [
          @html.div([
            @html.input(
              input_type=Password,
              value=document.map(document => document.password).unwrap_or(""),
              placeholder=ui(locale, PdfPassword),
              on_input=dispatch.map(value => PdfPasswordChanged(value)),
              attrs=@html.Attrs::build().aria_label(
                ui(locale, PdfPasswordLabel),
              ),
            ),
            @html.div(
              class=if incorrect {
                "pdf-password-error"
              } else {
                "pdf-password-error hidden"
              },
              attrs=@html.Attrs::build().role("alert"),
              ui(locale, PdfIncorrectPassword),
            ),
          ]),
          @rui.dialog_footer([
            @html.button(
              type_="button",
              class="button secondary",
              on_click=dispatch(PdfPasswordCancelled),
              ui(locale, CancelSelection),
            ),
            @html.button(
              type_="submit",
              class="button primary",
              disabled=document
                .map(document => document.password.is_empty())
                .unwrap_or(true),
              ui(locale, PdfUnlock),
            ),
          ]),
        ],
      ),
    ],
  )
}
