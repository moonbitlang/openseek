// The host's engine endpoint settings, over the wire: `settings.get` seeds
// the mirror at bridge time, `settings.set` pushes each edit, and the
// `settings.changed` broadcast keeps every other client's mirror fresh
// (projected in bridge.mbt through the same `HostSettings::from_status`). Key
// material never travels down — only presence flags.

///|
/// Project the shared settings status used by both replies and broadcasts.
/// Each provider owns its credentials independently of the active selection.
fn HostSettings::from_status(
  payload : @protocol.SettingsStatusPayload,
) -> HostSettings {
  let provider = ApiProvider::parse(payload.provider)
  let mut providers = @sorted_map.SortedMap([])
  for
    provider in [
      Deepseek,
      MoonBit365,
      OpenAIOAuth,
      Glm,
      OpenRouter,
      Custom,
      Ollama,
    ] {
    if payload.providers.get(provider.wire()) is Some(config) {
      providers = providers.insert(provider, ProviderConfig::{
        api_url: config.api_url,
        has_api_key: config.has_api_key,
      })
    }
  }
  {
    revision: payload.revision,
    endpoint: {
      provider,
      providers,
      followup_behavior: FollowupBehavior::parse(payload.followup_behavior),
    },
    models: payload.models,
    prompt_source: payload.prompt_source,
    custom_prompt: payload.custom_prompt,
  }
}

///|
/// The complete base prompt this host's committed default gives a new chat
/// on `model`.
fn HostSettings::prompt_text(
  self : HostSettings,
  model : @deepseek.Model,
) -> String {
  @prompt.Model::new()
  .receive(self.prompt_source, self.custom_prompt)
  .text(model)
}

///|
fn HostEndpoint::config(
  self : HostEndpoint,
  provider : ApiProvider,
) -> ProviderConfig {
  self.providers.get(provider).unwrap_or({ api_url: None, has_api_key: false, })
}

///|
/// The URL a provider's settings field starts from. Ollama has a working
/// default; every other provider's URL is either fixed or user-entered.
fn HostEndpoint::api_url_for(
  self : HostEndpoint,
  provider : ApiProvider,
) -> String {
  match self.config(provider).api_url {
    Some(url) if !url.is_blank() => url
    _ => if provider is Ollama { OllamaFrontendDefaultApiUrl } else { "" }
  }
}

///|
fn HostEndpoint::key_saved(self : HostEndpoint) -> Bool {
  self.config(self.provider).has_api_key
}

///|
/// A connection's mirror before its first authoritative status.
fn HostSettingsMirror::loading() -> HostSettingsMirror {
  {
    current: None,
    pending: @vector.empty(),
    deferred: None,
    error: None,
    save_error: None,
  }
}

///|
/// Whether `settings` is at least as new as the accepted status. Equal is
/// deliberately accepted so a failed optimistic edit can be restored by an
/// authoritative `get`.
fn HostSettingsMirror::accepts(
  self : HostSettingsMirror,
  settings : HostSettings,
) -> Bool {
  !(self.current is Some(current) && settings.revision < current.revision)
}

///|
fn HostSettingsMirror::apply(
  self : HostSettingsMirror,
  settings : HostSettings,
) -> HostSettingsMirror {
  { ..self, current: Some(settings), deferred: None, error: None, }
}

///|
/// Retain the highest revision observed while optimistic writes are
/// outstanding. It is applied only when the last write settles, preventing
/// both stale rollback and mid-edit UI clobbering.
fn HostSettingsMirror::hold(
  self : HostSettingsMirror,
  settings : HostSettings,
) -> HostSettingsMirror {
  guard self.accepts(settings) else { return self }
  let deferred = match self.deferred {
    Some(current) if current.revision > settings.revision => current
    _ => settings
  }
  { ..self, deferred: Some(deferred), }
}

///|
/// Read the active provider directly, even when the patch also edits models.
fn provider_edit(
  patch : @protocol.SettingsSetPayload,
  provider : ApiProvider,
) -> @protocol.ProviderPatch? {
  patch.providers.bind(edits => edits.get(provider.wire()))
}

///|
fn HostEndpoint::with_custom_url(
  self : HostEndpoint,
  api_url : String?,
) -> HostEndpoint {
  let config = { ..self.config(Custom), api_url, }
  { ..self, providers: self.providers.insert(Custom, config), }
}

///|
fn HostEndpoint::with_api_url(
  self : HostEndpoint,
  provider : ApiProvider,
  api_url : String?,
) -> HostEndpoint {
  let config = { ..self.config(provider), api_url, }
  { ..self, providers: self.providers.insert(provider, config), }
}

///|
fn HostSettingsMirror::enqueue(
  self : HostSettingsMirror,
  patch : @protocol.SettingsSetPayload,
  key_generation? : Int32,
  submitted_draft? : CustomModelDraft,
) -> HostSettingsMirror {
  {
    ..self,
    save_error: None,
    pending: self.pending.push({ patch, key_generation, submitted_draft, }),
  }
}

///|
/// Adopt the host's canonical URL for our own URL edit only. A newer local
/// edit wins, and a deferred snapshot changing the URL still invalidates the key.
fn HostSettingsMirror::applied(
  self : HostSettingsMirror,
  settings : HostSettings,
) -> HostSettingsMirror {
  let current = if self.current is Some(current) &&
    self.pending.get(0) is Some(write) &&
    provider_edit(write.patch, Custom) is Some({ api_url: Some(url), .. }) &&
    current.endpoint.config(Custom).api_url == Some(url) {
    let url = settings.endpoint.config(Custom).api_url
    Some({ ..current, endpoint: current.endpoint.with_custom_url(url), })
  } else {
    self.current
  }
  { ..self.hold(settings), current, pending: self.pending.drop(1), }
}

///|
/// Only the latest key submission can still own the cleared input.
fn HostSettingsMirror::restorable_api_key(
  self : HostSettingsMirror,
  provider : ApiProvider,
  generation : Int32,
) -> String? {
  for write in self.pending {
    if write.key_generation == Some(generation) &&
      provider_edit(write.patch, provider) is Some({ api_key: Some(key), .. }) {
      return Some(key)
    }
  }
  None
}

///|
/// Seed (or refresh) the mirror from the host. Failed reads leave the mirror
/// intact and expose a retry, rather than silently stranding pending drafts.
fn fetch_host_settings(
  dispatch : @cmd.Emit[Msg],
  channel : @interop.ChannelId,
  connection_generation : Int32,
) -> @cmd.Cmd {
  let dispatch = dispatch.map((msg : DeviceMsg) => FromDevice(channel, msg))
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let reply = @interop.bridge_request(
        channel,
        @commands.settings_get,
        @protocol.EmptyPayload::NoPayload,
      ) catch {
        error => {
          scheduler.add(
            dispatch(
              HostSettingsLoadFailed(
                @interop.bridge_error_text(error),
                connection_generation~,
              ),
            ),
          )
          return
        }
      }
      scheduler.add(
        dispatch(
          HostSettingsLoaded(
            HostSettings::from_status(reply),
            connection_generation=Some(connection_generation),
          ),
        ),
      )
    })
    |> ignore
  })
}

///|
/// Push one settings patch to the host. The reply carries the post-write
/// state (`HostSettingsApplied` drains any queued follow-up write with the
/// confirmed revision and reconciles the mirror once empty); a failure aborts
/// dependent queued writes, surfaces as a toast, and refreshes host truth.
fn push_host_settings(
  dispatch : @cmd.Emit[Msg],
  channel : @interop.ChannelId,
  patch : @protocol.SettingsSetPayload,
  connection_generation : Int32,
  expected_revision~ : Int32,
) -> @cmd.Cmd {
  let dispatch = dispatch.map((msg : DeviceMsg) => FromDevice(channel, msg))
  let patch = { ..patch, expected_revision: Some(expected_revision), }
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let reply = @interop.bridge_request_in_order(
        channel, @commands.settings_set, patch,
      ) catch {
        error => {
          scheduler.add(
            dispatch(
              HostSettingsSaveFailed(
                @interop.bridge_error_text(error),
                connection_generation~,
              ),
            ),
          )
          return
        }
      }
      scheduler.add(
        dispatch(
          HostSettingsApplied(
            HostSettings::from_status(reply),
            connection_generation~,
          ),
        ),
      )
    })
    |> ignore
  })
}

///|
/// Queue one settings write on the focused host. At most one `settings.set` is
/// in flight per host so each queued write sends the preceding write's
/// confirmed revision and dependent writes abort automatically on failure.
fn Model::enqueue_focused_settings(
  self : Model,
  dispatch : @cmd.Emit[Msg],
  patch : @protocol.SettingsSetPayload,
  endpoint? : HostEndpoint,
  submitted_draft? : CustomModelDraft,
) -> (@cmd.Cmd, Model) {
  guard self.host_settings() is Some(current) else { return (@cmd.none, self) }
  let mirror = self.host_settings_mirror()
  let writes_key = provider_edit(patch, current.endpoint.provider)
    is Some({ api_key: Some(_), .. })
  let next = if writes_key { self.with_setup_api_key("") } else { self }
  let key_generation = if writes_key {
    Some(next.setup_api_key_generation)
  } else {
    None
  }
  let cmd = if mirror.pending.is_empty() {
    push_host_settings(
      dispatch,
      self.focused,
      patch,
      self.focused_connection_generation(),
      expected_revision=current.revision,
    )
  } else {
    @cmd.none
  }
  let current = { ..current, endpoint: endpoint.unwrap_or(current.endpoint), }
  let queued = mirror.enqueue(patch, key_generation?, submitted_draft?)
  (
    cmd,
    next.map_host_settings(self.focused, _ => {
      ..queued,
      current: Some(current),
    }),
  )
}

///|
fn Model::staged_api_key(self : Model) -> String? {
  let key = self.setup_api_key.trim()
  if key.is_empty() {
    None
  } else {
    Some(key.to_owned())
  }
}

///|
/// Persist a non-blank staged API key for the focused host's active provider.
/// When `settle_setup` is true, completing setup retires the modal (Custom
/// remains open until explicitly finished).
fn Model::commit_staged_api_key(
  self : Model,
  dispatch : @cmd.Emit[Msg],
  settle_setup~ : Bool = false,
) -> (@cmd.Cmd, Model) {
  guard self.host_settings() is Some({ endpoint, .. }) else {
    return (@cmd.none, self)
  }
  guard self.staged_api_key() is Some(api_key) else { return (@cmd.none, self) }
  match endpoint.provider {
    MoonBit365 | OpenAIOAuth => (@cmd.none, self)
    Deepseek | Glm | OpenRouter | Custom | Ollama as provider => {
      let (cmd, next) = self.enqueue_focused_settings(
        dispatch,
        api_key_settings_patch(
          provider,
          api_key,
          api_url?=if provider.is_custom_endpoint() {
            endpoint.config(provider).api_url
          } else {
            None
          },
        ),
        endpoint={
          ..endpoint,
          providers: endpoint.providers.insert(provider, {
            ..endpoint.config(provider),
            has_api_key: true,
          }),
        },
      )
      (cmd, if settle_setup { next.settle_api_setup() } else { next })
    }
  }
}

///|
fn settings_patch(
  provider? : String,
  providers? : Map[String, @protocol.ProviderPatch],
  followup_behavior? : String,
  prompt_source? : String,
  custom_prompt? : String,
  models? : Array[@protocol.CustomModel],
) -> @protocol.SettingsSetPayload {
  {
    expected_revision: None,
    provider,
    providers,
    followup_behavior,
    prompt_source,
    custom_prompt,
    models,
  }
}

///|
fn provider_settings_patch(
  provider : ApiProvider,
) -> @protocol.SettingsSetPayload {
  settings_patch(provider=provider.wire())
}

///|
/// The URL is sent verbatim (not omitted when blank): a present-but-empty
/// field is the wire's "clear the stored value".
fn api_url_settings_patch(
  provider : ApiProvider,
  url : String,
) -> @protocol.SettingsSetPayload {
  settings_patch(
    providers=Map([(provider.wire(), { api_url: Some(url), api_key: None, })]),
  )
}

///|
fn api_key_settings_patch(
  provider : ApiProvider,
  key : String,
  api_url? : String,
) -> @protocol.SettingsSetPayload {
  settings_patch(
    providers=Map([(provider.wire(), { api_url, api_key: Some(key), })]),
  )
}

///|
test "MoonBit 365 proxy provider parses and projects account readiness" {
  assert_true(ApiProvider::parse("moonbit365") is MoonBit365)
  assert_eq(MoonBit365.wire(), "moonbit365")
  let status = HostSettings::from_status({
    revision: 1,
    provider: "moonbit365",
    providers: {
      "moonbit365": {
        api_url: Some("https://moonbit365.com/v1/deepseek/chat/completions"),
        has_api_key: true,
      },
    },
    models: [],
    followup_behavior: "steer",
    prompt_source: "builtin_moonbit_guide",
    custom_prompt: "",
  })
  assert_true(status.endpoint.provider is MoonBit365)
  assert_true(status.endpoint.key_saved())
  assert_eq(
    status.endpoint.config(MoonBit365).api_url,
    Some("https://moonbit365.com/v1/deepseek/chat/completions"),
  )
}

///|
test "OpenRouter has independent settings" {
  json_inspect(provider_settings_patch(OpenRouter).to_json(), content={
    "provider": "openrouter",
  })
  json_inspect(api_key_settings_patch(OpenRouter, "sk-openrouter").to_json(), content={
    "providers": { "openrouter": { "api_key": "sk-openrouter" } },
  })
  json_inspect(provider_settings_patch(Custom).to_json(), content={
    "provider": "custom",
  })
}

///|
fn followup_behavior_patch(
  behavior : FollowupBehavior,
) -> @protocol.SettingsSetPayload {
  settings_patch(followup_behavior=behavior.wire())
}

///|
/// Follow-ups once a status is `channel`'s mirror: for the focused host,
/// refresh the balance or quota query. Native `<dialog>` state for the
/// API-setup modal is reconciled from `Model::api_setup` in `sync_native_dialogs`.
fn Model::settled(
  self : Model,
  dispatch : @cmd.Emit[Msg],
  channel : @interop.ChannelId,
) -> (@cmd.Cmd, Model) {
  if channel == self.focused {
    self.refresh_api_balance(dispatch, force=false)
  } else {
    (@cmd.none, self)
  }
}
