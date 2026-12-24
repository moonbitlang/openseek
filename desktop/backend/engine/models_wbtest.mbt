///|
test "custom models decode tolerantly with defaults and deduplication" {
  let raw : Map[String, Json] = {
    "models": [
      { "id": "" },
      { "id": "  gemini-4-carbon  ", "label": "  Gemini 4 Carbon  " },
      { "id": "gemini-4-carbon", "context_window": 32_768 },
      { "id": "o3-mini", "context_window": 131_072 },
      "not an entry",
    ],
  }
  assert_eq(decode_custom_models(raw), [
    {
      id: "gemini-4-carbon",
      label: Some("Gemini 4 Carbon"),
      context_window: @protocol.DefaultCustomModelContextWindow,
    },
    { id: "o3-mini", label: None, context_window: 131_072, },
  ])
}

///|
test "custom model normalization enforces bounds, duplicates, and cap" {
  let err_of = (models : Array[@protocol.CustomModel]) => {
    let _ = normalize_custom_models(models) catch {
      EngineError(message) => return Some(message)
    }
    None
  }
  let valid : @protocol.CustomModel = {
    id: "gemini-4-hydrogen",
    label: None,
    context_window: @protocol.DefaultCustomModelContextWindow,
  }
  assert_true(err_of([{ ..valid, id: "   ", }]) is Some(_))
  assert_true(
    err_of([
      { ..valid, context_window: @protocol.MinCustomModelContextWindow - 1, },
    ])
    is Some(_),
  )
  assert_true(
    err_of([
      { ..valid, context_window: @protocol.MaxCustomModelContextWindow + 1, },
    ])
    is Some(_),
  )
  assert_true(
    err_of([
      { ..valid, id: "deepseek-flash", },
      { ..valid, id: "deepseek-v4-flash", },
    ])
    is Some(_),
  )
  let overflow : Array[@protocol.CustomModel] = [
    for i in 0..<=@protocol.MaxCustomModels => { ..valid, id: "m-\{i}", }
  ]
  assert_true(err_of(overflow) is Some(_))
}

///|
async test "saved custom models persist and route runs through the custom endpoint" {
  with_settings_dir((dir, manager) => {
    let workspace = attach_run_workspace(manager.workspaces, dir)
    let saved = update_settings(
      manager,
      {
        provider: Some("custom"),
        providers: Some({
          "deepseek": { api_url: None, api_key: Some("sk-official"), },
          "custom": {
            api_url: Some("https://gateway.example/v1"),
            api_key: Some("sk-slot"),
          },
        }),
      },
      models=[
        {
          id: "gemini-4-carbon",
          label: Some("Gemini 4 Carbon"),
          context_window: 131_072,
        },
        {
          id: "deepseek-flash",
          label: Some("Custom DS Flash"),
          context_window: 262_144,
        },
        { id: "deepseek-v4-pro", label: None, context_window: 131_072, },
      ],
    )
    assert_eq(saved.models.map(model => model.id), [
      "gemini-4-carbon", "deepseek-flash", "deepseek-v4-pro",
    ])
    assert_eq(settings_status(manager).models, saved.models)

    let custom_run = run_config(manager, {
      system_prompt: None,
      images: [],
      task: "hello",
      submission_id: None,
      model: Some("gemini-4-carbon"),
      thinking: None,
      reasoning_effort: None,
      approval: None,
      max_steps: None,
      session: "s-custom",
      workspace,
    })
    assert_eq(custom_run.api_key, "sk-slot")
    assert_eq(
      custom_run.api_url,
      Some("https://gateway.example/v1/chat/completions"),
    )
    assert_eq(custom_run.key_env, @deepseek.CustomApiKeyEnv)
    assert_eq(custom_run.context_window, Some(131_072))
    assert_true(custom_run.supports_images())

    // Built-in ids saved under Custom keep their built-in key env and image rules.
    let flash_run = run_config(manager, {
      system_prompt: None,
      images: [],
      task: "hello",
      submission_id: None,
      model: Some("deepseek-flash"),
      thinking: None,
      reasoning_effort: None,
      approval: None,
      max_steps: None,
      session: "s-custom-flash",
      workspace,
    })
    assert_eq(flash_run.key_env, "DEEPSEEK")
    assert_eq(flash_run.context_window, Some(262_144))
    assert_true(flash_run.supports_images())

    let pro_run = run_config(manager, {
      system_prompt: None,
      images: [],
      task: "hello",
      submission_id: None,
      model: Some("deepseek-v4-pro"),
      thinking: None,
      reasoning_effort: None,
      approval: None,
      max_steps: None,
      session: "s-custom-pro",
      workspace,
    })
    assert_eq(pro_run.key_env, "DEEPSEEK")
    assert_false(pro_run.supports_images())

    // Switching back to DeepSeek official ignores custom model windows.
    let _ = update_settings(manager, {
      provider: Some("deepseek"),
      providers: None,
    })
    let official_run = run_config(manager, {
      system_prompt: None,
      images: [],
      task: "hello",
      submission_id: None,
      model: Some("deepseek-flash"),
      thinking: None,
      reasoning_effort: None,
      approval: None,
      max_steps: None,
      session: "s-official",
      workspace,
    })
    assert_eq(official_run.api_key, "sk-official")
    assert_true(official_run.api_url is None)
    assert_true(official_run.context_window is None)

    // Clearing the list removes `models` from settings.
    let cleared = update_settings(
      manager,
      { provider: None, providers: None, },
      models=[],
    )
    assert_true(cleared.models.is_empty())
  })
}
