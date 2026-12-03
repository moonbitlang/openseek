///|
struct Ui {
  tty : @tty.Tty
  config : Config
  // The live viewport, or `None` before `enter` has placed it (and after
  // `leave`). Present exactly when the UI is entered.
  mut viewport : @viewport.Viewport?
  composer : @composer.Model
  history : @history.History
  completion : CompletionState
  transcript : Array[@doc.Doc]
  mut activity : @doc.Text?
  mut queued_inputs : Array[Input]
  mut status : @doc.Text
  mut notice : @doc.Text?
  commands : @task.Queue
  events : @aqueue.Queue[Result[Event, Error]]
  // Submitted inputs mid-flight: the composer was reset but the events have
  // not yet been delivered to the app's message queue (the submit helpers
  // await a redraw, and the internal `events` queue can hold several
  // submissions while the app loop is busy). Consumers that infer "the user
  // is not interacting" from an empty composer (see `Ui::input_idle`) must
  // treat this window as engaged, or they can act past input that is about
  // to arrive. A count, not a flag: rapid submits stack, and the app confirms
  // each delivery with `submission_delivered`.
  mut pending_submissions : Int32
}

///|
fn Ui::Ui(tty : @tty.Tty, config : Config) -> Ui {
  let composer = @composer.Model("", max_text_rows=config.composer_max_rows)
  {
    tty,
    config,
    viewport: None,
    composer,
    history: History(),
    completion: CompletionState(),
    transcript: [],
    activity: None,
    queued_inputs: [],
    status: @doc.Text::plain(""),
    notice: None,
    commands: Queue(kind=Unbounded),
    events: Queue(kind=Unbounded),
    pending_submissions: 0,
  }
}

///|
/// Run `body` with the live UI entered: draw the first frame up front and always
/// restore the terminal afterwards, on the success, error, and cancellation
/// paths. `enter` runs on the command queue so it serializes with redraws.
/// `leave` runs once the task group has joined: the command worker and the tty
/// reader have stopped by then, so no redraw can follow it, and it needs no
/// worker that a cancellation may already have stopped.
async fn[T] run_ui_session(ui : Ui, body : async (Ui) -> T) -> T {
  defer @async.protect_from_cancel(() => ui.leave())
  @async.with_task_group() <| g => {
    g.spawn_bg(no_wait=true) <| () => { ui.commands.run() }
    ui.commands.wait(() => ui.enter())
    // `enter` drew the first frame, querying cursor position through tty input.
    // Start the reader only now, so it cannot consume that response as a key.
    g.spawn_bg(no_wait=true) <| () => { ui.read_tty_events() }
    body(ui)
  }
}

///|
async fn Ui::put_event_result(self : Ui, result : Result[Event, Error]) -> Unit {
  self.events.put(result) catch {
    @aqueue.QueueAlreadyClosed => ()
    error => raise error
  }
}

///|
async fn Ui::read_tty_events(self : Ui) -> Unit {
  for ;; {
    let tty_event = self.tty.read_event(
      esc_timeout_ms=self.config.esc_timeout_ms,
    ) catch {
      @async/io.ReaderClosed => {
        self.put_event_result(Ok(Quit))
        self.events.close()
        return
      }
      error => {
        self.put_event_result(Err(error))
        self.events.close()
        return
      }
    }
    let event = self.commands.wait(() => self.handle_tty_event(tty_event)) catch {
      error => {
        self.put_event_result(Err(error))
        self.events.close()
        return
      }
    }
    if event is Some(event) {
      self.put_event_result(Ok(event))
    }
  }
}

///|
/// Open a terminal session, run `body` with a live `Ui`, and always restore the
/// terminal afterwards. Opens the tty in raw mode, requests the kitty keyboard
/// "disambiguate" enhancement (gracefully ignored where unsupported), enables
/// bracketed paste so a multi-line paste arrives as one `Paste` event instead
/// of submitting at its first newline, draws the first frame, then spawns the
/// command queue and tty reader for the duration of `body`.
pub async fn[T] with_ui(
  config~ : Config = Config(),
  body : async (Ui) -> T,
) -> T {
  let tty = @tty.Tty::open()
  defer @async.protect_from_cancel(() => tty.close())
  let ui = Ui::Ui(tty, config)
  // Request the kitty keyboard protocol's "disambiguate" level so modified keys
  // the legacy encoding cannot represent — Shift+Enter, Alt+F/Alt+B — are
  // reported as distinct CSI-u events. We deliberately avoid the higher levels
  // that also report key-release events, which would double-fire every key.
  // Terminals without kitty support ignore the request and degrade gracefully.
  let flags = @tty.KeyboardEnhancementFlags::disambiguate()
  tty.with_raw_mode() <| () => {
    tty.with_keyboard_enhancements(flags) <| () => {
      tty.with_bracketed_paste() <| () => { run_ui_session(ui, body) }
    }
  }
}
