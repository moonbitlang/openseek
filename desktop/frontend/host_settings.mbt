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
  for provider in [Deepseek, MoonBit365, OpenAIOAuth, Glm, OpenRouter, Custom] {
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
fn HostEndpoint::key_saved(self : HostEndpoint) -> Bool {
  self.config(self.provider).has_api_key
}

///|
/// A connection's mirror before its first authoritative status.
fn HostSettingsMirror::loading() -> HostSettingsMirror {
  { current: None, saves: 0, deferred: None, error: None, }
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
/// One optimistic write: the edited endpoint shows at once and the write is
/// counted until its reply settles. Nothing changes before the first
/// snapshot.
fn HostSettingsMirror::edit(
  self : HostSettingsMirror,
  endpoint : HostEndpoint,
) -> HostSettingsMirror {
  guard self.current is Some(current) else { return self }
  { ..self.write_sent(), current: Some({ ..current, endpoint, }), }
}

///|
/// One write went out; its reply settles it.
fn HostSettingsMirror::write_sent(
  self : HostSettingsMirror,
) -> HostSettingsMirror {
  { ..self, saves: self.saves + 1, }
}

///|
/// The revision this client expects the host to hold before its next
/// `settings.set` applies, accounting for confirmed deferred snapshots and
/// writes already queued in order.
fn HostSettingsMirror::next_expected_revision(
  self : HostSettingsMirror,
) -> Int32? {
  guard self.current is Some(current) else { return None }
  let base = match self.deferred {
    Some(deferred) if deferred.revision > current.revision => deferred.revision
    _ => current.revision
  }
  Some(base + self.saves)
}

///|
/// One write's reply arrived, successful or not.
fn HostSettingsMirror::write_settled(
  self : HostSettingsMirror,
) -> HostSettingsMirror {
  { ..self, saves: if self.saves > 0 { self.saves - 1 } else { 0 }, }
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
fn patch_api_key(
  patch : @protocol.SettingsSetPayload,
) -> (ApiProvider, String)? {
  guard patch.providers is Some(providers) else { return None }
  for name, edit in providers {
    if edit.api_key is Some(key) && !key.is_blank() {
      return Some((ApiProvider::parse(name), key))
    }
  }
  None
}

///|
/// Push one settings patch to the host. The reply carries the post-write
/// state (`HostSettingsApplied` reconciles the mirror once no more writes
/// are in flight); a failure surfaces as a toast and leaves the host store
/// unchanged.
fn push_host_settings(
  dispatch : @cmd.Emit[Msg],
  channel : @interop.ChannelId,
  patch : @protocol.SettingsSetPayload,
  connection_generation : Int32,
  expected_revision? : Int32,
  key_generation~ : Int32 = 0,
) -> @cmd.Cmd {
  let dispatch = dispatch.map((msg : DeviceMsg) => FromDevice(channel, msg))
  let patch = { ..patch, expected_revision, }
  let restored_api_key = patch_api_key(patch).map(pair => {
    (pair.0, pair.1, key_generation)
  })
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
                restored_api_key~,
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
fn Model::push_focused_settings(
  self : Model,
  dispatch : @cmd.Emit[Msg],
  patch : @protocol.SettingsSetPayload,
  key_generation~ : Int32 = 0,
) -> @cmd.Cmd {
  push_host_settings(
    dispatch,
    self.focused,
    patch,
    self.focused_connection_generation(),
    expected_revision?=self.host_settings_expected_revision(),
    key_generation~,
  )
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
  let api_key = self.setup_api_key.trim().to_owned()
  if api_key.is_empty() {
    return (@cmd.none, self)
  }
  match endpoint.provider {
    MoonBit365 | OpenAIOAuth => (@cmd.none, self)
    Deepseek | Glm | OpenRouter | Custom as provider => {
      let next = self
        .edit_host_endpoint({
          ..endpoint,
          providers: endpoint.providers.insert(provider, {
            ..endpoint.config(provider),
            has_api_key: true,
          }),
        })
        .with_setup_api_key("")
      let next = if settle_setup { next.settle_api_setup() } else { next }
      (
        self.push_focused_settings(
          dispatch,
          api_key_settings_patch(provider, api_key),
          key_generation=next.setup_api_key_generation,
        ),
        next,
      )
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
fn custom_url_settings_patch(url : String) -> @protocol.SettingsSetPayload {
  settings_patch(providers={ "custom": { api_url: Some(url), api_key: None, } })
}

///|
fn api_key_settings_patch(
  provider : ApiProvider,
  key : String,
) -> @protocol.SettingsSetPayload {
  settings_patch(
    providers=Map([(provider.wire(), { api_url: None, api_key: Some(key), })]),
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
