///|
fn Button::view(self : Button, emit : @cmd.Emit[Msg]) -> @html.Html {
  match self.action.intent() {
    OpenAuthorization(url) =>
      @ui.button_link(
        href=url,
        target=Blank,
        rel="noopener noreferrer",
        self.label,
      )
    Send(msg) =>
      @rui.button(
        variant=Secondary,
        disabled=!self.enabled,
        on_click=emit(msg),
        self.label,
      )
  }
}

///|
fn Status::view(self : Status) -> @html.Html {
  match self {
    Status(text) => @html.span(class="form-row-status", text)
    Success(text) => @html.span(class="form-row-status success", text)
    Error(text) => @html.span(class="form-row-status danger", text)
    Code(text) => @html.code(class="form-row-status", text)
  }
}

///|
pub fn view(
  emit : @cmd.Emit[Msg],
  state : State,
  locale : @i18n.Locale,
  cloud~ : Bool = false,
  disconnected~ : Bool = false,
) -> @html.Html {
  let form = state.form(locale, cloud~, disconnected~)
  let rows : Map[String, @html.Html] = Map([])
  for row in form.rows {
    rows[row.id] = @ui.form_row(
      row.title,
      [
        ..row.statuses.map(Status::view),
        ..row.controls.map(button => button.view(emit)),
      ],
      desc?=row.detail,
      stack=row.stack,
    )
  }
  @ui.form_section(form.heading, rows, actions=[form.refresh.view(emit)])
}
