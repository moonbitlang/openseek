///|
priv struct AppServerAnnouncement {
  port : Int32
  instance : String
}

///|
impl ToJson for AppServerAnnouncement with fn to_json(self) {
  { "port": self.port, "instance": self.instance, "protocol": 1 }
}

///|
priv struct AppServerInitializeRequest {
  id : Json
  instance : String
}

///|
// Required fields must match protocol 1; missing, null, and malformed fields
// are rejected. Unknown fields are ignored at both object levels. The request
// ID remains an opaque, required JSON value (including null), echoed unchanged.
impl FromJson for AppServerInitializeRequest with fn from_json(json, path) {
  guard json
    is {
      "jsonrpc": "2.0",
      "id": id,
      "method": "initialize",
      "params": { "protocol": 1, "instance": String(instance), .. },
      ..
    } else {
    raise JsonDecodeError(
      (path, "expected app-server protocol 1 initialize request"),
    )
  }
  { id, instance, }
}

///|
priv struct AppServerInitializeResponse {
  id : Json
  instance : String
}

///|
impl ToJson for AppServerInitializeResponse with fn to_json(self) {
  {
    "jsonrpc": "2.0",
    "id": self.id,
    "result": { "protocol": 1, "instance": self.instance },
  }
}

///|
test "app-server announcement and response preserve the protocol wire format" {
  let announcement = AppServerAnnouncement::{ port: 1234, instance: "current", }
  assert_eq(@json.to_json(announcement), {
    "port": 1234,
    "instance": "current",
    "protocol": 1,
  })
  let response = AppServerInitializeResponse::{
    id: "request-1",
    instance: "current",
  }
  assert_eq(@json.to_json(response), {
    "jsonrpc": "2.0",
    "id": "request-1",
    "result": { "protocol": 1, "instance": "current" },
  })
}

///|
test "app-server initialize ignores extensions and echoes opaque request IDs" {
  for id in ([1, "request-1", Json::null(), { "opaque": true }] : Array[Json]) {
    let request : AppServerInitializeRequest = @json.from_json({
      "jsonrpc": "2.0",
      "id": id,
      "method": "initialize",
      "extension": true,
      "params": {
        "protocol": 1,
        "instance": "current",
        "extension": Json::null(),
      },
    })
    assert_eq(request.instance, "current")
    let response = AppServerInitializeResponse::{
      id: request.id,
      instance: request.instance,
    }
    assert_eq(@json.to_json(response), {
      "jsonrpc": "2.0",
      "id": id,
      "result": { "protocol": 1, "instance": "current" },
    })
  }
}

///|
test "app-server initialize rejects missing and malformed required fields" {
  let valid : Map[String, Json] = {
    "jsonrpc": "2.0",
    "id": 1,
    "method": "initialize",
    "params": { "protocol": 1, "instance": "current" },
  }
  let invalid : Array[Json] = [Json::null(), [], "initialize"]
  for key in ["jsonrpc", "id", "method", "params"] {
    let fields = valid.copy()
    fields.remove(key)
    invalid.push(Json::object(fields))
  }
  for
    (key, values) in [
      ("jsonrpc", [Json::null(), 2, "1.0"]),
      ("method", [Json::null(), 1, "fs.browse"]),
      (
        "params",
        [Json::null(), [], {}, { "protocol": 1 }, { "instance": "current" }],
      ),
    ] {
    for value in values {
      let fields = valid.copy()
      fields[key] = value
      invalid.push(Json::object(fields))
    }
  }
  for
    (key, values) in [
      ("protocol", [Json::null(), "1", 2]),
      ("instance", [Json::null(), 1, {}]),
    ] {
    for value in values {
      let fields = valid.copy()
      let params : Map[String, Json] = { "protocol": 1, "instance": "current" }
      params[key] = value
      fields["params"] = Json::object(params)
      invalid.push(Json::object(fields))
    }
  }
  for value in invalid {
    try {
      let _ : AppServerInitializeRequest = @json.from_json(value)
    } catch {
      _ => ()
    } noraise {
      _ => fail("accepted malformed initialize: " + value.stringify())
    }
  }
}
