// Self-contained Quick Open component with a narrow `Controller` handle
// (matching `desktop/frontend/terminal`). An outer `create_state_with_input`
// cell owns the query state, monotonic generation, and warm Host
// `FileQueryCache` across modal open/close cycles; coordination updates
// (`Controller::sync`) run in the same microtask drain as the root transition
// with zero animation-frame lag; `@modal.view` owns `<dialog>` mounting,
// top-layer backdrop/Escape dismissal, and focus capture/restoration.

///|
priv suberror QuickOpenSub {
  QuickOpenSub
}

///|
priv struct ControllerBinding {
  id : Int32
  emit : @cmd.Emit[Msg]
}

///|
/// Narrow cross-component coordination handle bound to the mounted
/// `@quick_open.component` instance through its own Rabbita subscription
/// lifecycle.
struct Controller {
  mut next_id : Int32
  mut binding : ControllerBinding?
}

///|
pub fn Controller::Controller() -> Controller {
  { next_id: 0, binding: None, }
}

///|
fn Controller::bind(self : Controller, emit : @cmd.Emit[Msg]) -> Int32 {
  self.next_id += 1
  let id = self.next_id
  self.binding = Some({ id, emit, })
  id
}

///|
fn Controller::unbind(self : Controller, id : Int32) -> Unit {
  if self.binding is Some(current) && current.id == id {
    self.binding = None
  }
}

///|
/// Reconcile the mounted Quick Open component against the latest `Props` in
/// the same microtask drain as the root state transition. Validates binding
/// identity at execution time so commands queued for a retired mount cannot
/// hit a later instance.
pub fn Controller::sync(self : Controller) -> @cmd.Cmd {
  let captured_id = self.binding.map(b => b.id)
  @cmd.custom_cmd(scheduler => {
    match (captured_id, self.binding) {
      (Some(expected), Some(current)) if expected == current.id =>
        scheduler.add((current.emit)(SyncInput))
      _ => ()
    }
  })
}

///|
fn State::matches_props(self : State, props : Props) -> Bool {
  match (self.open, props.request, props.input) {
    (Some(open), Some(req), Some(input)) =>
      Some(req.seq) == self.last_seq &&
      open.owner == input.owner &&
      open.cloud_access == input.cloud_access &&
      open.root == input.root
    _ => false
  }
}

///|
fn step(
  emit : @cmd.Emit[Msg],
  state : State,
  props : Props,
  msg : Msg,
  on_accept~ : (Int32, @common.Uri?, Accepted) -> @cmd.Cmd,
  on_dismiss~ : (Int32) -> @cmd.Cmd,
) -> (State, @cmd.Cmd) {
  match msg {
    SyncInput => {
      let (cmd, next) = state.sync(emit, props)
      (next, cmd)
    }
    Dismiss => {
      // Ignore dismissals that arrive after a newer shortcut request has
      // already superseded this run, or after the run was already retired.
      guard state.open is Some(_) &&
        state.last_seq is Some(seq) &&
        (
          props.request is None ||
          props.request.map(req => req.seq) == Some(seq)
        ) else {
        return (state, @cmd.none)
      }
      let (cmd, next) = state.retire()
      (next, @cmd.batch([cmd, on_dismiss(seq)]))
    }
    FileCacheLoaded(..) | FileCacheRequestFailed(..) => {
      // Warm Host cache replies may settle after the palette closes, or while
      // a pending scope/request change is being reconciled. Reconcile any open
      // run first so a cache-loaded reply never queries a mismatched workspace.
      let (sync_cmd, synced) = if state.open is Some(_) &&
        !state.matches_props(props) {
        state.sync(emit, props)
      } else {
        (@cmd.none, state)
      }
      let (cache_cmd, next) = match msg {
        FileCacheLoaded(owner~, cache_key~, generation~) =>
          synced.apply_cache_loaded(
            emit,
            props.input,
            owner,
            cache_key,
            generation,
          )
        FileCacheRequestFailed(owner~, cache_key~, generation~) =>
          synced.fail_cache_load(owner, cache_key, generation)
        _ => (@cmd.none, synced)
      }
      (next, @cmd.batch([sync_cmd, cache_cmd]))
    }
    _ => {
      guard state.matches_props(props) else {
        let (sync_cmd, synced) = state.sync(emit, props)
        return (synced, sync_cmd)
      }
      guard props.input is Some(input) &&
        state.open is Some(open) &&
        state.last_seq is Some(seq) else {
        let (cmd, next) = state.retire()
        return (next, cmd)
      }
      let (cmd, next, accepted) = state.handle(emit, msg, input)
      let notify = match accepted {
        Some(target) => on_accept(seq, open.root, target)
        None => @cmd.none
      }
      (next, @cmd.batch([cmd, notify]))
    }
  }
}

///|
/// Mount the self-contained Quick Open palette.
///
/// The shell supplies controlled `request` and reactive `scope`, `open_files`,
/// and `active_file` values, drives coordination updates synchronously via
/// `controller.sync()`, and handles `on_accept(seq, root, target)` /
/// `on_dismiss(seq)`. The package keeps its search state, in-flight request
/// fencing, and Host file cache completely internal.
pub fn component(
  controller~ : Controller,
  request~ : @rabbita.Val[OpenRequest?],
  scope~ : @rabbita.Val[Scope?],
  open_files~ : @rabbita.Val[Array[@pathx.Relative]],
  active_file~ : @rabbita.Val[@pathx.Relative?],
  locale~ : @rabbita.Val[@i18n.Locale],
  on_accept~ : (Int32, @common.Uri?, Accepted) -> @cmd.Cmd,
  on_dismiss~ : (Int32) -> @cmd.Cmd,
  on_open_sub? : (@cmd.Cmd) -> @sub.Sub,
) -> @rabbita.Val[@html.Html] {
  let props : @rabbita.Val[Props] = request.map4(
    scope,
    open_files,
    active_file,
    (request, scope, open_files, active_file) => {
      let input = scope.map(scope => {
        owner: scope.owner,
        cloud_access: scope.cloud_access,
        root: scope.root,
        open_files,
        active_file,
      })
      { request, input, }
    },
  )
  let (state, dispatch) = @rabbita.create_state_with_input(
    input=props,
    init=(emit, initial) => {
      let (cmd, next) = State::empty().sync(emit, initial)
      (next, cmd)
    },
    update=(current, props, msg, emit) => {
      step(emit, current, props, msg, on_accept~, on_dismiss~)
    },
    subscriptions=(_, _, emit) => {
      @sub.custom_sub(
        "quick_open_controller",
        @sub.Scope::Local,
        QuickOpenSub,
        @sub.SubLoader((_, _) => {
          let binding_id = controller.bind(emit)
          Some({
            unload: _ => controller.unbind(binding_id),
            update_tagger: _ => (),
          })
        }),
      )
    },
  )
  let open_val = state.map(s => s.open)
  let aria_label = open_val.map2(locale, dialog_aria_label)
  @modal.view(
    id=DialogId,
    target=open_val,
    on_close=dispatch(Dismiss),
    initial_focus_id=InputId,
    aria_label~,
    on_open_sub?,
    class="dialog-size-medium",
    children=(_, open) => {
      open.view2(locale, (open, locale) => {
        let label = dialog_aria_label(Some(open), locale)
        dialog_contents(dispatch, open, locale, label)
      })
    },
  )
}
