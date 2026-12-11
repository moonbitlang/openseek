///|
priv suberror WidgetSub {
  WidgetSub
}

///|
let next_widget_id : Ref[Int32] = Ref(0)

///|
fn fresh_widget_id() -> String {
  next_widget_id.val += 1
  "__openseek_widget_\{next_widget_id.val}"
}

///|
priv struct WidgetCtrl[Props, State] {
  mut host_id : String
  mut scheduler : &@cmd.Scheduler?
  mut mounted_el : @dom.Element?
  mut state : State?
  mut latest_props : Props?
  mut props_dirty : Bool
  mut mount_gen : Int32
  mut disposed : Bool
  mut flush_queued : Bool
  on_mount : (@dom.Element, Props, (@cmd.Cmd) -> Unit) -> State
  on_update : ((State, Props, (@cmd.Cmd) -> Unit) -> Unit)?
  on_unmount : ((State, (@cmd.Cmd) -> Unit) -> Unit)?
}

///|
fn[Props, State] WidgetCtrl::schedule_flush(
  self : WidgetCtrl[Props, State],
) -> Unit {
  if !self.disposed && !self.flush_queued {
    if self.scheduler is Some(scheduler) {
      self.flush_queued = true
      scheduler.add(
        @cmd.custom_cmd(sched => self.flush(sched), kind=@cmd.after_render),
      )
    }
  }
}

///|
fn[Props, State] WidgetCtrl::unmount_current(
  self : WidgetCtrl[Props, State],
  scheduler : &@cmd.Scheduler,
) -> Unit {
  self.mount_gen += 1
  self.mounted_el = None
  if self.state is Some(st) {
    self.state = None
    if self.on_unmount is Some(on_unmount) {
      on_unmount(st, cmd => scheduler.add(cmd))
    }
  }
}

///|
fn[Props, State] WidgetCtrl::dispose(
  self : WidgetCtrl[Props, State],
  scheduler : &@cmd.Scheduler,
) -> Unit {
  if self.disposed {
    return
  }
  self.disposed = true
  self.scheduler = None
  self.mount_gen += 1
  self.mounted_el = None
  if self.state is Some(st) {
    self.state = None
    if self.on_unmount is Some(on_unmount) {
      scheduler.add(
        @cmd.custom_cmd(
          sched => on_unmount(st, cmd => sched.add(cmd)),
          kind=@cmd.immediately,
        ),
      )
    }
  }
}

///|
fn[Props, State] WidgetCtrl::mount_on(
  self : WidgetCtrl[Props, State],
  el : @dom.Element,
  props : Props,
  scheduler : &@cmd.Scheduler,
) -> Unit {
  self.mount_gen += 1
  let gen = self.mount_gen
  let dispatch : (@cmd.Cmd) -> Unit = cmd => {
    if !self.disposed && self.mount_gen == gen {
      scheduler.add(cmd)
    }
  }
  self.mounted_el = Some(el)
  self.props_dirty = false
  let st = (self.on_mount)(el, props, dispatch)
  if !self.disposed && self.mount_gen == gen {
    self.state = Some(st)
  }
}

///|
fn[Props, State] WidgetCtrl::flush(
  self : WidgetCtrl[Props, State],
  scheduler : &@cmd.Scheduler,
) -> Unit {
  self.flush_queued = false
  guard !self.disposed else { return }
  guard @dom.document().get_element_by_id(self.host_id).to_option() is Some(el) else {
    self.unmount_current(scheduler)
    return
  }
  guard self.latest_props is Some(p) else { return }
  match (self.mounted_el, self.state) {
    (None, _) | (_, None) => self.mount_on(el, p, scheduler)
    (Some(prev_el), Some(st)) =>
      if !prev_el.as_node().is_same_node(el.as_node()) {
        self.unmount_current(scheduler)
        self.mount_on(el, p, scheduler)
      } else if self.props_dirty {
        self.props_dirty = false
        if self.on_update is Some(on_update) {
          let gen = self.mount_gen
          let dispatch : (@cmd.Cmd) -> Unit = cmd => {
            if !self.disposed && self.mount_gen == gen {
              scheduler.add(cmd)
            }
          }
          on_update(st, p, dispatch)
        }
      }
  }
}

///|
/// Mount an imperative DOM widget inside a declarative Rabbita component tree.
///
/// Lifecycle contract:
/// - Must be constructed inside a reactive component scope (`switch_by`,
///   `assoc_by`, or root component) that matches its DOM lifetime; do not
///   construct a widget once and hide/show its rendered `Html` with a plain
///   `if` branch.
/// - Place the returned `Html` at a stable sibling index or inside a keyed
///   `Map[String, @html.Html]` container so Rabbita's positional diffing never
///   silently recreates the host element behind the controller's back.
///
/// Behavior:
/// - `props` tracks reactive inputs by `Eq`; `on_update` fires only when
///   `props` changes, not when host `class` or `style` changes.
/// - `attrs`, when supplied, builds extra attributes (such as ARIA attributes
///   or keyboard handlers) from the latest `props`; the host `id`, `class`,
///   and `style` are applied on top.
/// - `on_mount` runs after the host DOM element is attached and returns
///   widget-local `State` passed to `on_update` and `on_unmount`.
/// - `on_unmount` runs when the widget's scope is disposed or when its host
///   DOM element is replaced.
/// - `dispatch` passed to `on_mount` / `on_update` drops commands emitted
///   after unmount or remount.
pub fn[Props : Eq, State] widget(
  props~ : @rabbita.Val[Props],
  tag? : @rabbita.Val[String],
  id? : @rabbita.Val[String],
  class? : @rabbita.Val[String],
  style? : @rabbita.Val[Array[String]],
  attrs? : (Props) -> @html.Attrs,
  on_mount~ : (@dom.Element, Props, (@cmd.Cmd) -> Unit) -> State,
  on_update? : (State, Props, (@cmd.Cmd) -> Unit) -> Unit,
  on_unmount? : (State, (@cmd.Cmd) -> Unit) -> Unit,
) -> @rabbita.Val[@html.Html] {
  let default_id = fresh_widget_id()
  let ctrl : WidgetCtrl[Props, State] = {
    host_id: default_id,
    scheduler: None,
    mounted_el: None,
    state: None,
    latest_props: None,
    props_dirty: false,
    mount_gen: 0,
    disposed: false,
    flush_queued: false,
    on_mount,
    on_update,
    on_unmount,
  }
  let _ = @rabbita.create_state((), update=(m, _ : Unit, _) => (m, @cmd.none), subscriptions=(
    _,
    _,
  ) => {
    @sub.custom_sub(
      default_id,
      @sub.Scope::Local,
      WidgetSub,
      @sub.SubLoader((_, scheduler) => {
        ctrl.scheduler = Some(scheduler)
        Some({ unload: sched => ctrl.dispose(sched), update_tagger: _ => (), })
      }),
    )
  })
  let mut props_rev : Int32 = 0
  let props_tick : @rabbita.Val[Int32] = props.map(p => {
    ctrl.latest_props = Some(p)
    ctrl.props_dirty = true
    ctrl.schedule_flush()
    props_rev += 1
    props_rev
  })
  let tag_val = tag.unwrap_or(@rabbita.Val::constant("div"))
  let id_val : @rabbita.Val[String?] = match id {
    Some(id_v) => id_v.map(v => Some(v))
    None => @rabbita.Val::constant(None)
  }
  let class_val : @rabbita.Val[String?] = match class {
    Some(class_v) => class_v.map(v => Some(v))
    None => @rabbita.Val::constant(None)
  }
  let style_val = style.unwrap_or(@rabbita.Val::constant([]))
  fn build_host(
    tag_name : String,
    explicit_id : String?,
    class_name : String?,
    styles : Array[String],
    base_attrs : @html.Attrs,
  ) -> @html.Html {
    let resolved_id = explicit_id.unwrap_or(default_id)
    ctrl.host_id = resolved_id
    ctrl.schedule_flush()
    let attrs = base_attrs.copy().id(resolved_id)
    if class_name is Some(cls) {
      ignore(attrs.class(cls))
    }
    if !styles.is_empty() {
      ignore(attrs.style_attr(styles.join(";")))
    }
    @html.node(tag_name, attrs, ([] : Array[@html.Html]))
  }

  match attrs {
    None => {
      let host_html = tag_val.view4(id_val, class_val, style_val, (
        tag_name,
        explicit_id,
        class_name,
        styles,
      ) => {
        build_host(
          tag_name,
          explicit_id,
          class_name,
          styles,
          @html.Attrs::build(),
        )
      })
      host_html.view2(props_tick, (html, _rev) => html)
    }
    Some(build_attrs) =>
      tag_val.view5(id_val, class_val, style_val, props_tick, (
        tag_name,
        explicit_id,
        class_name,
        styles,
        _rev,
      ) => {
        let base = match ctrl.latest_props {
          Some(p) => build_attrs(p)
          None => @html.Attrs::build()
        }
        build_host(tag_name, explicit_id, class_name, styles, base)
      })
  }
}
