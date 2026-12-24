// The custom-model section of the API page: stored entries with edit/delete
// actions and an inline editor.

///|
fn custom_model_rows(
  dispatch : @cmd.Emit[Msg],
  model : ApiSettingsInput,
  secondary_variant~ : @rui.ButtonVariant,
) -> Array[@html.Html] {
  let locale = model.locale
  let rows : Array[@html.Html] = []
  let entries = model.models
  let editing = model.custom_model
  for entry in entries {
    let replaces_this = match editing {
      Some({ original: Some(original), .. }) => original == entry.id
      _ => false
    }
    if replaces_this {
      rows.append(custom_model_editor_rows(dispatch, model, secondary_variant~))
    } else {
      rows.push(
        custom_model_entry_row(dispatch, model, entry, secondary_variant~),
      )
    }
  }
  if entries.is_empty() && editing is None {
    rows.push(@ui.form_row("", [], desc=@settings.text(locale, NoCustomModels)))
  }
  if editing is Some({ original: None, .. }) {
    rows.append(custom_model_editor_rows(dispatch, model, secondary_variant~))
  } else {
    rows.push(
      @ui.form_row("", [
        @rui.button(
          variant=secondary_variant,
          disabled=model.saving || entries.length() >= @protocol.MaxCustomModels,
          on_click=dispatch(CustomModel(Add)),
          @settings.text(locale, AddModel),
        ),
      ]),
    )
  }
  rows
}

///|
fn custom_model_entry_row(
  dispatch : @cmd.Emit[Msg],
  model : ApiSettingsInput,
  entry : @protocol.CustomModel,
  secondary_variant~ : @rui.ButtonVariant,
) -> @html.Html {
  let locale = model.locale
  @ui.form_row(
    custom_model_display_name(entry),
    [
      connection_probe_status_line(model, model_id=Some(entry.id)),
      connection_test_button(
        dispatch,
        model,
        model_id=Some(entry.id),
        secondary_variant~,
      ),
      @rui.button(
        variant=secondary_variant,
        on_click=dispatch(CustomModel(Edit(entry.id))),
        @settings.text(locale, EditModel),
      ),
      @rui.button(
        variant=Destructive,
        disabled=model.saving,
        on_click=dispatch(CustomModel(Delete(entry.id))),
        @settings.text(locale, DeleteModel),
      ),
    ],
    desc=entry.id,
  )
}

///|
fn custom_model_editor_rows(
  dispatch : @cmd.Emit[Msg],
  model : ApiSettingsInput,
  secondary_variant~ : @rui.ButtonVariant,
) -> Array[@html.Html] {
  let locale = model.locale
  guard model.custom_model is Some(draft) else { return [] }
  let submission = draft.submission(model.models)
  let field = (
    value : String,
    placeholder : String,
    label : @settings.Message,
    on_input : @cmd.Emit[String],
    hint : @settings.Message,
    error : @settings.Message?,
    compact : Bool,
  ) => {
    let invalid = error is Some(_)
    let title = @settings.text(locale, label)
    let input = @rui.input(
      class=if compact { "form-input compact" } else { "form-input" },
      invalid~,
      input_type=@html.InputType::Text,
      value~,
      placeholder~,
      on_input~,
      attrs=@html.Attrs::build()
        .aria_label(title)
        .aria_invalid(if invalid { "true" } else { "false" })
        .data_set("focus-owner", ""),
    )
    @ui.form_row(
      title,
      [input],
      desc=@settings.text(locale, error.unwrap_or(hint)),
      desc_invalid=invalid,
    )
  }
  [
    field(
      draft.id,
      "gemini-4-hydrogen",
      ModelId,
      dispatch.map(value => CustomModel(IdChanged(value))),
      ModelIdHint,
      submission.id_error,
      false,
    ),
    field(
      draft.label,
      "Gemini 4 Hydrogen",
      ModelName,
      dispatch.map(value => CustomModel(LabelChanged(value))),
      ModelNameHint,
      None,
      false,
    ),
    field(
      draft.window.text(),
      "1000000",
      ModelContextWindow,
      dispatch.map(value => CustomModel(WindowChanged(value))),
      ModelContextWindowHint,
      draft.window.error(),
      true,
    ),
    @html.div(class="form-row custom-model-save-row", [
      @rui.button(
        variant=Default,
        disabled=model.saving || submission.model is None,
        on_click=dispatch(CustomModel(Submit)),
        @settings.text(locale, SaveModel),
      ),
      @rui.button(
        variant=secondary_variant,
        on_click=dispatch(CustomModel(Cancel)),
        @settings.text(locale, Cancel),
      ),
    ]),
  ]
}
