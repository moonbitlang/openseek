///|
/// Loopback HTTP bridge serving live run trajectories, session logs, and
/// paged background-job outputs to OpenSeek's built-in browser dock.
priv struct TrajectoryServer {
  server : @http.Server
  state : @api.ApiState
  views : BrowserViews
  targets : Array[@engine.TrajectoryTarget]
  mut assets : (String, String)?
  mut alive : Bool
}

///|
let active_trajectory_server : Ref[TrajectoryServer?] = Ref(None)

///|
fn TrajectoryServer::port(self : TrajectoryServer) -> Int32 {
  self.server.addr.port()
}

///|
fn TrajectoryServer::origin(self : TrajectoryServer) -> String {
  "http://127.0.0.1:\{self.port()}"
}

///|
fn TrajectoryServer::register(
  self : TrajectoryServer,
  target : @engine.TrajectoryTarget,
) -> Unit {
  let mut i = 0
  while i < self.targets.length() {
    if self.targets[i].session == target.session {
      ignore(self.targets.remove(i))
    } else {
      i += 1
    }
  }
  self.targets.push(target)
  while self.targets.length() > 16 {
    ignore(self.targets.remove(0))
  }
}

///|
fn TrajectoryServer::target_for_session(
  self : TrajectoryServer,
  session_id : String,
) -> @engine.TrajectoryTarget? {
  let mut i = self.targets.length()
  while i > 0 {
    i -= 1
    let target = self.targets[i]
    if target.in_run(session_id) {
      return Some(target)
    }
  }
  None
}

///|
async fn TrajectoryServer::resolve_target_for_session(
  self : TrajectoryServer,
  session_id : String,
) -> @engine.TrajectoryTarget? {
  if self.target_for_session(session_id) is Some(target) {
    return Some(target)
  }
  let mut i = self.targets.length()
  while i > 0 {
    i -= 1
    let target = self.targets[i]
    if self.state.manager().trajectory_has_session(target, session_id) {
      return Some(target)
    }
  }
  None
}

///|
fn TrajectoryServer::latest_target(
  self : TrajectoryServer,
) -> @engine.TrajectoryTarget? {
  if self.targets.is_empty() {
    None
  } else {
    Some(self.targets[self.targets.length() - 1])
  }
}

///|
fn TrajectoryServer::request_allowed(
  self : TrajectoryServer,
  request : @http.Request,
) -> Bool {
  let expected_host = "127.0.0.1:\{self.port()}"
  let host_ok = match request.headers.get("host") {
    Some(host) => host == expected_host
    None => false
  }
  if !host_ok {
    return false
  }
  match request.headers.get("origin") {
    Some(origin) => origin == self.origin()
    None => true
  }
}

///|
fn inject_watch_interval(html : String, interval_ms : Int32) -> String {
  let script = "<script>window.__OPENSEEK_WATCH_MS__ = \{interval_ms};window.__OPENSEEK_DESKTOP_JOBS__ = true;</script>\n"
  match html.split_once("</head>") {
    Some((before, after)) => "\{before}\{script}</head>\{after}"
    None => "\{script}\{html}"
  }
}

///|
async fn send_http_body(
  conn : @http.ServerConnection,
  code : Int32,
  reason : String,
  content_type : String,
  body : String,
  cache_control~ : String = "no-store",
) -> Unit {
  conn.send_response(code, reason, extra_headers={
    "Content-Type": content_type,
    "Cache-Control": cache_control,
  })
  conn.write(body)
  conn.end_response()
}

///|
async fn TrajectoryServer::read_assets(
  self : TrajectoryServer,
) -> (String, String) {
  match self.assets {
    Some(cached) => cached
    None => {
      let assets = self.state.host_state().viz_assets()
      let pair = assets.read()
      self.assets = Some(pair)
      pair
    }
  }
}

///|
async fn TrajectoryServer::handle(
  self : TrajectoryServer,
  request : @http.Request,
  conn : @http.ServerConnection,
) -> Unit {
  guard self.request_allowed(request) else {
    send_http_body(
      conn, 403, "Forbidden", "text/plain; charset=utf-8", "Forbidden",
    )
    return
  }
  guard request.meth is Get else {
    send_http_body(
      conn, 405, "Method Not Allowed", "text/plain; charset=utf-8", "Method Not Allowed",
    )
    return
  }
  let path = match request.path.split_once("?") {
    Some((raw, _)) => raw.to_owned()
    None => request.path
  }
  if path == "/" || path == "/index.html" {
    let (shell, _) = self.read_assets() catch {
      error => {
        send_http_body(
          conn,
          500,
          "Internal Server Error",
          "text/plain; charset=utf-8",
          "\{error}",
        )
        return
      }
    }
    send_http_body(
      conn,
      200,
      "OK",
      "text/html; charset=utf-8",
      inject_watch_interval(shell, 2000),
    )
    return
  }
  if path == "/viz_app.js" {
    let (_, bundle) = self.read_assets() catch {
      error => {
        send_http_body(
          conn,
          500,
          "Internal Server Error",
          "text/plain; charset=utf-8",
          "\{error}",
        )
        return
      }
    }
    send_http_body(
      conn,
      200,
      "OK",
      "application/javascript; charset=utf-8",
      bundle,
      cache_control="public, max-age=300",
    )
    return
  }
  if path == "/api/desktop/open_job" {
    let (session_id, job_id, start_hint) = @engine.parse_open_job_query(
      request.path,
    )
    if session_id.is_empty() || job_id.is_empty() {
      send_http_body(
        conn,
        200,
        "OK",
        "application/json",
        Json::object({
          "ok": Json::boolean(false),
          "found": Json::boolean(false),
          "error": Json::string("missing session or job id"),
        }).stringify(),
      )
      return
    }
    let resolved_gen = match self.resolve_target_for_session(session_id) {
      Some(target) =>
        self.state
        .manager()
        .resolve_job_generation(target, session_id, job_id, start_hint?)
      None => None
    }
    match resolved_gen {
      Some(generation) => {
        self.views.emit_event(
          JobRequested(session=session_id, job=job_id, generation~),
        )
        send_http_body(conn, 200, "OK", "application/json", "{\"ok\":true}")
      }
      None =>
        send_http_body(
          conn,
          200,
          "OK",
          "application/json",
          Json::object({
            "ok": Json::boolean(false),
            "found": Json::boolean(false),
            "error": Json::string("no saved record for job \{job_id}"),
          }).stringify(),
        )
    }
    return
  }
  let route_target = match @engine.parse_api_route_session(request.path) {
    Some(id) => self.resolve_target_for_session(id)
    None => None
  }
  match
    self.state
    .manager()
    .trajectory_api_reply(
      session_id => {
        match route_target {
          Some(target) => Some(target)
          None => self.target_for_session(session_id)
        }
      },
      self.latest_target(),
      request.path,
    ) {
    Some((code, reason, body)) =>
      send_http_body(conn, code, reason, "application/json", body)
    None =>
      send_http_body(
        conn, 404, "Not Found", "text/plain; charset=utf-8", "Not Found",
      )
  }
}

///|
/// Start the desktop's loopback trajectory HTTP server inside the backend
/// service group so built-in browser tabs get live updates and `.out` tailing.
pub async fn start_trajectory_server(
  group : @core_async.TaskGroup,
  state : @api.ApiState,
  views : BrowserViews,
) -> Unit {
  if active_trajectory_server.val is Some(_) {
    return
  }
  let server = @http.Server(@socket.Addr::parse("127.0.0.1:0")) catch {
    error => {
      if @xlog.error() is Some(event) {
        event
        ..write_object_begin()
        ..write_object_field("event", "trajectory_server_bind_failed")
        ..write_object_field("error", "\{error}")
        .write_object_end()
      }
      return
    }
  }
  let instance : TrajectoryServer = {
    server,
    state,
    views,
    targets: [],
    assets: None,
    alive: true,
  }
  active_trajectory_server.val = Some(instance)
  group.spawn_bg(allow_failure=true, () => {
    defer {
      instance.alive = false
      if active_trajectory_server.val is Some(current) &&
        current.port() == instance.port() {
        active_trajectory_server.val = None
      }
      server.close()
    }
    server.run_forever((request, _, conn) => instance.handle(request, conn))
  })
}
