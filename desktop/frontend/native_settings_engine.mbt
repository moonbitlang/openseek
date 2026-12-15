///|
#derive(Eq)
priv struct NativeEngine {
  api : ApiSettingsInput
  error : String?
  followup : FollowupBehavior
  prompt : @prompt.Model
  max_steps : String
}

///|
fn Model::native_engine(self : Model) -> NativeEngine {
  let host = self
    .focused_device()
    .map(d => {
      (d.host_settings, d.bridge, d.connection_generation, d.openai_oauth)
    })
  {
    api: api_settings_input(
      host,
      self.focused,
      (self.setup_api_key, self.openai_oauth_callback_input),
      (self.api_connection_probe, self.api_balance),
      self.custom_model,
      self.locale,
      (self.is_desktop, self.account_controls.connecting),
    ),
    error: self.host_settings_error(),
    followup: self
    .host_settings()
    .map_or(FollowupSteer, s => s.endpoint.followup_behavior),
    prompt: self.default_prompt,
    max_steps: self.max_steps,
  }
}

///|
fn NativeEngine::form(
  self : NativeEngine,
  locale : @i18n.Locale,
) -> @mobile_shell.Form[Msg] {
  let form : @mobile_shell.Form[Msg] = @mobile_shell.Form::new()
  let api = self.api
  if !api.loaded {
    form.text(@settings.text(locale, LoadingSettings))
  }
  form.section(@settings.text(locale, ApiModels))
  api.native_rows(form)
  form.section(@settings.text(locale, AgentBehavior))
  if self.error is Some(message) {
    form.text(message, error=true)
    form.button("retry", shell_text(locale, RetryLabel), RetryHostSettings)
  }
  self.prompt.native_rows(
    form,
    locale,
    msg => Msg::Prompt(msg),
    ready=api.loaded,
    saving=api.saving,
  )
  form.field(
    "maxSteps",
    @settings.text(locale, MaxSteps),
    self.max_steps,
    value => MaxStepsChanged(value),
    input="number",
    detail=@settings.text(locale, MaxStepsDescription),
  )
  native_followup(form, locale, self.followup, enabled=api.loaded)
  form
}

///|
fn ApiSettingsInput::native_probe(
  self : ApiSettingsInput,
  form : @mobile_shell.Form[Msg],
  model~ : String? = None,
) -> Unit {
  if self.probe is Some(probe) && probe.payload.model == model {
    match probe.reply {
      None => form.text(@settings.text(self.locale, TestingConnection))
      Some({ error: Some(error), }) => form.text(error, error=true)
      Some(_) => form.text(@settings.text(self.locale, ConnectionSuccessful))
    }
  }
  form.button(
    "probe:" + model.unwrap_or(""),
    @settings.text(self.locale, TestConnection),
    TestApiConnection(model),
    enabled=self.can_probe &&
      !(self.probe is Some({ reply: None, .. })) &&
      (!(self.provider is OpenAIOAuth) || !self.openai_oauth.busy),
  )
}

///|
fn ApiSettingsInput::native_rows(
  self : ApiSettingsInput,
  form : @mobile_shell.Form[Msg],
) -> Unit {
  let locale = self.locale
  fn text(key : @settings.Message) -> String {
    @settings.text(locale, key)
  }
  if self.save_error is Some(message) {
    form.items.push({
      "kind": "notice",
      "title": notice_text(locale, SaveSettings(message)),
      "error": true,
    })
  }
  if @interop.is_native_ssh(self.focused) {
    form.button(
      "local",
      text(OpenLocalApiSettings),
      OpenLocalApiSettings,
      detail=text(LocalApiFallbackDescription),
    )
    return
  }
  form.picker(
    "provider",
    text(ApiEndpoint),
    self.provider.wire(),
    provider_options(locale).map(o => (o.value, o.label)),
    value => ProviderChanged(value),
    enabled=self.loaded,
    detail=provider_hint(self, self.provider),
  )
  if !self.ready {
    for step in provider_steps(self.provider) {
      form.text(text(step))
    }
    if provider_link(self.provider) is Some((url, label)) {
      form.items.push({ "kind": "link", "title": text(label), "url": url })
    }
  }
  if self.provider.is_custom_endpoint() {
    form.field(
      "url",
      text(EndpointUrl),
      self.custom_url,
      value => CustomApiUrlChanged(value),
      input="url",
      enabled=self.loaded,
      detail=text(EndpointUrlDescription),
    )
  }
  match self.provider {
    OpenAIOAuth => self.native_oauth(form)
    MoonBit365 => {
      form.text(
        text(Account),
        detail=text(
          if self.key_saved {
            MoonBit365AccountSignedIn
          } else {
            MoonBit365AccountSignIn
          },
        ),
      )
      if self.key_saved {
        self.native_probe(form)
      } else {
        form.button(
          "signIn",
          text(SignIn),
          RemoteConnectClicked,
          enabled=!self.remote_connecting,
        )
      }
    }
    // A local Ollama server takes no credential; the saved models below each
    // carry their own connection test.
    Ollama => self.native_probe(form)
    provider => {
      let label = match provider {
        Deepseek => text(DeepseekApiKey)
        Glm => text(GlmApiKey)
        OpenRouter => text(OpenRouterApiKey)
        _ => text(CustomApiKey)
      }
      form.field(
        "key:" + self.provider.wire(),
        label,
        self.setup_api_key,
        value => SetupApiKeyChanged(value),
        input="password",
        enabled=self.loaded,
        detail=if self.key_saved && self.setup_api_key.is_empty() {
          text(SavedKey)
        } else {
          text(KeyStorageDescription)
        },
      )
      if !(self.provider is Custom) {
        self.native_probe(form)
      }
      form.button(
        "saveKey",
        text(SaveApiKey),
        SaveApiKey,
        enabled=self.loaded && !self.setup_api_key.is_blank(),
      )
    }
  }
  if self.balance_queryable {
    let (balance, warning) = self.balance_text()
    form.text(
      text(if self.provider is MoonBit365 { Quota } else { Balance }),
      detail=balance,
      error=warning,
    )
    form.button(
      "refreshBalance",
      shell_text(locale, RefreshLabel),
      RefreshApiBalance,
      enabled=!self.balance.loading(),
    )
  }
  if self.provider.is_custom_endpoint() {
    self.native_models(form)
  }
}

///|
fn ApiSettingsInput::native_models(
  self : ApiSettingsInput,
  form : @mobile_shell.Form[Msg],
) -> Unit {
  fn text(key : @settings.Message) -> String {
    @settings.text(self.locale, key)
  }
  for entry in self.models {
    if self.custom_model is Some({ original: Some(id), .. }) && id == entry.id {
      continue
    }
    form.section(custom_model_display_name(entry))
    form.text(entry.id)
    self.native_probe(form, model=Some(entry.id))
    form.button(
      "edit:" + entry.id,
      text(EditModel),
      CustomModel(Edit(entry.id)),
    )
    form.button(
      "delete:" + entry.id,
      text(DeleteModel),
      CustomModel(Delete(entry.id)),
      enabled=!self.saving,
      danger=true,
    )
  }
  if self.custom_model is Some(draft) {
    form.section(
      text(if draft.original is Some(_) { EditModel } else { AddModel }),
    )
    form.field(
      "modelId",
      text(ModelId),
      draft.id,
      value => CustomModel(IdChanged(value)),
      detail=text(draft.id_error(self.models).unwrap_or(ModelIdHint)),
    )
    form.field(
      "label",
      text(ModelName),
      draft.label,
      value => CustomModel(LabelChanged(value)),
      detail=text(ModelNameHint),
    )
    form.field(
      "window",
      text(ModelContextWindow),
      draft.window,
      value => CustomModel(WindowChanged(value)),
      input="number",
      detail=text(
        if draft.window_ok() {
          ModelContextWindowHint
        } else {
          ModelContextWindowInvalid
        },
      ),
    )
    form.button(
      "saveModel",
      text(SaveModel),
      CustomModel(Submit),
      enabled=!self.saving && draft.can_submit(self.models),
    )
    form.button("cancelModel", text(Cancel), CustomModel(Cancel))
  } else {
    if self.models.is_empty() {
      form.text(text(NoCustomModels))
    }
    form.button(
      "addModel",
      text(AddModel),
      CustomModel(Add),
      enabled=!self.saving && self.models.length() < @protocol.MaxCustomModels,
    )
  }
}

///|
fn ApiSettingsInput::native_oauth(
  self : ApiSettingsInput,
  form : @mobile_shell.Form[Msg],
) -> Unit {
  fn text(key : @settings.Message) -> String {
    @settings.text(self.locale, key)
  }
  let oauth = self.openai_oauth
  let enabled = self.loaded && !oauth.busy
  if oauth.login_in_progress {
    form.text(text(FinishSignIn))
    if oauth.authorize_url is Some(url) && @preview.is_web_url(url) {
      form.items.push({ "kind": "link", "title": text(Open), "url": url })
    }
    form.button("cancelAuth", text(CancelSignIn), OpenAIOAuthCancelSignIn)
    form.field(
      "callback",
      text(OpenAIOAuthCallbackPlaceholder),
      self.openai_oauth_callback_input,
      value => OpenAIOAuthCallbackInputChanged(value),
      input="password",
      enabled=!oauth.busy,
    )
    form.button(
      "submitAuth",
      text(OpenAIOAuthSubmitCallback),
      OpenAIOAuthSubmitCallback,
      enabled=!oauth.busy && !self.openai_oauth_callback_input.is_blank(),
    )
  } else if (if oauth.loaded { oauth.signed_in } else { self.key_saved }) {
    form.text(
      oauth.email.unwrap_or(oauth.account_id.unwrap_or(text(SignedIn))),
      detail=oauth.plan_type.unwrap_or(""),
    )
    if (oauth.loaded && oauth.models.is_empty()) ||
      oauth.models_error is Some(_) ||
      oauth.status_unavailable() {
      if oauth.models_error is None {
        form.text(text(OpenAIOAuthNoModels))
      }
      form.button(
        "refreshModels",
        text(OpenAIOAuthRetryModels),
        OpenAIOAuthRefreshModels,
        enabled~,
      )
    }
    self.native_probe(form)
    form.button(
      "signOut",
      text(SignOut),
      OpenAIOAuthSignOut,
      enabled~,
      danger=true,
    )
  } else {
    form.text(
      text(OpenAIOAuthSignedOut),
      detail=text(OpenAIOAuthAccountDescription),
    )
    form.button("signIn", text(SignInChatGPT), OpenAIOAuthStartSignIn, enabled~)
  }
  if oauth.last_error is Some(error) {
    form.text(error, error=true)
  }
  if oauth.models_error is Some(error) && oauth.last_error != Some(error) {
    form.text(error, error=true)
  }
}
