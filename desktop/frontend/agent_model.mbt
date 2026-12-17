// The unified model chip: one composer control whose grouped menu spans both
// agents. Picking an option decides an (agent, model) pair — the state is two
// facts even though the control is one select. A conversation's agent is
// fixed by its first turn; only a composing conversation (an OpenSeek chat
// with nothing sent, or a Codex draft with no app-server thread) may still be
// handed to the other agent, so only those chips offer both groups.

///|
/// Which agent runs a conversation.
#derive(Eq)
priv enum AgentChoice {
  OpenSeekAgent
}

///|
fn AgentChoice::wire(self : AgentChoice) -> String {
  match self {
    OpenSeekAgent => "openseek"
  }
}

///|
fn AgentChoice::parse(value : String) -> AgentChoice? {
  match value.trim() {
    "openseek" => Some(OpenSeekAgent)
    _ => None
  }
}

///|
/// One pick in the unified model chip, encoded into the native select's
/// option value.
priv enum ModelChoice {
  OpenSeekModel(@deepseek.Model)
}

///|
const OpenSeekChoicePrefix = "openseek:"

///|
fn ModelChoice::wire(self : ModelChoice) -> String {
  match self {
    OpenSeekModel(model) => OpenSeekChoicePrefix + model.to_string()
  }
}

///|
fn ModelChoice::parse(value : String) -> ModelChoice? {
  if value.strip_prefix(OpenSeekChoicePrefix) is Some(rest) {
    return parse_engine_model(rest).map(model => OpenSeekModel(model))
  }
  None
}

///|
test "model choices round-trip with the openseek namespace" {
  assert_true(
    ModelChoice::parse("openseek:deepseek-v4-pro")
    is Some(OpenSeekModel(Deepseek(V4Pro))),
  )
  assert_true(
    ModelChoice::parse("openseek:glm-5.3") is Some(OpenSeekModel(Glm(G53))),
  )
  assert_true(ModelChoice::parse("deepseek-v4-pro") is None)
  assert_true(ModelChoice::parse("openseek:") is None)
  inspect(
    ModelChoice::OpenSeekModel(Deepseek(V4Flash)).wire(),
    content="openseek:deepseek-flash",
  )
}

///|
test "agent choices round-trip their wire names" {
  assert_true(AgentChoice::parse("openseek") is Some(OpenSeekAgent))
  assert_true(AgentChoice::parse("") is None)
  assert_true(AgentChoice::parse("claude") is None)
  inspect(AgentChoice::OpenSeekAgent.wire(), content="openseek")
}

///|
/// The OpenSeek group offers the models the configured provider serves: the
/// DeepSeek service tiers, the GLM models, or — for a custom endpoint — only the
/// entries saved for it, because that endpoint's models and their windows are
/// named in the section above and nothing else is known to be served by it. A
/// conversation running a model outside that list keeps it visible, same as the
/// old selector.
fn openseek_model_group(
  provider : ApiProvider,
  selected : @deepseek.Model,
  saved : Array[@protocol.CustomModel],
  openai_models : Array[@protocol.OpenAIOAuthModelInfo],
  locale : @i18n.Locale,
) -> @composer.ModelGroup {
  let listed : Array[@deepseek.Model] = match provider {
    Deepseek | MoonBit365 | OpenRouter => [Deepseek(V4Pro), Deepseek(V4Flash)]
    Glm => [Glm(G53), Glm(G53Flash)]
    Custom | Ollama | OpenAIOAuth => []
  }
  let options = listed.map(model => @composer.ModelOption::{
    value: ModelChoice::OpenSeekModel(model).wire(),
    label: model.label(),
  })
  if provider.is_custom_endpoint() {
    for entry in saved {
      options.push({
        value: ModelChoice::OpenSeekModel(custom_model_engine_model(entry)).wire(),
        label: custom_model_display_name(entry),
      })
    }
  }
  if provider is OpenAIOAuth {
    for entry in openai_models {
      options.push({
        value: ModelChoice::OpenSeekModel(openai_oauth_engine_model(entry)).wire(),
        label: entry.display_name,
      })
    }
  }
  let selected_is_listed = listed.contains(selected) ||
    (
      provider.is_custom_endpoint() &&
      find_custom_model(saved, selected) is Some(_)
    ) ||
    (
      provider is OpenAIOAuth &&
      find_openai_oauth_model(openai_models, selected) is Some(_)
    )
  if !selected_is_listed {
    let name = if provider is OpenAIOAuth {
      find_openai_oauth_model(openai_models, selected)
      .map(entry => entry.display_name)
      .unwrap_or(selected.label())
    } else if provider.is_custom_endpoint() || selected is @deepseek.Custom(_) {
      find_custom_model(saved, selected)
      .map(custom_model_display_name)
      .unwrap_or(selected.label())
    } else {
      selected.label()
    }
    options.push({
      value: ModelChoice::OpenSeekModel(selected).wire(),
      label: if model_availability_for(provider, selected, saved, openai_models)
        is ModelReady {
        name
      } else {
        name + " " + @settings.text(locale, ModelNotOnEndpointLabel)
      },
    })
  }
  { label: "OpenSeek", options, }
}

///|
/// The model chip on an OpenSeek conversation.
fn Model::openseek_model_chip(
  self : Model,
  conv : Conversation,
) -> @composer.ModelSelect {
  let groups : Array[@composer.ModelGroup] = [
    openseek_model_group(
      self.api_provider(),
      conv.engine_model,
      self.host_settings().map(settings => settings.models).unwrap_or([]),
      self.openai_oauth().models,
      self.locale,
    ),
  ]
  {
    id: "openseek-model-picker",
    groups,
    selected: ModelChoice::OpenSeekModel(conv.engine_model).wire(),
    // Nothing to pick until the section names a model, so the menu stays
    // closed rather than offering the placeholder this chat carries.
    disabled: self.model_availability(conv.engine_model) is ModelNoneSaved ||
    conv.controls.edit is Some(_) ||
    conv.controls.pending is Some(_) ||
    conv.pending_semantic_submission is Some(_),
    open: self.select_menu is Some(OpenSeekModelMenu),
    title: (match self.locale {
      SimplifiedChinese => "模型："
      TraditionalChinese => "模型："
      Japanese => "モデル："
      English => "Model: "
      Spanish => "Modelo: "
    }) +
    self.selected_model_name(conv.engine_model),
  }
}

///|
/// The name a conversation's model goes by: the entry's own name when the user
/// gave it one (on Custom or for a custom entry), the built-in's product name
/// otherwise.
fn Model::selected_model_name(self : Model, model : @deepseek.Model) -> String {
  if self.api_provider() is OpenAIOAuth {
    if find_openai_oauth_model(self.openai_oauth().models, model) is Some(entry) {
      return entry.display_name
    }
  }
  if self.api_provider().is_custom_endpoint() || model is @deepseek.Custom(_) {
    if find_custom_model(self.custom_models(), model) is Some(entry) {
      return custom_model_display_name(entry)
    }
  }
  model.label()
}

///|
fn Model::supports_reasoning_for(
  self : Model,
  channel : @interop.ChannelId,
  engine_model : @deepseek.Model,
) -> Bool {
  if self.provider_for(channel) is OpenAIOAuth {
    match self.openai_oauth_model_for(channel, engine_model) {
      Some(entry) => !entry.supported_reasoning_levels.is_empty()
      None => false
    }
  } else {
    engine_model.supports_reasoning()
  }
}

///|
fn Model::thinking_for(
  self : Model,
  channel : @interop.ChannelId,
  engine_model : @deepseek.Model,
  reasoning : @protocol.Thinking,
) -> @protocol.Thinking? {
  // OpenAI OAuth carries its model-native `reasoning_effort` string instead of
  // DeepSeek's 3-tier `Thinking` enum.
  if self.provider_for(channel) is OpenAIOAuth {
    return None
  }
  if self.supports_reasoning_for(channel, engine_model) {
    Some(reasoning)
  } else {
    None
  }
}

///|
fn reasoning_effort_title_prefix(locale : @i18n.Locale) -> String {
  match locale {
    SimplifiedChinese => "推理强度："
    TraditionalChinese => "推理強度："
    Japanese => "推論の強度："
    English => "Reasoning effort: "
    Spanish => "Esfuerzo de razonamiento: "
  }
}

///|
fn openai_reasoning_effort_label(
  effort : String,
  locale~ : @i18n.Locale,
) -> String {
  match (effort.trim().to_lower(), locale) {
    ("none", SimplifiedChinese) => "关闭"
    ("none", TraditionalChinese) => "關閉"
    ("none", Japanese) => "オフ"
    ("none", English) => "None"
    ("none", Spanish) => "Ninguno"
    ("minimal", SimplifiedChinese) => "极低"
    ("minimal", TraditionalChinese) => "極低"
    ("minimal", Japanese) => "最小"
    ("minimal", English) => "Minimal"
    ("minimal", Spanish) => "Mínimo"
    ("low", SimplifiedChinese | TraditionalChinese | Japanese) => "低"
    ("low", English) => "Low"
    ("low", Spanish) => "Bajo"
    ("medium", SimplifiedChinese | TraditionalChinese | Japanese) => "中"
    ("medium", English) => "Medium"
    ("medium", Spanish) => "Medio"
    ("high", SimplifiedChinese | TraditionalChinese | Japanese) => "高"
    ("high", English) => "High"
    ("high", Spanish) => "Alto"
    ("xhigh", SimplifiedChinese) => "极高"
    ("xhigh", TraditionalChinese) => "極高"
    ("xhigh", Japanese) => "特高"
    ("xhigh", English) => "Extra High"
    ("xhigh", Spanish) => "Muy alto"
    ("max", SimplifiedChinese | TraditionalChinese) => "最高"
    ("max", Japanese) => "最大"
    ("max", English) => "Max"
    ("max", Spanish) => "Máximo"
    ("ultra", _) => "Ultra"
    _ => effort
  }
}

///|
/// OpenSeek's reasoning chip offers only the values its request format defines.
/// For OpenAI OAuth, the chip renders the selected live model's own advertised
/// `supported_reasoning_levels` and defaults to its `default_reasoning_level`.
/// An unknown model may be a provider such as Kimi, so hiding the chip there is
/// safer than sending a setting that provider deliberately ignores. GLM 5.3
/// cannot disable thinking — the engine maps `no` to GLM's lowest supported
/// effort — so its first option says "Low" rather than promising "Off".
fn Model::openseek_reasoning_chip(
  self : Model,
  conv : Conversation,
) -> @composer.ReasoningSelect? {
  if self.provider_for(conv.device) is OpenAIOAuth {
    guard self.openai_oauth_model_for(conv.device, conv.engine_model)
      is Some(entry) &&
      self.conversation_openai_reasoning(conv) is Some(selected) else {
      return None
    }
    let options : Array[@composer.ModelOption] = entry.supported_reasoning_levels.map(level => {
        value: level,
        label: openai_reasoning_effort_label(level, locale=self.locale),
      },
    )
    return Some({
      id: "openseek-reasoning-picker",
      options,
      selected,
      disabled: false,
      open: self.select_menu is Some(OpenSeekReasoningMenu),
      title: reasoning_effort_title_prefix(self.locale) +
      openai_reasoning_effort_label(selected, locale=self.locale),
    })
  }
  guard self.supports_reasoning_for(conv.device, conv.engine_model) else {
    return None
  }
  Some(
    openseek_reasoning_control(
      conv.engine_model,
      self.conversation_reasoning(conv),
      locale=self.locale,
      open=self.select_menu is Some(OpenSeekReasoningMenu),
      disabled=false,
    ),
  )
}

///|
fn openseek_reasoning_control(
  model : @deepseek.Model,
  reasoning : @protocol.Thinking,
  locale~ : @i18n.Locale,
  open~ : Bool,
  disabled~ : Bool,
) -> @composer.ReasoningSelect {
  let options : Array[@composer.ModelOption] = [
    {
      value: @protocol.ThinkingOff.wire(),
      label: @protocol.ThinkingOff.label_for_model(locale~, model),
    },
    {
      value: @protocol.ThinkingHigh.wire(),
      label: @protocol.ThinkingHigh.label(locale~),
    },
    {
      value: @protocol.ThinkingMax.wire(),
      label: @protocol.ThinkingMax.label(locale~),
    },
  ]
  {
    id: "openseek-reasoning-picker",
    options,
    selected: reasoning.wire(),
    disabled,
    open,
    title: reasoning_effort_title_prefix(locale) +
    reasoning.label_for_model(locale~, model),
  }
}

///|
test "the model menu lists saved entries under their own names" {
  let saved : Array[@protocol.CustomModel] = [
    {
      id: "gemini-4-carbon",
      label: Some("Gemini 4 Carbon"),
      context_window: @protocol.DefaultCustomModelContextWindow,
    },
    {
      id: "o3-mini",
      label: None,
      context_window: @protocol.DefaultCustomModelContextWindow,
    },
  ]
  let group = openseek_model_group(
    Deepseek,
    Deepseek(V4Flash),
    saved,
    [],
    English,
  )
  assert_eq(group.options.map(option => option.value), [
    "openseek:deepseek-v4-pro", "openseek:deepseek-flash",
  ])
  let stale = openseek_model_group(
    Deepseek,
    @deepseek.Custom(
      "gone-model",
      context_window=@protocol.DefaultCustomModelContextWindow,
    ),
    saved,
    [],
    English,
  )
  assert_eq(stale.options.map(option => option.value), [
    "openseek:deepseek-v4-pro", "openseek:deepseek-flash", "openseek:gone-model",
  ])
  let custom = openseek_model_group(
    Custom,
    @deepseek.Custom(
      "gemini-4-carbon",
      context_window=@protocol.DefaultCustomModelContextWindow,
    ),
    saved,
    [],
    English,
  )
  assert_eq(custom.options.map(option => option.label), [
    "Gemini 4 Carbon", "o3-mini",
  ])
  let kept = openseek_model_group(Custom, Deepseek(V4Flash), saved, [], English)
  assert_eq(kept.options.map(option => option.value), [
    "openseek:gemini-4-carbon", "openseek:o3-mini", "openseek:deepseek-flash",
  ])
  let with_flash : Array[@protocol.CustomModel] = [
    ..saved,
    { id: "deepseek-flash", label: None, context_window: 131_072, },
  ]
  let served = openseek_model_group(
    Custom,
    Deepseek(V4Flash),
    with_flash,
    [],
    English,
  )
  assert_eq(served.options.map(option => option.value), [
    "openseek:gemini-4-carbon", "openseek:o3-mini", "openseek:deepseek-flash",
  ])
}

///|
/// Whether the selected provider can run `model`, and why not when it cannot.
priv enum ModelAvailability {
  ModelReady
  ModelEntryDeleted
  ModelNotOnEndpoint
  ModelNoneSaved
}

///|
fn model_availability_for(
  provider : ApiProvider,
  model : @deepseek.Model,
  saved : Array[@protocol.CustomModel],
  openai_models : Array[@protocol.OpenAIOAuthModelInfo],
) -> ModelAvailability {
  match (provider, model) {
    (Custom | Ollama, _) if saved.is_empty() => ModelNoneSaved
    (Custom | Ollama, _) =>
      if find_custom_model(saved, model) is Some(_) {
        ModelReady
      } else if model is @deepseek.Custom(_) {
        ModelEntryDeleted
      } else {
        ModelNotOnEndpoint
      }
    (OpenAIOAuth, _) if openai_models.is_empty() => ModelNoneSaved
    (OpenAIOAuth, _) =>
      if find_openai_oauth_model(openai_models, model) is Some(_) {
        ModelReady
      } else {
        ModelNotOnEndpoint
      }
    (_, @deepseek.Custom(_)) => ModelNotOnEndpoint
    _ => ModelReady
  }
}

///|
fn Model::model_availability(
  self : Model,
  model : @deepseek.Model,
) -> ModelAvailability {
  model_availability_for(
    self.api_provider(),
    model,
    self.custom_models(),
    self.openai_oauth().models,
  )
}

///|
fn Model::conversation_model_ready(
  self : Model,
  model : @deepseek.Model,
) -> Bool {
  self.model_availability(model) is ModelReady
}
