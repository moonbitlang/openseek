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
fn Row::view(self : Row, emit : @cmd.Emit[Msg]) -> @html.Html {
  @ui.form_row(
    self.title,
    [
      ..self.statuses.map(Status::view),
      ..self.controls.map(button => button.view(emit)),
    ],
    desc?=self.detail,
    stack=self.stack,
  )
}

///|
/// The picker supplies only the connector for the selected service.
pub fn State::connect_view(
  self : State,
  emit : @cmd.Emit[Msg],
  locale : @i18n.Locale,
  option : (Msg?) -> @html.Html,
) -> @html.Html {
  let server = self.rows.get(0)
  if self.operation is Waiting(active, auth) &&
    server is Some(row) &&
    row.id == active {
    return authorization_row("authorization:" + active, locale, auth).view(emit)
  }
  let error = match self.error {
    Some(failure) => Some(failure.text(locale))
    None => server.bind(row => row.error)
  }
  let action = match (self.operation, server) {
    (Idle, Some(row)) => Some(Msg::Connect(row.id))
    (Idle, None) if self.is_empty() || error is Some(_) => Some(Refresh)
    _ => None
  }
  @html.fragment([
    if error is Some(message) {
      @ui.inline_error(message, announce=Alert)
    } else {
      @html.nothing
    },
    option(action),
  ])
}

///|
pub fn view(
  emit : @cmd.Emit[Msg],
  state : State,
  locale : @i18n.Locale,
  cloud~ : Bool = false,
) -> @html.Html {
  let form = state.form(locale, cloud~)
  let rows : Map[String, @html.Html] = Map([])
  for row in form.rows {
    rows[row.id] = row.view(emit)
  }
  @ui.form_section(form.heading, rows, actions=[form.refresh.view(emit)])
}
