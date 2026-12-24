// Saved custom models for the Custom URL provider slot: shared model matching,
// inline editor state, and whole-list persistence via `settings.set`.

///|
priv enum CustomModelMsg {
  Add
  Edit(String)
  IdChanged(String)
  LabelChanged(String)
  WindowChanged(String)
  Submit
  Cancel
  Delete(String)
}

///|
/// The engine model a saved custom entry resolves to: a built-in tier when the
/// user named a shipped id, or `Custom(id)` with the entry's context window.
fn custom_model_engine_model(entry : @protocol.CustomModel) -> @deepseek.Model {
  match parse_engine_model(entry.id) {
    Some(Custom(_)) | None =>
      @deepseek.Custom(entry.id, context_window=entry.context_window)
    Some(builtin) => builtin
  }
}

///|
/// Whether `model` names `entry`. Custom ids match by wire id regardless of
/// context window (session records carry the parse default).
fn custom_model_matches(
  entry : @protocol.CustomModel,
  model : @deepseek.Model,
) -> Bool {
  match (parse_engine_model(entry.id), model) {
    (Some(Custom(entry_id, ..)), Custom(model_id, ..)) => entry_id == model_id
    (Some(builtin), model) => builtin == model
    (None, Custom(model_id, ..)) => entry.id == model_id
    (None, _) => false
  }
}

///|
fn find_custom_model(
  models : Array[@protocol.CustomModel],
  model : @deepseek.Model,
) -> @protocol.CustomModel? {
  models
  .search_by(entry => custom_model_matches(entry, model))
  .map(index => models[index])
}

///|
fn custom_model_display_name(entry : @protocol.CustomModel) -> String {
  match entry.label {
    Some(label) => label
    None => custom_model_engine_model(entry).label()
  }
}

///|
/// The entry the editor holds: a new one when `original` is `None`, or the
/// stored entry named by `original` when editing an existing one.
#derive(Eq)
priv struct CustomModelDraft {
  original : String?
  id : String
  label : String
  window : CustomModelWindow
}

///|
#derive(Eq)
priv enum CustomModelWindow {
  Default(String)
  Parsed(String, Int32)
  Invalid(String)
}

///|
fn CustomModelWindow::text(self : CustomModelWindow) -> String {
  match self {
    Default(text) | Parsed(text, _) | Invalid(text) => text
  }
}

///|
fn CustomModelWindow::error(self : CustomModelWindow) -> @settings.Message? {
  if self is Invalid(_) {
    Some(ModelContextWindowInvalid)
  } else {
    None
  }
}

///|
fn CustomModelDraft::empty() -> CustomModelDraft {
  { original: None, id: "", label: "", window: Default(""), }
}

///|
fn CustomModelDraft::of(entry : @protocol.CustomModel) -> CustomModelDraft {
  {
    original: Some(entry.id),
    id: entry.id,
    label: entry.label.unwrap_or(""),
    window: CustomModelWindow::parse(entry.context_window.to_string()),
  }
}

///|
fn CustomModelWindow::parse(raw : String) -> CustomModelWindow {
  if raw.is_blank() {
    return Default(raw)
  }
  let text = raw.trim().to_owned().replace_all(old=",", new="")
  let value : Int32 = @string.from_str(text) catch { _ => return Invalid(raw) }
  if value >= @protocol.MinCustomModelContextWindow &&
    value <= @protocol.MaxCustomModelContextWindow {
    Parsed(raw, value)
  } else {
    Invalid(raw)
  }
}

///|
priv struct CustomModelSubmission {
  id_error : @settings.Message?
  model : @protocol.CustomModel?
}

///|
fn CustomModelDraft::submission(
  self : CustomModelDraft,
  existing : Array[@protocol.CustomModel],
) -> CustomModelSubmission {
  let blocked : CustomModelSubmission = { id_error: None, model: None, }
  let id = self.id.trim().to_owned()
  if id.is_empty() {
    return blocked
  }
  let parsed = parse_engine_model(id)
  if existing.any(entry => {
      self.original != Some(entry.id) &&
      (
        entry.id == id ||
        (parsed is Some(model) && custom_model_matches(entry, model))
      )
    }) {
    return { id_error: Some(ModelIdDuplicate), model: None, }
  }
  if self.original is None && existing.length() >= @protocol.MaxCustomModels {
    return blocked
  }
  let context_window = match self.window {
    Default(_) => @protocol.DefaultCustomModelContextWindow
    Parsed(_, value) => value
    Invalid(_) => return blocked
  }
  let label = self.label.trim().to_owned()
  {
    id_error: None,
    model: Some({
      id,
      label: if label.is_empty() {
        None
      } else {
        Some(label)
      },
      context_window,
    }),
  }
}

///|
/// Apply this draft to `existing`, replacing in place when editing or appending
/// when adding a new entry.
fn CustomModelDraft::apply(
  self : CustomModelDraft,
  existing : Array[@protocol.CustomModel],
  updated : @protocol.CustomModel,
) -> Array[@protocol.CustomModel] {
  match self.original {
    Some(original) => {
      let next : Array[@protocol.CustomModel] = []
      let mut replaced = false
      for entry in existing {
        if entry.id == original {
          next.push(updated)
          replaced = true
        } else {
          next.push(entry)
        }
      }
      if !replaced {
        next.push(updated)
      }
      next
    }
    None => [..existing, updated]
  }
}

///|
fn Model::custom_models(self : Model) -> Array[@protocol.CustomModel] {
  self.host_settings().map(settings => settings.models).unwrap_or([])
}

///|
fn custom_models_settings_patch(
  models : Array[@protocol.CustomModel],
  credential? : @protocol.ProviderPatch,
) -> @protocol.SettingsSetPayload {
  settings_patch(providers?=credential.map(edit => { "custom": edit }), models~)
}

///|
/// Keep edits made while a save was in flight. After an add or rename,
/// further edits to the same draft now target the committed model id.
fn Model::accept_custom_model(
  self : Model,
  submitted : CustomModelDraft,
) -> Model {
  guard self.custom_model is Some(draft) && draft.original == submitted.original else {
    return self
  }
  if draft == submitted {
    { ..self, custom_model: None, }
  } else {
    {
      ..self,
      custom_model: Some({
        ..draft,
        original: Some(submitted.id.trim().to_owned()),
      }),
    }
  }
}

///|
fn Model::update_custom_model(
  self : Model,
  dispatch : @cmd.Emit[Msg],
  msg : CustomModelMsg,
) -> (@cmd.Cmd, Model) {
  match (msg, self.custom_model) {
    (Add, _) =>
      if self.custom_models().length() >= @protocol.MaxCustomModels {
        (@cmd.none, self)
      } else {
        (
          @cmd.none,
          {
            ..self.reopen_closing_setup(),
            custom_model: Some(CustomModelDraft::empty()),
          },
        )
      }
    (Edit(id), _) => {
      let entries = self.custom_models()
      let draft = entries
        .search_by(entry => entry.id == id)
        .map(index => CustomModelDraft::of(entries[index]))
      (
        @cmd.none,
        {
          ..(if draft is Some(_) { self.reopen_closing_setup() } else { self }),
          custom_model: draft,
        },
      )
    }
    (IdChanged(value), Some(draft)) =>
      (@cmd.none, { ..self, custom_model: Some({ ..draft, id: value, }), })
    (LabelChanged(value), Some(draft)) =>
      (@cmd.none, { ..self, custom_model: Some({ ..draft, label: value, }), })
    (WindowChanged(value), Some(draft)) =>
      (
        @cmd.none,
        {
          ..self,
          custom_model: Some({
            ..draft,
            window: CustomModelWindow::parse(value),
          }),
        },
      )
    (Cancel, _) => (@cmd.none, { ..self, custom_model: None, })
    (Submit, Some(draft)) => {
      guard !self.host_settings_saving() &&
        self.host_settings() is Some(settings) else {
        return (@cmd.none, self)
      }
      let existing = settings.models
      if draft.submission(existing).model is Some(updated) {
        let models = draft.apply(existing, updated)
        // Bundle an unsaved Custom API key only inside the setup modal once a
        // plausible Custom URL is present, and include that URL in the same
        // patch so an invalid URL rejects the credential write atomically.
        let credential : @protocol.ProviderPatch? = if self.api_setup.is_open() &&
          settings.endpoint.provider is Custom &&
          settings.endpoint.ready() &&
          self.staged_api_key() is Some(key) {
          Some({
            api_url: settings.endpoint.config(Custom).api_url,
            api_key: Some(key),
          })
        } else {
          None
        }
        self.enqueue_focused_settings(
          dispatch,
          custom_models_settings_patch(models, credential?),
          submitted_draft=draft,
        )
      } else {
        (@cmd.none, self)
      }
    }
    (Delete(id), _) => {
      guard !self.host_settings_saving() &&
        self.host_settings() is Some(settings) else {
        return (@cmd.none, self)
      }
      let next_models = settings.models.filter(entry => entry.id != id)
      let prepared = {
        ..self,
        custom_model: match self.custom_model {
          Some({ original: Some(original), .. }) if original == id => None
          other => other
        },
      }
      prepared.enqueue_focused_settings(
        dispatch,
        custom_models_settings_patch(next_models),
      )
    }
    _ => (@cmd.none, self)
  }
}

///|
test "custom model draft validates ids, windows, and applies edits in place" {
  let existing : Array[@protocol.CustomModel] = [
    { id: "alpha-model", label: Some("Alpha"), context_window: 131_072, },
    {
      id: "deepseek-flash",
      label: None,
      context_window: @protocol.DefaultCustomModelContextWindow,
    },
  ]
  let empty = CustomModelDraft::empty()
  assert_true(empty.submission(existing).model is None)
  // Blank window uses default; out-of-range or non-numeric blocks save.
  let named = { ..empty, id: "gemini-4-hydrogen", }
  let submission = named.submission(existing)
  assert_true(submission.model is Some(_))
  assert_eq(
    submission.model.unwrap().context_window,
    @protocol.DefaultCustomModelContextWindow,
  )
  for window in ["0", "many", "999", "10000001", "-5"] {
    let draft = { ..named, window: CustomModelWindow::parse(window), }
    assert_true(draft.submission(existing).model is None)
  }
  assert_true(CustomModelWindow::parse("131,072") is Parsed(_, 131_072))
  // Duplicate id and canonical built-in alias are rejected.
  assert_true(
    { ..empty, id: "alpha-model", }.submission(existing).id_error
    is Some(ModelIdDuplicate),
  )
  assert_true(
    { ..empty, id: "deepseek-v4-flash", }.submission(existing).id_error
    is Some(ModelIdDuplicate),
  )
  // Renaming replaces in place, keeping list order.
  let edit = { ..CustomModelDraft::of(existing[0]), id: "alpha-v2", label: "", }
  let renamed = edit.apply(existing, edit.submission(existing).model.unwrap())
  assert_eq(renamed.map(m => m.id), ["alpha-v2", "deepseek-flash"])
  assert_eq(renamed[0].label, None)
}

///|
test "custom_models_settings_patch omits providers unless a custom key is bundled" {
  let models : Array[@protocol.CustomModel] = [
    { id: "gemini-4-hydrogen", label: None, context_window: 1_000_000, },
  ]
  json_inspect(custom_models_settings_patch(models).to_json(), content={
    "models": [{ "id": "gemini-4-hydrogen", "context_window": 1000000 }],
  })
  json_inspect(
    custom_models_settings_patch(models, credential={
      api_url: Some("https://proxy.example/v1"),
      api_key: Some("sk-custom"),
    }).to_json(),
    content={
      "providers": {
        "custom": {
          "api_url": "https://proxy.example/v1",
          "api_key": "sk-custom",
        },
      },
      "models": [{ "id": "gemini-4-hydrogen", "context_window": 1000000 }],
    },
  )
  // Enforces the host's MaxCustomModels cap for new entries while still
  // allowing edits to existing entries at the cap.
  let full : Array[@protocol.CustomModel] = [
    for i in 0..<@protocol.MaxCustomModels => {
      {
        id: "m-\{i}",
        label: None,
        context_window: @protocol.DefaultCustomModelContextWindow,
      }
    }
  ]
  assert_true(
    { ..CustomModelDraft::empty(), id: "overflow", }.submission(full).model
    is None,
  )
  assert_true(
    { ..CustomModelDraft::of(full[0]), label: "Renamed", }.submission(full).model
    is Some(_),
  )
}
