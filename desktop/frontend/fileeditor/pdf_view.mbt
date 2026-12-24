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
  let writing = state.pdf_jobs.contains(path)
  let ready = document.status is PdfReady && !state.docs[path].stale
  let pref = office_zoom_preference(state, path, @office_viewer.Pdf)
  let fit_active = pref.fit_width
  let fit_page_active = pref.fit_page
  let invert_active = state.pdf_invert_dark
  let annotation_pending = state.has_pinned_office_selection(ctx) ||
    state.pending_pdf_capture(ctx) is Some(_)
  let pages = document.pages.map(pages => pages.to_string()).unwrap_or("…")
  let controls = [
    @ui.icon_button(
      ui(locale, PdfPreviousPage),
      "‹",
      class="office-viewer-control",
      disabled=!ready || document.page <= 1,
      on_click=dispatch(PdfPageChanged((document.page - 1).to_string())),
    ),
    @html.input(
      input_type=Number,
      class="office-page-number-input pdf-page-input",
      min=1,
      value=document.page.to_string(),
      on_change=dispatch.map(value => PdfPageChanged(value)),
      attrs=@html.Attrs::build()
        .aria_label(ui(locale, PdfPageNumber))
        .disabled(!ready),
    ),
    @html.span(class="pdf-page-total", "/ \{pages}"),
    @ui.icon_button(
      ui(locale, PdfNextPage),
      "›",
      class="office-viewer-control",
      disabled=!ready ||
        document.pages.map(pages => document.page >= pages).unwrap_or(true),
      on_click=dispatch(PdfPageChanged((document.page + 1).to_string())),
    ),
    @ui.icon_button(
      ui(locale, PdfFitWidth),
      "↔",
      class="office-viewer-control",
      disabled=!ready,
      attrs=@html.Attrs::build().aria_pressed(fit_active.to_string()),
      on_click=dispatch(PdfFitWidth),
    ),
    @ui.icon_button(
      ui(locale, PdfFitPage),
      "⤢",
      class="office-viewer-control",
      disabled=!ready,
      attrs=@html.Attrs::build().aria_pressed(fit_page_active.to_string()),
      on_click=dispatch(PdfFitPage),
    ),
    @ui.icon_button(
      ui(locale, PdfRotateCounterClockwise),
      "↺",
      class="office-viewer-control",
      disabled=!ready,
      on_click=dispatch(PdfRotatedCounterClockwise),
    ),
    @ui.icon_button(
      ui(locale, PdfRotate),
      "↻",
      class="office-viewer-control",
      disabled=!ready,
      on_click=dispatch(PdfRotated),
    ),
    @ui.icon_button(
      ui(locale, PdfInvertColors),
      "◐",
      class="office-viewer-control",
      disabled=!ready,
      attrs=@html.Attrs::build().aria_pressed(invert_active.to_string()),
      on_click=dispatch(PdfInvertToggled),
    ),
  ]
  if pdf_supports_host_edit(state, ctx, path) {
    controls.push(
      @ui.icon_button(
        ui(locale, PdfEditText),
        @icons.icon(@icons.icon_edit),
        class="office-viewer-control pdf-edit-button",
        disabled=!ready || annotation_pending || writing,
        attrs=@html.Attrs::build()
          .data_set("testid", "pdf-edit-toggle")
          .aria_pressed(document.edit_mode.to_string()),
        on_click=dispatch(PdfEditModeToggled),
      ),
    )
    if document.edit_mode {
      controls.push(
        @ui.icon_button(
          ui(locale, PdfEditUndo),
          @icons.icon(@icons.icon_undo),
          class="office-viewer-control pdf-edit-undo-button",
          disabled=!ready || writing || document.undo_stack.is_empty(),
          attrs=@html.Attrs::build().data_set("testid", "pdf-undo"),
          on_click=dispatch(PdfEditUndoRequested),
        ),
      )
      controls.push(
        @ui.icon_button(
          ui(locale, PdfEditRedo),
          @icons.icon(@icons.icon_redo),
          class="office-viewer-control pdf-edit-redo-button",
          disabled=!ready || writing || document.redo_stack.is_empty(),
          attrs=@html.Attrs::build().data_set("testid", "pdf-redo"),
          on_click=dispatch(PdfEditRedoRequested),
        ),
      )
    }
  }
  controls.push(
    @ui.icon_button(
      ui(locale, PdfCapture),
      @icons.icon(@icons.icon_device_camera),
      class="pdf-capture-button",
      disabled=!ready || annotation_pending || document.edit_mode,
      title=ui(
        locale,
        if annotation_pending {
          PdfCapturePendingAnnotation
        } else {
          PdfCapture
        },
      ),
      on_click=dispatch(PdfCaptureRequested),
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
      @ui.icon_button(
        ui(locale, PdfPreviousMatch),
        "‹",
        class="office-viewer-control",
        disabled=no_matches,
        on_click=dispatch(PdfFind(true)),
      ),
    )
    controls.push(
      @ui.icon_button(
        ui(locale, PdfNextMatch),
        "›",
        class="office-viewer-control",
        disabled=no_matches,
        on_click=dispatch(PdfFind(false)),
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
priv suberror PdfPasswordPrompt

///|
/// A password request belongs to the document, but its modal only lives
/// while that document is visible. Reopening the panel resumes the request.
fn pdf_password_subscription(state : State, ctx : Ctx) -> @sub.Sub {
  guard active_pdf_document(state, ctx)
    is Some((_, { status: PdfPasswordRequired(..), .. }, _)) else {
    return @sub.none
  }
  @sub.custom_sub("pdf-password", Local, PdfPasswordPrompt, (_, scheduler) => {
    scheduler.add(@dialog.show("pdf-password-dialog"))
    Some({
      unload: scheduler => scheduler.add(@dialog.close("pdf-password-dialog")),
      update_tagger: _ => (),
    })
  })
}

///|
fn pdf_password_dialog(
  locale~ : @i18n.Locale = English,
  dispatch : @cmd.Emit[Msg],
  state : State,
  ctx : Ctx,
) -> @html.Html {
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
      pdf_password_form(locale~, dispatch, state, ctx),
    ],
  )
}

///|
fn pdf_password_form(
  locale~ : @i18n.Locale,
  dispatch : @cmd.Emit[Msg],
  state : State,
  ctx : Ctx,
) -> @html.Html {
  guard active_pdf_document(state, ctx) is Some((_, document, _)) &&
    document.status is PdfPasswordRequired(incorrect~) else {
    return @html.nothing
  }
  @html.form(
    attrs=@html.Attrs::build().on_submit(event => {
      event.prevent_default()
      dispatch(PdfPasswordSubmitted)
    }),
    [
      @html.div([
        @html.input(
          input_type=Password,
          value=document.password,
          placeholder=ui(locale, PdfPassword),
          on_input=dispatch.map(value => PdfPasswordChanged(value)),
          attrs=@html.Attrs::build().aria_label(ui(locale, PdfPasswordLabel)),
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
        @ui.button(
          variant=Secondary,
          on_click=dispatch(PdfPasswordCancelled),
          ui(locale, CancelSelection),
        ),
        @ui.button(
          variant=Primary,
          type_="submit",
          disabled=document.password.is_empty(),
          ui(locale, PdfUnlock),
        ),
      ]),
    ],
  )
}
