///|
fn mobile_location_bridge() -> @js.Value? {
  guard @interop.js_prop(@js.globalThis, "__openseekMobileLocation")
    is Some(bridge) &&
    @interop.js_prop(bridge, "getCurrent") is Some(_) else {
    return None
  }
  Some(bridge)
}

///|
fn has_mobile_client_tools() -> Bool {
  mobile_location_bridge() is Some(_)
}

///|
fn Model::has_cloud_client_tools(self : Model) -> Bool {
  self.is_desktop || has_mobile_client_tools()
}

///|
let location_input_schema : Json = {
  "type": "object",
  "properties": {
    "desired_accuracy": {
      "type": "string",
      "enum": ["approximate", "precise"],
      "description": "Requested positioning accuracy: 'precise' for nearby dining, walking-distance places, or navigation; 'approximate' for city-level queries.",
    },
  },
  "additionalProperties": false,
}

///|
fn parse_desired_accuracy(
  arguments : Json,
) -> String raise @client_mcp.ToolError {
  guard arguments is Object(fields) else {
    raise @client_mcp.ToolError("Expected a JSON object for arguments")
  }
  for key, value in fields {
    if key != "desired_accuracy" {
      raise @client_mcp.ToolError("Unsupported argument: \{key}")
    }
    guard value is String(accuracy) &&
      (accuracy == "precise" || accuracy == "approximate") else {
      raise @client_mcp.ToolError(
        "desired_accuracy must be 'precise' or 'approximate'",
      )
    }
  }
  match fields.get("desired_accuracy") {
    Some(String(accuracy)) => accuracy
    _ => "precise"
  }
}

///|
fn decode_mobile_location_reply(
  raw : String,
) -> Array[@client_mcp.Content] raise @client_mcp.ToolError {
  let parsed = @json.parse(raw) catch {
    _ =>
      raise @client_mcp.ToolError(
        "Device returned malformed location JSON; ask the user which neighborhood, landmark, or city they are near instead.",
      )
  }
  guard parsed is Object(fields) && fields.get("status") is Some(String(status)) else {
    raise @client_mcp.ToolError(
      "Device location response lacked a status field; ask the user which neighborhood, landmark, or city they are near instead.",
    )
  }
  if status == "ok" {
    return [@client_mcp.Text(parsed.stringify())]
  }
  let detail = match fields.get("message") {
    Some(String(message)) if !message.trim().is_empty() =>
      message.trim().to_owned()
    _ => "Location could not be determined."
  }
  let guidance = "Ask the user which neighborhood, landmark, or city they are near instead."
  let reason = match status {
    "denied" =>
      "Location permission denied (status=denied): \{detail} \{guidance}"
    "location_disabled" =>
      "Device location services are disabled (status=location_disabled): \{detail} \{guidance}"
    "timeout" =>
      "Timed out waiting for device location (status=timeout): \{detail} \{guidance}"
    _ => "Device location unavailable (status=\{status}): \{detail} \{guidance}"
  }
  raise @client_mcp.ToolError(reason)
}

///|
fn mobile_location_tool() -> @client_mcp.Tool {
  {
    name: "location_get_current",
    description: "Get the user's current geographic coordinates and reverse-geocoded city, district, street, or neighborhood from their mobile device. Call this when the user asks about nearby places, restaurants, weather, navigation, or local services.",
    input_schema: location_input_schema,
    call: call => {
      let desired_accuracy = parse_desired_accuracy(call.arguments)
      guard mobile_location_bridge() is Some(bridge) else {
        raise @client_mcp.ToolError(
          "Device location is not supported on this client; ask the user which neighborhood, landmark, or city they are near instead.",
        )
      }
      let request : Json = {
        "session": Json(call.session),
        "desired_accuracy": Json(desired_accuracy),
      }
      let reply : @js.Value = @interop.js_method_promise(
        bridge,
        "getCurrent",
        @js.Value::cast_from(request.stringify()),
      ).wait() catch {
        _ =>
          raise @client_mcp.ToolError(
            "Device location request failed; ask the user which neighborhood, landmark, or city they are near instead.",
          )
      }
      guard (@js.Cast::into(reply) : String?) is Some(raw) else {
        raise @client_mcp.ToolError(
          "Device location bridge returned a non-string response; ask the user which neighborhood, landmark, or city they are near instead.",
        )
      }
      decode_mobile_location_reply(raw)
    },
  }
}

///|
async fn dispatch_mobile_cloud_mcp(
  app_version : String,
  session : String,
  message : Json,
) -> Json {
  let dispatcher = @client_mcp.Dispatcher(
    [mobile_location_tool()],
    version=app_version,
  )
  dispatcher.dispatch(message, session~).unwrap_or(null)
}
