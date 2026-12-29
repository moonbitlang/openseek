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
  id~ : String,
  label~ : String,
) -> @html.Html {
  let server = self.rows.get(0)
  if self.operation is Waiting(active, auth) &&
    server is Some(row) &&
    row.id == active {
    return authorization_row("authorization:" + active, locale, auth).view(emit)
  }
  let error = match self.error {
    Some(_) => self.error
    None => server.bind(row => row.error)
  }
  let action : Msg = server.map_or(Refresh, row => Connect(row.id))
  let retry = server is None && (self.is_empty() || error is Some(_))
  @html.fragment([
    if error is Some(message) {
      @ui.inline_error(message, announce=Alert)
    } else {
      @html.nothing
    },
    @rui.button(
      id~,
      disabled=!(self.operation is Idle) || (server is None && !retry),
      on_click=emit(action),
      if retry {
        text(
          locale,
          en="Retry",
          zh="重试",
          tw="重試",
          ja="再試行",
          es="Reintentar",
        )
      } else {
        label
      },
    ),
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
