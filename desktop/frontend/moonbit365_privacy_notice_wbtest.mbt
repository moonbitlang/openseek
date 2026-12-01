///|
fn moonbit365_host_settings(signed_in~ : Bool) -> HostSettings {
  HostSettings::from_status({
    revision: 2,
    provider: "moonbit365",
    providers: Map([
      (
        "moonbit365",
        {
          api_url: if signed_in {
            Some(
              "https://seekmoon.moonbitlang.com/v1/deepseek/chat/completions",
            )
          } else {
            None
          },
          has_api_key: signed_in,
        },
      ),
      ("deepseek", { api_url: None, has_api_key: true, }),
    ]),
    models: [],
    followup_behavior: "steer",
    prompt_source: "builtin_moonbit_guide",
    custom_prompt: "",
  })
}

///|
fn has_moonbit365_privacy_notice(model : Model) -> Bool {
  model.composer_input().presentation.context.any(component => {
    component is @composer.MoonBit365PrivacyNotice
  })
}

///|
test "MoonBit 365 composer privacy notice waits for storage load and gates on ready MoonBit365 provider" {
  let dispatch = test_dispatch()
  let (_, moonbit_ready) = update_dev(
    dispatch,
    HostSettingsLoaded(
      moonbit365_host_settings(signed_in=true),
      connection_generation=None,
    ),
    test_model(),
  )
  // Stays hidden while localStorage has not yet reported prior dismissal.
  assert_false(has_moonbit365_privacy_notice(moonbit_ready))
  // Showing once storage reports not dismissed.
  let (_, shown) = update(
    dispatch,
    MoonBit365PrivacyNoticeLoaded(false),
    moonbit_ready,
  )
  assert_true(has_moonbit365_privacy_notice(shown))
  // Hidden when MoonBit 365 is not signed in (ApiSetupNotice owns that state).
  let (_, signed_out) = update_dev(
    dispatch,
    HostSettingsLoaded(
      moonbit365_host_settings(signed_in=false),
      connection_generation=None,
    ),
    shown,
  )
  assert_false(has_moonbit365_privacy_notice(signed_out))
  // Hidden on BYOK providers.
  let byok = shown.with_host_endpoint(
    provider=Deepseek,
    deepseek_key_saved=true,
  )
  assert_false(has_moonbit365_privacy_notice(byok))
  // Previously dismissed notice stays hidden.
  let (_, already_dismissed) = update(
    dispatch,
    MoonBit365PrivacyNoticeLoaded(true),
    moonbit_ready,
  )
  assert_false(has_moonbit365_privacy_notice(already_dismissed))
}

///|
test "MoonBit 365 privacy notice opens Engine settings without dismissing and dismisses idempotently" {
  let dispatch = test_dispatch()
  let (_, ready) = update_dev(
    dispatch,
    HostSettingsLoaded(
      moonbit365_host_settings(signed_in=true),
      connection_generation=None,
    ),
    test_model(),
  )
  let (_, shown) = update(dispatch, MoonBit365PrivacyNoticeLoaded(false), ready)
  let identity = shown.composer_input().identity
  // "Switch provider" opens Settings -> Engine without dismissing the notice.
  let (_, opened_settings) = update(
    dispatch,
    ComposerAction(@composer.MoonBit365PrivacySettingsRequested(identity~)),
    shown,
  )
  assert_true(opened_settings.management_dialog == Some(Settings(Engine)))
  assert_true(has_moonbit365_privacy_notice(opened_settings))
  // "Got it" dismisses the notice and stays dismissed idempotently.
  let (_, dismissed) = update(
    dispatch,
    ComposerAction(@composer.MoonBit365PrivacyDismissed(identity~)),
    shown,
  )
  assert_false(has_moonbit365_privacy_notice(dismissed))
  let (_, dismissed_again) = update(
    dispatch,
    ComposerAction(@composer.MoonBit365PrivacyDismissed(identity~)),
    dismissed,
  )
  assert_false(has_moonbit365_privacy_notice(dismissed_again))
  // A late storage load cannot re-open a notice the user already dismissed.
  let (_, after_late_load) = update(
    dispatch,
    MoonBit365PrivacyNoticeLoaded(false),
    dismissed,
  )
  assert_false(has_moonbit365_privacy_notice(after_late_load))
}

///|
test "MoonBit 365 privacy copy is populated across all built-in locales" {
  let locales : Array[@i18n.Locale] = [
    English,
    Spanish,
    SimplifiedChinese,
    TraditionalChinese,
    Japanese,
  ]
  for locale in locales {
    assert_false(
      @settings.text(locale, MoonBit365ProviderDescription).is_blank(),
    )
    assert_false(@settings.text(locale, MoonBit365Hint).is_blank())
    assert_false(
      @settings.text(locale, ContentImprovementDescription).is_blank(),
    )
    assert_true(
      @settings.text(locale, MoonBit365ProviderDescription) !=
      @settings.text(locale, OwnProviderDescription),
    )
  }
}
