///|
/// Visual track and thumb for any `role="switch"` button whose outer element
/// carries `aria-checked` (e.g. a labeled toolbar toggle or `switch_control`).
pub fn switch_track() -> @html.Html {
  @html.span(class="switch-control-track", "")
}

///|
/// A controlled switch; the caller supplies its state and handles activation.
pub fn switch_control(
  enabled~ : Bool,
  label~ : String,
  on_click~ : @cmd.Cmd,
  disabled~ : Bool = false,
  title? : String,
) -> @html.Html {
  @html.button(
    class="switch-control",
    type_="button",
    title=title.unwrap_or(label),
    disabled~,
    on_click~,
    attrs=@html.Attrs::build()
      .role("switch")
      .aria_label(label)
      .aria_checked(enabled.to_string()),
    switch_track(),
  )
}

///|
pub(all) enum ErrorAnnouncement {
  Alert
  Status
  Inherit
}

///|
pub fn inline_error(
  message : String,
  announce~ : ErrorAnnouncement,
  verbatim~ : Bool = false,
) -> @html.Html {
  let attrs = @html.Attrs::build()
  @html.span(
    class=if verbatim { "inline-error verbatim" } else { "inline-error" },
    attrs=match announce {
      Alert => attrs.role("alert")
      Status => attrs.role("status")
      Inherit => attrs
    },
    message,
  )
}

///|
/// A form row: name and optional description on the left, the control
/// on the right. `stack=true` drops the control below the text at full
/// width instead, for free-form fields (URLs, keys) that a narrow right
/// column would squeeze.
///
/// `desc_invalid=true` marks the description as a rejection rather than the
/// standing hint: it renders in the danger color and announces itself, so a
/// value the form refused cannot be mistaken for help text.
pub fn form_row(
  name : String,
  controls : Array[@html.Html],
  desc? : String,
  for_? : String,
  stack~ : Bool = false,
  hidden~ : Bool = false,
  desc_invalid~ : Bool = false,
) -> @html.Html {
  let label = match for_ {
    Some(id) => @html.label(for_=id, class="form-row-label", name)
    None => @html.div(class="form-row-label", name)
  }
  let text = [label]
  if desc is Some(desc) && !desc.is_empty() {
    if desc_invalid {
      text.push(inline_error(desc, announce=Alert))
    } else {
      text.push(@html.div(class="form-row-description", desc))
    }
  }
  @html.div(
    class=if stack { "form-row stack" } else { "form-row" },
    attrs=@html.Attrs::build().hidden(hidden),
    [
      @html.div(class="form-row-text", text),
      @html.div(class="form-row-controls", controls),
    ],
  )
}

///|
pub fn[C : @html.IsChildren] form_section(
  icon? : () -> @html.Html,
  title : String,
  rows : C,
  actions~ : Array[@html.Html] = [],
  card~ : Bool = false,
) -> @html.Html {
  @html.section(
    class="form-section",
    attrs=@html.Attrs::build().aria_label(title),
    [
      @html.div(class="form-section-header", [
        @html.div(
          class="form-section-title",
          [..icon.map_or([], image => [@icons.icon(image)]), @html.h2(title)],
        ),
        if actions.is_empty() {
          @html.nothing
        } else {
          @html.div(class="form-section-actions", actions)
        },
      ]),
      @html.div(
        class=if card {
          "form-section-body form-section-card card-surface"
        } else {
          "form-section-body"
        },
        rows,
      ),
    ],
  )
}
