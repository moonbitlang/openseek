///|
pub async fn send_cloud_model_request(
  manager : EngineManager,
  payload : @protocol.CloudModelRequest,
  token : String,
) -> @protocol.CloudModelReply {
  let body = match cloud_model_body(manager.settings_snapshot(), payload) {
    Ok(body) => body
    Err(reply) => return reply
  }
  let origin = if payload.domestic {
    "https://cloud.moonbit365.cn"
  } else {
    @protocol.CloudOrigin
  }
  let suffix = if payload.repair {
    "files/search/semantic/repair"
  } else {
    "commands?session_questions=true"
  }
  let (response, data) = @http.post_json(
    "\{origin}/v1/sessions/\{@uri.encode_component(payload.session)}/\{suffix}",
    body,
    headers={ "Authorization": "Bearer " + token },
  )
  { status: response.code, body: data.text(), }
}

///|
async fn cloud_model_body(
  settings : EngineSettings,
  payload : @protocol.CloudModelRequest,
) -> Result[Json, @protocol.CloudModelReply] {
  if settings.provider.wire() != payload.provider {
    return Err({
      status: 409,
      body: "Model provider settings changed. Send again.",
    })
  }
  if settings.provider is OpenAIOAuth {
    return Err({
      status: 400,
      body: "Cloud sessions do not support ChatGPT OAuth.",
    })
  }
  guard !payload.model.is_blank() else {
    return Err({ status: 400, body: "Choose a model in Settings.", })
  }
  let route : Map[String, Json] = {
    "provider": Json(settings.provider.wire()),
    "model": Json(payload.model),
  }
  guard payload.body is Object(fields) else {
    return Err({ status: 400, body: "Invalid Cloud request.", })
  }
  let body = fields.copy()
  if !(settings.provider is MoonBit365) {
    let endpoint = resolved_endpoint(settings) catch {
      EngineError(message) => return Err({ status: 400, body: message, })
      error => raise error
    }
    body["api_key"] = Json(endpoint.api_key)
    if settings.provider is Custom && endpoint.api_url is Some(url) {
      route["api_url"] = Json(url)
    }
  }
  body["model_route"] = Json(route)
  Ok(Json(body))
}

///|
async test "Cloud builds the relay and BYOK request from the selected device settings" {
  with_settings_dir((_dir, manager) => {
    let payload : @protocol.CloudModelRequest = {
      account: "account",
      session: "session",
      provider: "moonbit365",
      model: "deepseek-flash",
      domestic: false,
      repair: false,
      body: { "command": { "command": "prompt", "content": "hello" } },
    }
    let _ = update_settings(manager, {
      provider: Some("moonbit365"),
      providers: None,
    })
    guard cloud_model_body(manager.settings_snapshot(), payload)
      is Ok(Object(relay)) else {
      fail("expected a relay request")
    }
    assert_eq(relay.get("api_key"), None)
    assert_eq(relay["model_route"], {
      "provider": "moonbit365",
      "model": "deepseek-flash",
    })
    let _ = update_settings(manager, {
      provider: Some("custom"),
      providers: Some({
        "custom": {
          api_url: Some("https://model.example/v1/chat/completions"),
          api_key: Some("custom-key"),
        },
      }),
    })
    let settings = manager.settings_snapshot()
    assert_true(cloud_model_body(settings, payload) is Err({ status: 409, .. }))
    guard cloud_model_body(settings, {
        ..payload,
        provider: "custom",
        model: "custom-model",
      })
      is Ok(Object(custom)) else {
      fail("expected a custom request")
    }
    assert_eq(custom.get("api_key"), Some(Json("custom-key")))
    assert_eq(custom["model_route"], {
      "provider": "custom",
      "model": "custom-model",
      "api_url": "https://model.example/v1/chat/completions",
    })
  })
}
