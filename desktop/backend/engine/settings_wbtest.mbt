///|
async fn with_settings_dir(
  body : async (@pathx.Path, EngineManager) -> Unit,
) -> Unit {
  // The status payload reads the DEEPSEEK/GLM fallbacks from the process
  // environment; hold them steady so the expectations here cannot depend on
  // the developer's shell. Those variables are process-global while async
  // tests run concurrently, so the package's ambient-environment lock has to
  // cover the whole fixture: unsetting them here is worthless if a sibling
  // test sets its own key while a body is mid-assertion. Callers must
  // therefore not hold the lock themselves — it is not reentrant — and
  // should do their own ambient-environment work inside `body` instead.
  ambient_env_test_lock.acquire()
  defer ambient_env_test_lock.release()
  let previous_key = @sys.get_env_var("DEEPSEEK")
  @sys.unset_env_var("DEEPSEEK")
  let previous_glm_key = @sys.get_env_var("GLM")
  @sys.unset_env_var("GLM")
  defer (if previous_glm_key is Some(value) { @sys.set_env_var("GLM", value) })
  defer (if previous_key is Some(value) { @sys.set_env_var("DEEPSEEK", value) })
  let dir : @pathx.Path = Path(@fs.tmpdir(prefix="openseek-settings-"))
  defer (@fs.remove(dir.to_string(), recursive=true) catch { _ => () })
  let workspaces = @workspaces.Registry(home=dir)
  body(dir, new_engine_manager("openseek", runtime_dir=dir, workspaces~))
}

///|
async test "host prompt settings preserve literal text and publish only committed changes" {
  with_settings_dir((dir, manager) => {
    let empty : SettingsPatch = { provider: None, providers: None, }
    let committed : Array[Int32] = []
    let custom = "  Host instructions\n中文\n"
    let saved = update_settings(manager, empty, custom_prompt=custom, on_committed=status => {
      committed.push(status.revision)
    })
    assert_eq(saved.custom_prompt, custom)
    assert_eq(@fsx.read_text(custom_prompt_path(manager.workspaces)), custom)
    assert_false(@fsx.exists(settings_file(dir)))
    for source in ["custom", "builtin_moonbit_guide", "custom"] {
      let selected = update_settings(manager, empty, prompt_source=source)
      assert_eq(selected.prompt_source, source)
      assert_eq(selected.custom_prompt, custom)
    }
    let another = new_engine_manager(
      "openseek",
      runtime_dir=dir,
      workspaces=manager.workspaces,
    )
    assert_eq(settings_status(another).custom_prompt, custom)
    assert_eq(settings_status(another).prompt_source, "custom")
    assert_eq(
      update_settings(manager, empty, custom_prompt="").custom_prompt,
      "",
    )
    let revision = manager.settings_revision
    let rejected = try {
      ignore(
        update_settings(
          manager,
          empty,
          custom_prompt="not committed",
          prompt_source="custom",
        ),
      )
      false
    } catch {
      _ => true
    }
    assert_true(rejected)
    assert_eq(manager.settings_revision, revision)
    assert_eq(@fsx.read_text(custom_prompt_path(manager.workspaces)), "")
    @fs.remove(custom_prompt_path(manager.workspaces).to_string())
    @fs.mkdir(custom_prompt_path(manager.workspaces).to_string())
    let failed = try {
      ignore(
        update_settings(
          manager,
          empty,
          custom_prompt="cannot replace directory",
          on_committed=status => committed.push(status.revision),
        ),
      )
      false
    } catch {
      _ => true
    }
    assert_true(failed)
    assert_eq(committed, [saved.revision])
    assert_eq(manager.settings_revision, revision)
    // Existing-session run settings do not depend on reading global prompt text.
    let settings = manager.settings_snapshot()
    assert_true(settings.provider is Deepseek)
  })
}

///|
async test "missing settings read as the BYOK defaults" {
  with_settings_dir((_dir, manager) => {
    let settings = load_engine_settings(manager.runtime_dir)
    assert_true(settings.provider is Deepseek)
    assert_true(settings.provider_config(Deepseek).api_key is None)
    json_inspect(settings_status(manager), content={
      "revision": 0,
      "provider": "deepseek",
      "providers": {
        "deepseek": { "has_api_key": false },
        "moonbit365": { "has_api_key": false },
        "openai_oauth": { "has_api_key": false },
        "glm": { "has_api_key": false },
        "openrouter": { "has_api_key": false },
        "custom": { "has_api_key": false },
      },
      "followup_behavior": "steer",
      "prompt_source": "builtin_moonbit_guide",
      "custom_prompt": "",
    })
  })
}

///|
async test "the DEEPSEEK env fallback reads as a usable key" {
  with_settings_dir((_dir, manager) => {
    // The engine resolves DEEPSEEK when no key is stored; the status must
    // agree, or the frontend blocks Send on an endpoint that runs fine.
    @sys.set_env_var("DEEPSEEK", "sk-env")
    defer @sys.unset_env_var("DEEPSEEK")
    json_inspect(settings_status(manager), content={
      "revision": 0,
      "provider": "deepseek",
      "providers": {
        "deepseek": { "has_api_key": true },
        "moonbit365": { "has_api_key": false },
        "openai_oauth": { "has_api_key": false },
        "glm": { "has_api_key": false },
        "openrouter": { "has_api_key": false },
        "custom": { "has_api_key": false },
      },
      "followup_behavior": "steer",
      "prompt_source": "builtin_moonbit_guide",
      "custom_prompt": "",
    })
  })
}

///|
async test "a saved key round-trips as presence, never as text" {
  with_settings_dir((dir, manager) => {
    let status = update_settings(manager, {
      provider: Some("deepseek"),
      providers: Some({
        "deepseek": { api_url: None, api_key: Some("  sk-secret  "), },
      }),
    })
    json_inspect(status, content={
      "revision": 1,
      "provider": "deepseek",
      "providers": {
        "deepseek": { "has_api_key": true },
        "moonbit365": { "has_api_key": false },
        "openai_oauth": { "has_api_key": false },
        "glm": { "has_api_key": false },
        "openrouter": { "has_api_key": false },
        "custom": { "has_api_key": false },
      },
      "followup_behavior": "steer",
      "prompt_source": "builtin_moonbit_guide",
      "custom_prompt": "",
    })
    // The status never carries the key; the file carries it trimmed.
    assert_false(status.to_json().stringify().contains("sk-secret"))
    let text = @fsx.read_text(settings_file(dir))
    assert_true(text.contains("\"sk-secret\""))
    let reloaded = load_engine_settings(manager.runtime_dir)
    assert_true(reloaded.provider_config(Deepseek).api_key is Some("sk-secret"))
    assert_true(reloaded.provider is Deepseek)
  })
}

///|
async test "a flat pre-v3 file keeps its keys under providers" {
  with_settings_dir((dir, manager) => {
    @fsx.write_text(
      settings_file(dir),
      "{\"version\": 2, \"provider\": \"custom\", \"deepseek_api_key\": \"sk-deep\", \"custom_api_url\": \"\{OpenRouterChatCompletionsUrl}\", \"custom_api_key\": \"sk-or\"}",
    )
    let settings = load_engine_settings(manager.runtime_dir)
    assert_true(settings.provider is OpenRouter)
    assert_true(settings.provider_config(Deepseek).api_key is Some("sk-deep"))
    assert_true(settings.provider_config(OpenRouter).api_key is Some("sk-or"))
    assert_true(settings.provider_config(Custom).api_url is None)
  })
}

///|
async test "a present-but-blank field clears the stored value" {
  with_settings_dir((_dir, manager) => {
    let _ = update_settings(manager, {
      provider: Some("custom"),
      providers: Some({
        "custom": {
          api_url: Some("https://proxy.example/chat/completions"),
          api_key: Some("sk-custom"),
        },
      }),
    })
    let status = update_settings(manager, {
      provider: None,
      providers: Some({ "custom": { api_url: Some("   "), api_key: Some(""), } }),
    })
    json_inspect(status, content={
      "revision": 2,
      "provider": "custom",
      "providers": {
        "deepseek": { "has_api_key": false },
        "moonbit365": { "has_api_key": false },
        "openai_oauth": { "has_api_key": false },
        "glm": { "has_api_key": false },
        "openrouter": { "has_api_key": false },
        "custom": { "has_api_key": false },
      },
      "followup_behavior": "steer",
      "prompt_source": "builtin_moonbit_guide",
      "custom_prompt": "",
    })
  })
}

///|
async test "concurrent disjoint settings patches merge and publish in revision order" {
  with_settings_dir((dir, manager) => {
    let committed : Array[Int32] = []
    let ready : @async.Queue[Unit] = Queue(kind=Blocking(2))
    // Queue both callers behind the manager lock so the test exercises the
    // same contended path as two remote clients instead of relying on I/O
    // scheduling to happen to overlap them.
    manager.settings_lock.acquire()
    @async.with_task_group(group => {
      let endpoint = group.spawn(() => {
        ready.put(())
        update_settings(
          manager,
          {
            provider: Some("deepseek"),
            providers: Some({
              "deepseek": { api_url: None, api_key: Some("sk-concurrent"), },
            }),
          },
          on_committed=status => committed.push(status.revision),
        )
      })
      let custom = group.spawn(() => {
        ready.put(())
        update_settings(
          manager,
          {
            provider: None,
            providers: Some({
              "custom": {
                api_url: Some("https://custom.example/chat"),
                api_key: Some("sk-custom"),
              },
            }),
          },
          on_committed=status => committed.push(status.revision),
        )
      })
      ready.get()
      ready.get()
      manager.settings_lock.release()
      let endpoint_status = endpoint.wait()
      let custom_status = custom.wait()
      let revisions = [endpoint_status.revision, custom_status.revision]
      revisions.sort()
      assert_eq(revisions, [1, 2])
    })
    assert_eq(committed, [1, 2])
    let text = @fsx.read_text(settings_file(dir))
    guard @json.parse(text) is Object(fields) else {
      fail("settings file is not valid JSON")
    }
    assert_true(fields.get("provider") is Some(String("deepseek")))
    let stored = decode_settings(fields)
    assert_true(
      stored.provider_config(Deepseek).api_key is Some("sk-concurrent"),
    )
    assert_true(
      stored.provider_config(Custom).api_url
      is Some("https://custom.example/chat"),
    )
    assert_true(stored.provider_config(Custom).api_key is Some("sk-custom"))
    // Revision is a host-process epoch, not a persistence-format change.
    assert_true(fields.get("revision") is None)
    assert_eq(settings_status(manager).revision, 2)
  })
}

///|
async test "saves preserve fields a newer build added" {
  with_settings_dir((dir, manager) => {
    @fsx.write_text(
      settings_file(dir),
      "{\"version\": 1, \"future_field\": \"kept\", \"provider\": \"deepseek\"}",
    )
    let _ = update_settings(manager, {
      provider: None,
      providers: Some({
        "deepseek": { api_url: None, api_key: Some("sk-new"), },
      }),
    })
    let text = @fsx.read_text(settings_file(dir))
    assert_true(text.contains("\"future_field\""))
    assert_true(text.contains("\"kept\""))
    // The untouched provider survives the patch too.
    let reloaded = load_engine_settings(manager.runtime_dir)
    assert_true(reloaded.provider is Deepseek)
    assert_true(reloaded.provider_config(Deepseek).api_key is Some("sk-new"))
  })
}

///|
async test "a newer-version file is read best-effort but never rewritten" {
  with_settings_dir((dir, manager) => {
    @fsx.write_text(
      settings_file(dir),
      "{\"version\": 99, \"provider\": \"deepseek\", \"providers\": {\"deepseek\": {\"api_key\": \"sk-kept\"}}}",
    )
    // Reads still surface what this build understands.
    let settings = load_engine_settings(manager.runtime_dir)
    assert_true(settings.provider is Deepseek)
    assert_true(settings.provider_config(Deepseek).api_key is Some("sk-kept"))
    // Writes are refused so a downgrade cannot eat the newer schema.
    let refused = try
      update_settings(manager, { provider: Some("deepseek"), providers: None, })
    catch {
      EngineError(message) => message
      _ => ""
    } noraise {
      _ => ""
    }
    assert_true(refused.contains("newer"))
    let text = @fsx.read_text(settings_file(dir))
    assert_true(text.contains("\"version\": 99"))
  })
}

///|
async test "an unknown provider is refused on write, defaulted on read" {
  with_settings_dir((dir, manager) => {
    let refused = try
      update_settings(manager, { provider: Some("acme"), providers: None, })
    catch {
      EngineError(message) => message
      _ => ""
    } noraise {
      _ => ""
    }
    assert_true(refused.contains("unknown API provider"))
    // A corrupted store degrades to the BYOK default.
    @fsx.write_text(settings_file(dir), "{\"provider\": \"acme\"}")
    assert_true(load_engine_settings(manager.runtime_dir).provider is Deepseek)
  })
}

///|
async test "a corrupt file reads as defaults and survives until a save" {
  with_settings_dir((dir, manager) => {
    @fsx.write_text(settings_file(dir), "{ not json")
    let settings = load_engine_settings(manager.runtime_dir)
    assert_true(settings.provider is Deepseek)
    // Nothing rewrote the broken file behind the user's back.
    assert_eq(@fsx.read_text(settings_file(dir)), "{ not json")
  })
}

///|
async test "run config resolves the endpoint from the stored provider" {
  with_settings_dir((dir, manager) => {
    // A run needs a workspace before it can resolve anything else. This test
    // is about the endpoint the stored provider yields, so any attached
    // directory serves.
    let workspace = attach_run_workspace(manager.workspaces, dir)
    let _ = update_settings(manager, {
      provider: Some("deepseek"),
      providers: Some({
        "deepseek": { api_url: None, api_key: Some("sk-stored"), },
      }),
    })
    let config = run_config(manager, {
      system_prompt: None,
      images: [],
      task: "hello",
      submission_id: None,
      model: None,
      thinking: None,
      reasoning_effort: None,
      approval: None,
      max_steps: None,
      session: "s-settings-default",
      workspace,
    })
    // The official endpoint is the engine default: no URL override.
    assert_true(config.api_url is None)
    assert_eq(config.api_key, "sk-stored")
    assert_eq(config.key_env, "DEEPSEEK")
    // The GLM provider resolves its own stored key into the GLM variable and
    // defaults the run to a GLM model, still on the engine's built-in
    // endpoint for it.
    let previous_model = @sys.get_env_var("OPENSEEK_MODEL")
    @sys.unset_env_var("OPENSEEK_MODEL")
    defer (if previous_model is Some(value) {
      @sys.set_env_var("OPENSEEK_MODEL", value)
    })
    let _ = update_settings(manager, {
      provider: Some("glm"),
      providers: Some({ "glm": { api_url: None, api_key: Some("glm-stored"), } }),
    })
    let glm = run_config(manager, {
      system_prompt: None,
      images: [],
      task: "hello",
      submission_id: None,
      model: None,
      thinking: None,
      reasoning_effort: None,
      approval: None,
      max_steps: None,
      session: "s-settings-glm",
      workspace,
    })
    assert_true(glm.api_url is None)
    assert_eq(glm.api_key, "glm-stored")
    assert_eq(glm.key_env, "GLM")
    assert_eq(glm.model, "glm-5.3")
    let _ = update_settings(manager, {
      provider: Some("custom"),
      providers: Some({
        "custom": {
          api_url: Some("https://proxy.example/chat/completions"),
          api_key: None,
        },
      }),
    })
    let custom = run_config(manager, {
      system_prompt: None,
      images: [],
      task: "hello",
      submission_id: None,
      model: None,
      thinking: None,
      reasoning_effort: None,
      approval: None,
      max_steps: None,
      session: "s-settings-custom",
      workspace,
    })
    assert_true(
      custom.api_url is Some("https://proxy.example/chat/completions"),
    )
    // A custom endpoint without a key gets the placeholder, never the
    // stored DeepSeek key.
    assert_eq(custom.api_key, PlaceholderApiKey)
    assert_eq(custom.key_env, "DEEPSEEK")
  })
}

///|
async test "the GLM provider stores its own key and reports presence" {
  with_settings_dir((_dir, manager) => {
    let status = update_settings(manager, {
      provider: Some("glm"),
      providers: Some({
        "glm": { api_url: None, api_key: Some("  glm-secret  "), },
      }),
    })
    json_inspect(status, content={
      "revision": 1,
      "provider": "glm",
      "providers": {
        "deepseek": { "has_api_key": false },
        "moonbit365": { "has_api_key": false },
        "openai_oauth": { "has_api_key": false },
        "glm": { "has_api_key": true },
        "openrouter": { "has_api_key": false },
        "custom": { "has_api_key": false },
      },
      "followup_behavior": "steer",
      "prompt_source": "builtin_moonbit_guide",
      "custom_prompt": "",
    })
    // The status never carries the key; the store carries it trimmed, in its
    // own slot rather than DeepSeek's.
    assert_false(status.to_json().stringify().contains("glm-secret"))
    let reloaded = load_engine_settings(manager.runtime_dir)
    assert_true(reloaded.provider is Glm)
    assert_true(reloaded.provider_config(Glm).api_key is Some("glm-secret"))
    assert_true(reloaded.provider_config(Deepseek).api_key is None)
  })
}

///|
async test "the GLM env fallback reads as a usable key" {
  with_settings_dir((_dir, manager) => {
    // The engine resolves GLM when no key is stored; the status must agree,
    // or the frontend blocks Send on an endpoint that runs fine.
    @sys.set_env_var("GLM", "glm-env")
    defer @sys.unset_env_var("GLM")
    json_inspect(settings_status(manager), content={
      "revision": 0,
      "provider": "deepseek",
      "providers": {
        "deepseek": { "has_api_key": false },
        "moonbit365": { "has_api_key": false },
        "openai_oauth": { "has_api_key": false },
        "glm": { "has_api_key": true },
        "openrouter": { "has_api_key": false },
        "custom": { "has_api_key": false },
      },
      "followup_behavior": "steer",
      "prompt_source": "builtin_moonbit_guide",
      "custom_prompt": "",
    })
  })
}

///|
async test "MoonBit 365 proxy resolves account session and rejects manual keys" {
  with_settings_dir((dir, base_manager) => {
    let session : Ref[ProxyAccount?] = Ref(None)
    let manager = new_engine_manager(
      "openseek",
      runtime_dir=dir,
      workspaces=base_manager.workspaces,
      account_session=() => session.val,
    )
    let signed_out = update_settings(manager, {
      provider: Some("moonbit365"),
      providers: None,
    })
    assert_eq(signed_out.provider, "moonbit365")
    assert_eq(
      signed_out.providers.get("moonbit365").map(p => p.has_api_key),
      Some(false),
    )
    let rejected_key = try {
      ignore(
        update_settings(manager, {
          provider: None,
          providers: Some({
            "moonbit365": { api_url: None, api_key: Some("sk-nope"), },
          }),
        }),
      )
      false
    } catch {
      EngineError(_) => true
      _ => false
    }
    assert_true(rejected_key)
    let missing_signin = try {
      ignore(
        resolved_endpoint(
          load_engine_settings(manager.runtime_dir),
          account_session=manager.account_session,
        ),
      )
      false
    } catch {
      EngineError(msg) => msg.contains("Sign in")
      _ => false
    }
    assert_true(missing_signin)
    session.val = Some({
      server_url: "https://moonbit365.com/",
      token: "ts_session_tok",
    })
    let signed_in = settings_status(manager)
    assert_eq(
      signed_in.providers.get("moonbit365").map(p => p.has_api_key),
      Some(true),
    )
    assert_eq(
      signed_in.providers.get("moonbit365").bind(p => p.api_url),
      Some("https://moonbit365.com/v1/deepseek/chat/completions"),
    )
    let endpoint = resolved_endpoint(
      load_engine_settings(manager.runtime_dir),
      account_session=manager.account_session,
    )
    assert_eq(endpoint.api_key, "ts_session_tok")
    assert_eq(
      endpoint.api_url,
      Some("https://moonbit365.com/v1/deepseek/chat/completions"),
    )
    assert_eq(
      endpoint.web_search_url,
      Some("https://moonbit365.com/v1/deepseek/tools/search"),
    )
    let workspace = attach_run_workspace(manager.workspaces, dir)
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
      session: "s-moonbit365-flash",
      workspace,
    })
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
      session: "s-moonbit365-pro",
      workspace,
    })
    assert_false(pro_run.supports_images())
  })
}

///|
async test "a custom provider without a URL refuses to start" {
  with_settings_dir((_dir, manager) => {
    let _ = update_settings(manager, {
      provider: Some("custom"),
      providers: None,
    })
    let refused = try
      run_config(manager, {
        system_prompt: None,
        images: [],
        task: "hello",
        submission_id: None,
        model: None,
        thinking: None,
        reasoning_effort: None,
        approval: None,
        max_steps: None,
        session: "s-settings-missing-url",
        workspace: "/workspace",
      })
    catch {
      EngineError(message) => message
      _ => ""
    } noraise {
      _ => ""
    }
    assert_true(refused.contains("custom endpoint URL is required"))
  })
}

///|
async test "pattern repair uses provider credentials and leaves run options to argv" {
  with_settings_dir((_dir, manager) => {
    let _ = update_settings(manager, {
      provider: Some("custom"),
      providers: Some({
        "custom": {
          api_url: Some("https://proxy.example/chat/completions"),
          api_key: Some("repair-key"),
        },
      }),
    })
    let previous = [
      "OPENSEEK_MODEL",
      "OPENSEEK_THINKING",
      "OPENSEEK_REASONING_EFFORT",
      "OPENSEEK_MAX_STEPS",
      "OPENSEEK_CONTEXT_WINDOW",
      @deepseek.CustomApiKeyEnv,
    ].map(name => (name, @sys.get_env_var(name)))
    defer (for (name, value) in previous {
      match value {
        Some(value) => @sys.set_env_var(name, value)
        None => @sys.unset_env_var(name)
      }
    })
    @sys.set_env_var("OPENSEEK_MODEL", "deepseek-v4-pro")
    @sys.set_env_var("OPENSEEK_THINKING", "no")
    @sys.set_env_var("OPENSEEK_REASONING_EFFORT", "ultra")
    @sys.set_env_var("OPENSEEK_MAX_STEPS", "4")
    @sys.set_env_var("OPENSEEK_CONTEXT_WINDOW", "4096")
    @sys.set_env_var(@deepseek.CustomApiKeyEnv, "ambient-custom-key")
    let env = pattern_repair_environment(manager, model="glm-5.3")
    match env {
      Ready(env) => {
        assert_eq(env.get("GLM"), Some("repair-key"))
        assert_eq(env.get(@deepseek.CustomApiKeyEnv), None)
        assert_eq(
          env.get("OPENSEEK_API_URL"),
          Some("https://proxy.example/chat/completions"),
        )
        assert_eq(env.get("OPENSEEK_MODEL"), None)
        assert_eq(env.get("OPENSEEK_THINKING"), None)
        assert_eq(env.get("OPENSEEK_REASONING_EFFORT"), None)
        assert_eq(env.get("OPENSEEK_MAX_STEPS"), None)
        // A built-in model keeps the engine's table: a window the parent
        // shell exported must not leak into its run.
        assert_eq(env.get("OPENSEEK_CONTEXT_WINDOW"), None)
      }
      _ => ()
    }
  })
}

///|
/// A user entry's own window reaches the child a short-lived host operation
/// spawns, so a repair run plans against the same window as the run that asked
/// for it — not the engine's fallback for a model it does not ship.
async test "pattern repair carries a user entry's context window" {
  with_settings_dir((_dir, manager) => {
    let _ = update_settings(
      manager,
      {
        provider: Some("custom"),
        providers: Some({
          "custom": {
            api_url: Some("https://proxy.example/chat/completions"),
            api_key: Some("repair-key"),
          },
        }),
      },
      models=[
        { id: "gemini-4-hydrogen", label: None, context_window: 131_072, },
      ],
    )
    let env = pattern_repair_environment(manager, model="gemini-4-hydrogen")
    match env {
      Ready(env) => {
        assert_eq(env.get("OPENSEEK_CONTEXT_WINDOW"), Some("131072"))
        assert_eq(env.get(@deepseek.CustomApiKeyEnv), Some("repair-key"))
      }
      _ => fail("expected a ready pattern-repair environment")
    }
  })
}

///|
async test "update_settings rejects stale expected_revision without writing" {
  with_settings_dir((_dir, manager) => {
    let first = update_settings(
      manager,
      {
        provider: Some("custom"),
        providers: Some({
          "custom": {
            api_url: Some("https://a.example/v1"),
            api_key: Some("sk-a"),
          },
        }),
      },
      expected_revision=0,
    )
    assert_eq(first.revision, 1)
    let conflict = try {
      ignore(
        update_settings(
          manager,
          {
            provider: None,
            providers: Some({
              "custom": { api_url: None, api_key: Some("sk-stale"), },
            }),
          },
          expected_revision=0,
        ),
      )
      None
    } catch {
      EngineError(message) => Some(message)
      error => raise error
    }
    assert_true(conflict is Some(_))
    assert_eq(settings_status(manager).revision, 1)
    assert_eq(
      load_engine_settings(manager.runtime_dir).provider_config(Custom).api_key,
      Some("sk-a"),
    )
    let second = update_settings(
      manager,
      {
        provider: None,
        providers: Some({ "custom": { api_url: None, api_key: Some("sk-b"), } }),
      },
      expected_revision=1,
    )
    assert_eq(second.revision, 2)
    assert_eq(
      load_engine_settings(manager.runtime_dir).provider_config(Custom).api_key,
      Some("sk-b"),
    )
  })
}
