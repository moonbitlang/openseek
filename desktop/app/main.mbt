///|
fn main {
  if @env.get_env_var("SEEKMOON_ASKPASS") == Some("1") {
    @ssh.askpass_main()
    return
  }
  // A command line this host does not understand is a usage error like any
  // CLI's, and it ends the launch — Proton itself starts the binary with no
  // arguments, so only a person can get here.
  let matches = command.parse(argv=@env.args()[1:], env=@env.get_env_vars())
  // Hidden probe target: the login-shell environment probe re-execs this
  // binary through the user's shell; print the marker-wrapped JSON
  // environment and quit before any logging or CEF setup.
  if matches.values.get("print-env-json") is Some([mark, ..]) {
    @shellenv.print_env_json(mark)
    return
  }
  // The async event loop on the process main thread drives Proton's native
  // loop directly (the external event loop is the only runner), so UI work
  // and shutdown ordering stay on the thread that owns AppKit and CEF.
  // Proton runs everything in one process and supplies the same resource
  // directory abstraction on every packaged platform. The development
  // launcher exposes `desktop/` through the same abstraction.
  let executable = match @env.args() {
    [command, ..] => command
    [] => abort("current executable command is unavailable")
  }
  launch_logger(executable)
  if @xlog.info() is Some(event) {
    event
    ..write_object_begin()
    ..write_object_field("event", "desktop_main_start")
    ..write_object_field("message", "start")
    ..write_object_field(
      "log_path",
      @env.get_env_var("OPENSEEK_DESKTOP_LOG").unwrap_or(""),
    )
    .write_object_end()
  }
  // A Finder/Dock launch inherits only launchd's minimal environment; graft
  // the user's login-shell environment (PATH, custom variables) onto this
  // process before anything downstream — engine, LSP, mbtx snippets — spawns.
  @shellenv.apply_login_shell_env(executable)
  // Proton knows where this host's files are; everything below is told.
  let resources : @resources.Resources = {
    dir: @proton.resource_dir(),
    packaged: @proton.is_packaged(),
  }
  let frontend_entry = @host.frontend_entry_path(resources)
  let engine = @engine.engine_command(resources)
  // Links the application page leaves through, opened once the application
  // task group runs (below).
  let external_links = @extension.ExternalLinkOpener()
  let app = @proton.App(
    WindowConfig(
      "MoonBit 365",
      Asset(frontend_entry),
      width=1120,
      height=760,
      // The page extends into the titlebar. On Windows, its window-local
      // style command also sets the host-drawn caption buttons.
      titlebar_style=Overlay,
      // Keep the macOS traffic lights at the existing inset.
      traffic_light_position={ x: 16, y: 16, },
      web_contents_policy=external_links.app_page_policy(),
    ),
  )..config(@proton.load_config())
  let app_version = app.version() catch { _ => "development" }
  if @xlog.info() is Some(event) {
    event
    ..write_object_begin()
    ..write_object_field("message", "host process start")
    .write_object_end()
  }
  if @xlog.info() is Some(event) {
    event
    ..write_object_begin()
    ..write_object_field("message", "frontend entry")
    ..write_object_field("path", frontend_entry)
    .write_object_end()
  }
  if @xlog.info() is Some(event) {
    event
    ..write_object_begin()
    ..write_object_field("message", "engine")
    ..write_object_field("path", engine)
    .write_object_end()
  }
  if @xlog.info() is Some(event) {
    event
    ..write_object_begin()
    ..write_object_field("message", "codex")
    ..write_object_field("path", @codex.command())
    .write_object_end()
  }
  if @xlog.info() is Some(event) {
    event
    ..write_object_begin()
    ..write_object_field("message", "app version")
    ..write_object_field("version", app_version)
    .write_object_end()
  }
  // The identity this process answers to. A development build never answers
  // to the shipped one: `package/build.mjs` generates a project config
  // carrying its own, and `proton dev` hands that config on to the host
  // through PROTON_PROJECT_CONFIG, so this call picks it up either way.
  let development = is_development(app)
  let runtime_dir = @host.prepared_runtime_dir(executable)
  let codex_home = match runtime_dir {
    Some(dir) => Some(@codex.home_dir(dir))
    None => None
  }
  // Keep isolation failure local to Codex and retry preparation on its next request.
  let codex = @codex.CodexSettings(
    command=@codex.command(),
    home=codex_home,
    require_home=true,
  )
  if @xlog.info() is Some(event) {
    event
    ..write_object_begin()
    ..write_object_field("message", "codex home")
    ..write_object_field(
      "path",
      codex_home
      .map(p => p.to_string())
      .unwrap_or("(unavailable: no isolated home)"),
    )
    .write_object_end()
  }
  // Account state and optional remote permission. Dev deliberately starts
  // signed out on each launch: its runtime directory is shared with the
  // shipped application, so it must not restore or overwrite that auth.json.
  // The environment override is independent and controls only the relay.
  let auth = @auth.AuthStore::load(
    runtime_dir?=if development { None } else { runtime_dir },
    cloud_history_runtime?=runtime_dir,
    env_override?=relay_settings(matches),
  )
  // A development build serves its own frontend on loopback for the system
  // browser (`@remote.LocalConsole`), so the local console can be developed
  // against this host with no relay in between. The listener binds now so
  // the API state can hand its entry URL to the Settings page; it serves
  // once the app starts. A release build never opens the port.
  let console = if development {
    Some(@remote.LocalConsole::bind(port=DevelopmentConsolePort))
  } else {
    None
  }
  // The dock's browser tabs: native web contents views, owned by the
  // window and commanded over bridge-local `browser.*` ops.
  let previews = @static_preview.Server(engine~, runtime_dir?)
  let views = @extension.BrowserViews(previews~)
  // The server through which the agents this host runs reach its tools — the
  // browser tabs above, to begin with. It binds now so every engine can be
  // granted its address from the first spawn; the backend serves it with its
  // other services.
  let host_mcp = @mcp.Server(
    @extension.browser_tools(views),
    version=app_version,
  )
  let state = @api.ApiState(
    engine~,
    codex~,
    runtime_dir?,
    executable~,
    auth~,
    app_version~,
    console_url?=console.map(console => console.entry_url()),
    resources=@host.desktop_resources(resources),
    host_mcp~,
    cloud_browser=account => {
      @extension.browser_open_tool(views, cloud_account=account)
    },
  )
  let bridge = @extension.DesktopBridgeActor(state, askpass=Some(executable))
  views.page_attached(payload => bridge.notify_browser_event(payload))
  let relay = @remote.RelayActor(state, announce=device => {
    if @xlog.info() is Some(event) {
      event
      ..write_object_begin()
      ..write_object_field("message", "relay registered")
      ..write_object_field("device", device)
      .write_object_end()
    }
  })
  // Proton exposes the `__MoonBit__` bridge — both the ops and the event
  // channel the frontend listens on — only to the local origin its asset
  // entry serves from. Host commands use the bridge; account, Cloud and
  // publication requests use their HTTP APIs. Remote browsers use the host
  // method catalog over the relay WebSocket (docs/remote-protocol.md).
  // One host per identity: `single_instance` hands a later launch to the
  // process already holding that identity's lock, and that process brings its
  // window to the front. It also gives Proton exclusive ownership of the
  // persistent browser profile used by localStorage.
  let single_instance = single_instance_wanted(matches, development~)
  let app = if single_instance { app..single_instance() } else { app }
  let app = app..debug_level(1)
  // Proton auto-fills only the Application menu; Edit and Window must be
  // declared or macOS loses their key equivalents (Cmd+A/C/V/X/Z, Cmd+W/M),
  // which is what dispatches editing shortcuts to every text field. The
  // Windows engine has no native app menus and fails the run on any menu
  // bar, so the menu bar stays macOS/Linux-only.
  let app = if @async.platform is Windows {
    app
  } else {
    app..menu(
      MenuBar(menus=[
        @proton.Menu::role(Edit),
        Menu("Developer", items=[
          @proton.MenuItem::command(
            @commands.app_open_devtools.name(),
            "Open Developer Tools",
          ),
        ]),
        if @async.platform is MacOS {
          @proton.Menu::role(Window, items=[
            @proton.MenuItem::role(Minimize),
            @proton.MenuItem::role(Zoom),
            @proton.MenuItem::command(
              @commands.CloseFocusedMenuCommand,
              "Close",
              key="w",
            ),
          ])
        } else {
          @proton.Menu::role(Window)
        },
      ]),
    )
  }
  let app = app
    // Both command extensions are deliberately granted to the configured
    // entry page; registering backend handlers alone does not grant renderer
    // access.
    ..capability(
      @extension.openseek_capability(state, bridge, views, downloads=() => {
        app.path(Downloads)
      }),
    )
    // System notifications are an ordinary generated extension now: the
    // frontend posts them and receives `notification.click` with the run id.
    ..capability(@notification.capability())
    // The window owns its event destination independently of connect requests.
    // Register teardown before bridge attachment so partial setup is cleaned up.
    ..setup_window(context => {
      views.window_ready(context.handle())
      context.add_cleanup(() => {
        views.window_closed()
        bridge.window_closed()
      })
      bridge.window_ready(context.events())
    })
    // The OS preference is independent of CEF and the explicit window theme.
    ..on_system_appearance_change(async fn(_) noraise {
      bridge.notify_system_appearance_changed() catch {
        // Cancellation during shutdown leaves no page to notify.
        _ => ()
      }
    })
    // Geometry can change without a DOM fullscreen event (native fullscreen,
    // display scaling, or page zoom). Only this window's page is notified.
    ..on_window_event((_, event) => {
      if event is StateChanged(_) {
        bridge.notify_window_chrome_changed() catch {
          // Cancellation during shutdown leaves no page to notify.
          _ => ()
        }
      }
    })
    // Browser view events reach the page as `browser.event` notifications;
    // views that are not browser tabs are not the frontend's business.
    ..on_web_contents_event((contents, event) => {
      if contents.view_id() is Some(view) &&
        @extension.browser_view_id(view) is Some(id) {
        views.view_event(id, event)
        if @extension.view_event_payload(id, event) is Some(payload) {
          bridge.notify_browser_event(payload) catch {
            // Shutdown leaves no page to notify.
            _ => ()
          }
        }
      }
    })
  // Set by the application lifecycle hook, which only the process that kept
  // this launch reaches. A forwarded launch returns from
  // `app.run()` having done nothing, and must not go on to act on state
  // that belongs to the host still running.
  let mut is_primary = false
  // Everything that acts on state belonging to whoever owns the runtime
  // directory starts here and nowhere earlier: the hook runs only in the
  // process that kept the launch, and before its window opens. A launch
  // handed to another host returns from `app.run()` without ever reaching
  // it, so it neither spawns a Codex app-server or engine of its own, nor
  // registers with the relay under the running host's device identity.
  //
  // The actors run in Proton's application task group — they feed every
  // page/client rather than borrowing a `host.connect` request task as
  // their owner — and stop before Proton releases the runtime.
  // An existing SeekMoon.app updated in place keeps its outer directory name
  // while its Frameworks folder carries `MoonBit365 Helper.app`. Proton derives
  // the default helper path from the outer `.app` name unless overridden here.
  // Keep any synthesized override scoped to Proton runtime initialization so
  // backend services, terminals, and other child processes never inherit it.
  let previous_subprocess_path = @env.get_env_var("PROTON_SUBPROCESS_PATH")
  let mut restore_subprocess_path = false
  let restore_subprocess_env = () => {
    if restore_subprocess_path {
      restore_subprocess_path = false
      match previous_subprocess_path {
        Some(value) => @env.set_env_var("PROTON_SUBPROCESS_PATH", value)
        None => @env.unset_env_var("PROTON_SUBPROCESS_PATH")
      }
    }
  }
  app.setup(context => {
    restore_subprocess_env()
    let group = context.task_group()
    is_primary = true
    // Before the bridge: it prepares the workspace registry first, and
    // no page may attach to a host that has not.
    start_backend(group, state, views)
    group.spawn_bg(allow_failure=true, () => bridge.run())
    // The relay actor registers this host only when remote access (or the
    // environment override) is enabled, and idles otherwise.
    group.spawn_bg(allow_failure=true, () => relay.run())
    group.spawn_bg(allow_failure=true, () => external_links.run())
    if console is Some(console) {
      // The same directory and document the window loads.
      let entry = @pathx.Path(frontend_entry)
      if @xlog.info() is Some(event) {
        event
        ..write_object_begin()
        ..write_object_field("event", "desktop_console_serving")
        ..write_object_field("origin", console.origin())
        ..write_object_field("root", entry.dirname().to_string())
        .write_object_end()
      }
      group.spawn_bg(allow_failure=true, () => {
        console.run(
          state,
          root=entry.dirname().to_string(),
          entry=entry.basename().to_owned(),
        )
      })
    }
  })
  if @xlog.info() is Some(event) {
    event
    ..write_object_begin()
    ..write_object_field("event", "desktop_app_run_start")
    ..write_object_field("single_instance", single_instance)
    .write_object_end()
  }
  if @async.platform is MacOS &&
    previous_subprocess_path.unwrap_or("").is_blank() &&
    @host.macos_bundle_subprocess_override(resources) is Some(subprocess) {
    @env.set_env_var("PROTON_SUBPROCESS_PATH", subprocess)
    restore_subprocess_path = true
  }
  defer restore_subprocess_env()
  try {
    app.run()
    if !is_primary {
      // Nothing else tells a `moon run` user what happened: Proton notes
      // the forwarding in its own log, the running instance's window comes
      // to the front, and this process ends.
      println(
        "MoonBit 365 is already running; its window was brought to the front. Quit it first, or start this one with --no-single-instance to use a temporary browser profile.",
      )
    }
    if @xlog.info() is Some(event) {
      event
      ..write_object_begin()
      ..write_object_field("event", "desktop_app_run_return")
      ..write_object_field("result", "ok")
      ..write_object_field("primary", is_primary)
      ..write_object_field("message", "host process exit ok")
      .write_object_end()
    }
  } catch {
    error =>
      if @xlog.error() is Some(event) {
        event
        ..write_object_begin()
        ..write_object_field("event", "desktop_app_run_return")
        ..write_object_field("result", "error")
        ..write_object_field("message", "host process error")
        ..write_object_field("error", @debug.render(Repr(error)))
        .write_object_end()
      }
  }
  restore_subprocess_env()
  // A successful `update.apply` swapped the bundle on disk and left a
  // relaunch marker: reopen the new version now that the run loop is done.
  // `open -n` hands the launch to LaunchServices, so the new instance is
  // not our child and this process can exit right after.
  //
  // Only the host that ran the loop may take that marker. A forwarded
  // launch reaches here too, having done nothing, and taking the marker
  // there would consume the still-running primary's relaunch: the bundle
  // would reopen, hand itself straight back to that primary, exit — and
  // when the primary finally closed, its marker would be gone and the
  // update would never be entered. The nesting is deliberate; a `&&` chain
  // would take the marker while deciding whether it was allowed to.
  //
  // Nor may a host take a marker another bundle's host wrote. The runtime
  // directory is shared: a development build that exits while the installed
  // application is waiting to relaunch would otherwise reopen that
  // application's new version under it and leave it nothing to act on.
  if is_primary {
    if runtime_dir is Some(dir) &&
      @host.app_bundle_path(executable) is Some(bundle) {
      if @update.take_relaunch_marker(
          work_dir=dir.to_string(),
          bundle_path=bundle,
        ) {
        if @xlog.info() is Some(event) {
          event
          ..write_object_begin()
          ..write_object_field("message", "relaunch after update")
          ..write_object_field("path", bundle)
          .write_object_end()
        }
        let code = @process.run("open", ["-n", bundle]) catch {
          error => {
            if @xlog.error() is Some(event) {
              event
              ..write_object_begin()
              ..write_object_field("message", "relaunch failed")
              ..write_object_field("error", "\{error}")
              .write_object_end()
            }
            return
          }
        }
        if code != 0 {
          if @xlog.error() is Some(event) {
            event
            ..write_object_begin()
            ..write_object_field("message", "relaunch failed")
            ..write_object_field("code", code)
            .write_object_end()
          }
        }
      }
    }
  }
  if @xlog.info() is Some(event) {
    event
    ..write_object_begin()
    ..write_object_field("event", "desktop_main_return")
    ..write_object_field("primary", is_primary)
    .write_object_end()
  }
}

///|
/// The host's command line. Proton launches the binary with no arguments, so
/// every option also reads an environment variable — the way a packaged app
/// is usually configured. The functions below each pull one setting out of
/// the parsed `Matches`.
let command : @argparse.Command = Command(
  "seekmoon",
  about="The MoonBit 365 desktop host.",
  options=[
    OptionArg(
      "relay-url",
      long="relay-url",
      env="OPENSEEK_RELAY_URL",
      about="Development override: the relay's /v1/tunnel WebSocket URL. Together with --device-token it bypasses sign-in.",
    ),
    OptionArg(
      "device-token",
      long="device-token",
      env="OPENSEEK_DEVICE_TOKEN",
      about="Development override: the secret that keeps this machine's device id stable at the relay.",
    ),
    OptionArg(
      "device-name",
      long="device-name",
      env="OPENSEEK_DEVICE_NAME",
      default_values=["desktop"],
      about="How the relay's status page labels this device under the development override.",
    ),
    // The login-shell environment probe re-execs this binary through the
    // user's shell and reads the marker-wrapped JSON environment back.
    OptionArg("print-env-json", long="print-env-json", hidden=true),
  ],
  flags=[
    FlagArg(
      "single-instance",
      long="single-instance",
      env="OPENSEEK_DESKTOP_SINGLE_INSTANCE",
      negatable=true,
      about="Use one release instance and a persistent browser profile. Enabled by default; --no-single-instance uses a temporary profile. Development builds always use temporary profiles.",
    ),
  ],
)

///|
/// The loopback port a development build serves its console on. Fixed rather
/// than ephemeral so a browser bookmark keeps working across launches; when
/// it is taken, `LocalConsole::bind` falls back to an ephemeral port.
const DevelopmentConsolePort = 27183

///|
/// The identity suffix `package/build.mjs` appends when it generates the
/// project config a development build runs under. Spelled there too; this is
/// the shared half of that convention.
const DevelopmentSuffix = ".dev"

///|
/// Whether this process runs under the development identity, as opposed to
/// the shipped application's. The identity comes back through `data_dir`,
/// whose last segment it is; a path separator cannot appear inside an
/// identity, so a data directory ending in the suffix is one whose identity
/// does. `data_dir` raises only without an identifier or a home directory,
/// and `App::run` refuses both, so the raise ends a launch that could not
/// have run anyway.
fn is_development(app : @proton.App) -> Bool raise @proton.AppPathError {
  app.data_dir().has_suffix(DevelopmentSuffix)
}

///|
/// Whether this launch takes part in single instance.
///
/// Release builds need exclusive profile ownership to retain localStorage.
/// Development builds keep multi-instance launches and temporary profiles.
fn single_instance_wanted(
  matches : @argparse.Matches,
  development~ : Bool,
) -> Bool {
  !development && matches.flags.get("single-instance").unwrap_or(true)
}

///|
/// The development relay override, all-or-nothing: `--relay-url`
/// (OPENSEEK_RELAY_URL, the relay's `/v1/tunnel` WebSocket URL) and
/// `--device-token` (OPENSEEK_DEVICE_TOKEN, the secret that keeps this
/// machine's device id stable); `--device-name` (OPENSEEK_DEVICE_NAME) labels
/// the device on the relay's status page. When set it bypasses sign-in
/// entirely.
fn relay_settings(matches : @argparse.Matches) -> @auth.ConnectorConfig? {
  guard matches.values.get("relay-url") is Some([relay_url, ..]) &&
    matches.values.get("device-token") is Some([device_token, ..]) &&
    matches.values.get("device-name") is Some([device_name, ..]) else {
    return None
  }
  Some({ relay_url, device_token, device_name, })
}

///|
/// Start the backend services and the HTML previews, and return once the
/// services have started. They run on their own task group inside one task of
/// Proton's application group: cancelling that group at shutdown cancels the
/// task and the group in it.
async fn start_backend(
  group : @core_async.TaskGroup,
  state : @api.ApiState,
  views : @extension.BrowserViews,
) -> Unit {
  let started : @core_async.Queue[Result[Unit, Error]] = Queue(kind=Unbounded)
  group.spawn_bg(() => {
    @core_async.with_task_group(services => {
      let result : Result[Unit, Error] = try {
        state.start_services(services)
        views.start_previews(services)
        Ok(())
      } catch {
        error => Err(error)
      }
      started.put(result)
      result.unwrap_or_error()
    })
  })
  started.get().unwrap_or_error()
}
