///|
fn Source::wire(self : Source) -> String {
  match self {
    Builtin => "builtin_moonbit_guide"
    Custom => "custom"
  }
}

///|
pub fn[A] Model::native_rows(
  self : Model,
  form : @mobile_shell.Form[A],
  locale : @i18n.Locale,
  send : (Msg) -> A,
  ready~ : Bool,
  saving~ : Bool,
) -> Unit {
  let enabled = ready && !saving
  form.picker(
    "prompt",
    text(locale, AdditionalPrompt),
    self.source.wire(),
    [
      (Source::Builtin.wire(), text(locale, MoonBitGuide)),
      (Source::Custom.wire(), text(locale, CustomPrompt)),
    ],
    value => send(Selected(value)),
    enabled~,
    detail=text(locale, AdditionalPromptDescription),
  )
  if self.source is Custom {
    form.field(
      "promptText",
      text(locale, CustomPrompt),
      self.draft.unwrap_or(self.custom_text),
      value => send(Edited(value)),
      input="multiline",
      enabled~,
    )
    if self.draft is Some(_) && !saving {
      form.text(text(locale, UnsavedChanges))
    }
    form.button(
      "savePrompt",
      text(locale, if saving { Saving } else { SavePrompt }),
      send(Save),
      enabled=enabled && self.draft is Some(_),
    )
  }
}

///|
/// Render the preference editor with a RUI-backed source selector. Selection,
/// text editing, persistence, and prompt resolution stay in this package.
pub fn component(
  model : @rabbita.Val[Model],
  locale : @rabbita.Val[@i18n.Locale],
  dispatch : @cmd.Emit[Msg],
  ready~ : @rabbita.Val[Bool],
  saving~ : @rabbita.Val[Bool],
) -> @rabbita.Val[@html.Html] {
  let disabled = ready.map2(saving, (ready, saving) => !ready || saving)
  let choice_select = model
    .map(m => m.source)
    .map3(locale, disabled, (source, locale, disabled) => {
      (source, locale, disabled)
    })
    .switch_by(
      input => {
        let (source, locale, disabled) = input
        @select.setting(
          id="prompt-choice",
          options=[
            {
              value: "builtin_moonbit_guide",
              label: text(locale, MoonBitGuide),
            },
            { value: "custom", label: text(locale, CustomPrompt), },
          ],
          selected=source.wire(),
          disabled~,
          aria_label=text(locale, AdditionalPrompt),
          change=dispatch.map(value => Selected(value)),
        )
      },
      by=input => {
        let (source, locale, disabled) = input
        "\{locale.tag()}:\{source.wire()}:\{disabled}"
      },
    )
  model.view5(locale, ready, saving, choice_select, (
    model,
    locale,
    ready,
    saving,
    choice_select,
  ) => {
    @html.fragment(
      [
        @ui.form_row(
          text(locale, AdditionalPrompt),
          [choice_select],
          desc=text(locale, AdditionalPromptDescription),
        ),
        ..if model.source is Custom {
          [
            @ui.form_row(
              text(locale, CustomPrompt),
              [
                @rui.textarea(
                  class="prompt-input",
                  value=model.draft.unwrap_or(model.custom_text),
                  disabled=!ready || saving,
                  rows=6,
                  on_input=dispatch.map(text => Edited(text)),
                  attrs=@html.Attrs::build()
                    .aria_label(text(locale, CustomPrompt))
                    .data_set("focus-owner", ""),
                ),
                @html.div(class="prompt-save-bar", [
                  @html.span(
                    class="prompt-save-status",
                    attrs=@html.Attrs::build().role("status"),
                    if model.draft is Some(_) && !saving {
                      text(locale, UnsavedChanges)
                    } else {
                      ""
                    },
                  ),
                  @rui.button(
                    disabled=!ready || saving || model.draft is None,
                    on_click=dispatch(Save),
                    text(locale, if saving { Saving } else { SavePrompt }),
                  ),
                ]),
              ],
              stack=true,
            ),
          ]
        },
      ],
    )
  })
}
