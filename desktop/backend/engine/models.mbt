// Saved custom models for the Custom URL provider slot.
//
// The endpoint URL and API key live on the Custom provider slot in
// `engine-settings.json`, so each saved model stores only its wire `id`,
// optional display `label`, and `context_window`.

///|
fn parse_model_opt(id : String) -> @deepseek.Model? {
  Some(@deepseek.Model::parse(id)) catch {
    _ => None
  }
}

///|
fn model_ids_match(left : String, right : String) -> Bool {
  left == right ||
  (
    parse_model_opt(left) is Some(parsed) &&
    parse_model_opt(right) == Some(parsed)
  )
}

///|
fn find_custom_model(
  models : Array[@protocol.CustomModel],
  model : String,
) -> @protocol.CustomModel? {
  models
  .search_by(entry => model_ids_match(entry.id, model))
  .map(index => models[index])
}

///|
/// Tolerantly decode saved custom models from `engine-settings.json`. Corrupt
/// or unnamed entries are skipped, and duplicate ids keep their first entry.
fn decode_custom_models(
  raw : Map[String, Json],
) -> Array[@protocol.CustomModel] {
  let entries : Array[@protocol.CustomModel] = []
  guard raw.get("models") is Some(Array(items)) else { return entries }
  for item in items {
    guard item is Object(fields) else { continue }
    guard fields.get("id") is Some(String(raw_id)) else { continue }
    let id = raw_id.trim().to_owned()
    if id.is_empty() ||
      entries.any(existing => model_ids_match(existing.id, id)) {
      continue
    }
    let label = settings_text(fields, "label").map(value => {
      value.trim().to_owned()
    })
    let context_window = match fields.get("context_window") {
      Some(Number(value, ..)) if value > 0.0 => value.to_int()
      _ => @protocol.DefaultCustomModelContextWindow
    }
    entries.push({ id, label, context_window, })
  }
  entries
}

///|
/// Validate and normalize one complete custom-model list before writing it to
/// `engine-settings.json`.
fn normalize_custom_models(
  models : Array[@protocol.CustomModel],
) -> Array[@protocol.CustomModel] raise EngineError {
  guard models.length() <= @protocol.MaxCustomModels else {
    raise EngineError("too many saved models; remove one first")
  }
  let normalized : Array[@protocol.CustomModel] = []
  for entry in models {
    let id = entry.id.trim().to_owned()
    guard !id.is_empty() else { raise EngineError("a model needs a name") }
    guard !normalized.any(existing => model_ids_match(existing.id, id)) else {
      raise EngineError("duplicate model id '\{id}'")
    }
    let label = match entry.label {
      Some(raw) => {
        let trimmed = raw.trim().to_owned()
        if trimmed.is_empty() {
          None
        } else {
          Some(trimmed)
        }
      }
      None => None
    }
    let window = entry.context_window
    guard window >= @protocol.MinCustomModelContextWindow &&
      window <= @protocol.MaxCustomModelContextWindow else {
      raise EngineError(
        "a model's context window must be between \{@protocol.MinCustomModelContextWindow} and \{@protocol.MaxCustomModelContextWindow} tokens",
      )
    }
    normalized.push({ id, label, context_window: window, })
  }
  normalized
}
