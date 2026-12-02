///|
/// A public request or a file access rejected by the host.
pub(all) suberror RequestError {
  RequestError(Int32, String)
}

///|
async fn locations(
  rows : Array[@types.MoonIdeLocation],
  root : @pathx.Absolute,
  core : @pathx.Absolute,
  accessible : async (String, String) -> Bool,
) -> Array[Json] {
  let result = []
  for row in rows {
    guard @pathx.Path(row.path).to_absolute() is Some(path) else { continue }
    let (source, relative) = if path.relative_to(root~) is Some(rel) {
      ("workspace", rel.to_string())
    } else if path.relative_to(root=core) is Some(rel) {
      ("stdlib", rel.to_string())
    } else {
      continue
    }
    if accessible(source, relative) && row.to_json() is Object(fields) {
      fields["source"] = Json(source)
      fields["path"] = Json(relative)
      result.push(Json::object(fields))
    }
  }
  result
}

///|
struct Workspace {
  state : @language.MoonCliState
  root : @pathx.Absolute
  core : @pathx.Absolute
  check_file : async (String, String) -> String
  publish : async (String, Json) -> Unit
}

///|
/// Bind one host-authorized workspace to its Moon executable and standard library.
/// The host checks regular files and returns their normalized relative paths.
pub fn Workspace::Workspace(
  root~ : @pathx.Absolute,
  command~ : String,
  core~ : @pathx.Absolute,
  check_file~ : async (String, String) -> String,
  publish~ : async (String, Json) -> Unit,
) -> Workspace {
  let state = @language.MoonCliState(lookup=(_, _) => Some(root), toolchain=() => {
    command,
    env: None,
    stdlib_root: Some(core),
  })
  { state, root, core, check_file, publish, }
}

///|
pub async fn Workspace::query(
  self : Workspace,
  operation : String,
  body : Json,
) -> Json {
  let { state, root, core, check_file, publish, } = self
  async fn file(extra : Array[String]) -> Json {
    guard body is Object(fields) &&
      fields.keys().all(k => k == "path" || k == "source" || extra.contains(k)) else {
      raise RequestError(400, "invalid Moon IDE request")
    }
    guard body is { "path": String(path), "source": String(source), .. } &&
      (source == "workspace" || source == "stdlib") else {
      raise RequestError(400, "expected a file source and path")
    }
    if operation == "package-graph" &&
      (source != "workspace" || @pathx.Path(path).basename() != "moon.mod") {
      raise RequestError(400, "package-graph requires a workspace moon.mod")
    }
    let path = check_file(source, path)
    let params = fields.copy()
    params["path"] = if source == "stdlib" {
      Json(core.join(@pathx.Relative(path)).to_string())
    } else {
      Json(path)
    }
    params["root"] = Json(root.resource_path())
    params["session"] = "workspace"
    Json::object(params)
  }
  // Several lenses or symbols can refer to the same file in one response.
  let checked : Map[(String, String), Bool] = Map([])
  async fn accessible(source : String, path : String) -> Bool {
    let key = (source, path)
    if checked.get(key) is Some(ok) {
      return ok
    }
    let ok = try {
      ignore(check_file(source, path))
      true
    } catch {
      RequestError(400 | 403 | 404, _) => false
      err => raise err
    }
    checked[key] = ok
    ok
  }
  try {
    match operation {
      "hover" =>
        @language.lsp_hover(state, @json.from_json(file(["line", "character"]))).to_json()
      "definition" | "references" => {
        let payload = @json.from_json(file(["line", "column"]))
        let reply = if operation == "definition" {
          @language.moonide_definition(state, payload)
        } else {
          @language.moonide_references(state, payload)
        }
        match reply {
          NavigationLocations({ locations: rows, }) =>
            {
              "kind": "locations",
              "locations": locations(rows, root, core, accessible),
            }
          NavigationError(_) => reply.to_json()
        }
      }
      "codelens" => {
        let reply = @language.moonide_codelens(state, @json.from_json(file([])))
        let lenses = []
        for lens in reply.lenses {
          let encoded = lens.to_json()
          if lens.action is Local(locations=rows, ..) {
            guard encoded is { "action": Object(action), .. } else {
              fail("Invalid CodeLens encoding")
            }
            action["locations"] = Json(locations(rows, root, core, accessible))
          }
          lenses.push(encoded)
        }
        { "lenses": lenses }
      }
      "diagnostics" =>
        @language.lsp_open(state, @json.from_json(file([])), publish=push => {
          // A deleted file still needs an empty event to clear its markers.
          if push.diagnostics.is_empty() || accessible("workspace", push.path) {
            publish("diagnostics", {
              "path": push.path,
              "diagnostics": push.diagnostics,
            })
          }
        }).to_json()
      "workspace-symbols" => {
        guard body is Object(fields) &&
          fields.length() == 1 &&
          fields.get("query") is Some(String(query)) else {
          raise RequestError(400, "expected a workspace symbol query")
        }
        @language.workspace_symbols(
          state,
          { session: "workspace", root: root.resource_path(), query, },
          timeout_ms=10_000,
          accept_path=path => accessible("workspace", path),
        ).to_json()
      }
      "package-graph" =>
        @language.moon_package_graph(state, @json.from_json(file([]))).to_json()
      _ => raise RequestError(404, "unknown Moon IDE operation")
    }
  } catch {
    @language.MoonIdeFailed(message) => raise RequestError(400, message)
    @language.InvalidRequest(message) => raise RequestError(400, message)
    @json.JsonDecodeError(_) as err => raise RequestError(400, err.to_string())
    err => raise err
  }
}
