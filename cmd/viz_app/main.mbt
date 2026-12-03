///|
/// Mount the visualizer onto `#app` and kick off the initial session-list fetch.
/// The frontend talks only to the read-only viz server's JSON/raw-file API.
#warnings("-alert_unstable")
fn main {
  let app = @rabbita.new(() => {
    let (state, emit) = @rabbita.create_state_with_init(
      init=emit => {
        let model = init_model()
        // `#t=<root>` opens the waterfall directly. When the trajectory JSON
        // is already embedded in `window.__OPENSEEK_DATA__`, hydrate it before
        // the first frame so hidden/background browser views never stall on an
        // initial "Loading trajectory…" rAF paint.
        let (model, trajectory_start) = match model.trajectory_root {
          Some(root) => {
            let url = trajectory_url(
              root,
              resolve_root=model.trajectory_resolve_root,
            )
            if embedded_has(url) {
              let (cmd, loaded) = update(
                emit,
                TrajectoryFetched(
                  root,
                  model.trajectory_ticket,
                  Ok(embedded_get(url)),
                ),
                model,
              )
              (loaded, [cmd])
            } else {
              (
                model,
                [
                  trajectory_fetch(
                    emit,
                    root,
                    model.trajectory_ticket,
                    resolve_root=model.trajectory_resolve_root,
                    lazy_mode=model.wants_lazy_trajectory(),
                    expand=model.trajectory_expanded_turns,
                  ),
                ],
              )
            }
          }
          None => (model, [])
        }
        (
          model,
          // Route the initial listing through fetch_text so a standalone export
          // answers it from the embedded data map instead of the absent server.
          @cmd.batch(
            [
              fetch_text(emit, "/api/sessions", result => {
                SessionsFetched(result)
              }),
              install_shortcuts(emit),
              // Keep `seq=` in the URL hash while scrolling and make scrubber
              // segments jump, so a refresh restores the position.
              @cmd.effect(() => install_position_tracker()),
              @cmd.effect(() => install_artifact_frame_host()),
              ..trajectory_start,
            ],
          ),
        )
      },
      update=(state, msg, emit) => {
        let (cmd, model) = update(emit, msg, state)
        (model, cmd)
      },
      // Rabbita owns clicks on its `<a>` nodes. Accept subrun URL requests,
      // push them into browser history, then resolve the resulting URL change
      // through the same selection path used by startup restoration.
      subscriptions=(model, emit) => {
        let subs = [
          @sub.on_url_request(emit.map(request => UrlRequested(request))),
          @sub.on_url_changed(emit.map(url => UrlChanged(url))),
        ]
        // `inspect --watch`: poll the open session while the page is open.
        if model.watch_ms > 0 {
          subs.push(@sub.every(model.watch_ms, emit(WatchTick)))
        }
        @sub.batch(subs)
      },
    )
    state.view(state => view(emit, state))
  })
  app.mount("app")
}
