// The Skills page's state machine. Every transition is pure: the host calls
// live in `requests.mbt` and reach the page back as `Msg` values.

///|
#derive(Eq)
pub enum BrowseSection {
  Discover
  InstalledSkills
}

///|
#derive(Eq)
pub enum StatusFilter {
  AllSkills
  EnabledSkills
  DisabledSkills
  WithUpdates
}

///|
/// Request IDs associate replies with the operation that produced them.
#derive(Eq)
struct State {
  toolbar_generation : Int32
  selection : Library?
  query : String
  busy : Array[PendingOperation]
  action_request : Int32
  notices : Array[Notice]
  preview : Preview
  preview_cache : Map[(String, String), SkillDocument]
  preview_library : Library?
  preview_request : Int32
  detail_visible : Bool
  section : BrowseSection
  filter : StatusFilter
  installed_loading : Bool
}

///|
#derive(Eq)
priv enum Notice {
  SkillActionFailed(operation~ : PendingOperation, message~ : String)
  LibraryLoadFailed(String)
  BuiltinSyncFailed(library~ : Library, error~ : @protocol.BuiltinSkillError)
}

///|
#derive(Eq)
priv struct PendingOperation {
  request : Int32
  library : Library
  identity : PendingTarget
  action : PendingSkillAction
}

///|
#derive(Eq)
priv enum PendingTarget {
  Registry(String)
  LibraryEntry(String)
}

///|
fn Notice::belongs_to(
  self : Notice,
  library : Library,
  identity : PendingTarget,
) -> Bool {
  match self {
    SkillActionFailed(operation~, ..) =>
      operation.library == library && operation.identity == identity
    LibraryLoadFailed(_) | BuiltinSyncFailed(..) => false
  }
}

///|
#derive(Eq)
priv enum PendingSkillAction {
  Installing(source~ : String)
  Uninstalling(source~ : String, id~ : String)
  Updating(source~ : String)
  SettingEnabled(source~ : String, id~ : String, enabled~ : Bool)
}

///|
fn PendingSkillAction::source(self : PendingSkillAction) -> String {
  match self {
    Installing(source~)
    | Uninstalling(source~, ..)
    | Updating(source~)
    | SettingEnabled(source~, ..) => source
  }
}

///|
fn Installation::target(self : Installation) -> PendingTarget {
  match self.identity() {
    Some(identity) => Registry(identity)
    None => LibraryEntry(self.id)
  }
}

///|
fn State::pending_action(
  self : State,
  library : Library,
  identity : PendingTarget,
) -> PendingSkillAction? {
  for operation in self.busy {
    guard operation.library == library &&
      operation.identity == identity &&
      !(operation.action is SettingEnabled(..)) else {
      continue
    }
    return Some(operation.action)
  }
  None
}

///|
fn State::start_action(
  self : State,
  library : Library,
  identity : PendingTarget,
  action : PendingSkillAction,
  run : (Int32) -> @cmd.Cmd,
) -> (@cmd.Cmd, State, Outcome?) {
  let busy = match action {
    SettingEnabled(id~, ..) =>
      self.busy.filter(op => {
        !(op.library == library &&
        op.action is SettingEnabled(id=target, ..) &&
        target == id)
      })
    _ => {
      guard self.pending_action(library, identity) is None else {
        return (@cmd.none, self, None)
      }
      self.busy.copy()
    }
  }
  let request = self.action_request + 1
  busy.push({ request, library, identity, action, })
  (
    run(request),
    {
      ..self,
      action_request: request,
      busy,
      notices: self.notices.filter(notice => {
        !notice.belongs_to(library, identity)
      }),
    },
    None,
  )
}

///|
pub fn State::retain_libraries(
  self : State,
  libraries : Array[Library],
) -> State {
  let state = if self.preview_library is Some(library) &&
    !libraries.contains(library) {
    self.clear_preview()
  } else {
    self
  }
  let selection = self.selection.filter(library => libraries.contains(library))
  let keys = libraries.map(library => library.key())
  {
    ..state,
    selection,
    installed_loading: selection is Some(_) && self.installed_loading,
    preview_cache: self.preview_cache.filter((key, _) => keys.contains(key.0)),
    busy: self.busy.filter(operation => libraries.contains(operation.library)),
    notices: self.notices.filter(notice => {
      match notice {
        LibraryLoadFailed(_) => selection is Some(_)
        SkillActionFailed(operation~, ..) =>
          libraries.contains(operation.library)
        BuiltinSyncFailed(library~, ..) => libraries.contains(library)
      }
    }),
  }
}

///|
#derive(Eq)
enum Preview {
  Empty
  Loading(target~ : PreviewTarget, request~ : Int32)
  Ready(target~ : PreviewTarget, content~ : SkillDocument)
  Failed(target~ : PreviewTarget, message~ : String)
}

///|
/// The subject a preview was opened for. For `Installed`, this is the snapshot
/// the read was issued against: an enablement-only library change deliberately
/// leaves it untouched so the outstanding read can still settle.
#derive(Eq)
enum PreviewTarget {
  Market(Skill[RegistryRef])
  Installed(Installation)
}

///|
fn PreviewTarget::skill(self : PreviewTarget) -> Skill[RegistryRef?] {
  match self {
    Market(item) => item.for_display()
    Installed(item) => item.skill
  }
}

///|
fn State::preview_for(self : State, library : Library) -> Preview {
  if self.preview_library == Some(library) {
    self.preview
  } else {
    Empty
  }
}

///|
pub fn State::detail_open(self : State, library : Library) -> Bool {
  self.detail_target(library) is Some(_)
}

///|
fn State::detail_target(self : State, library : Library) -> PreviewTarget? {
  guard self.detail_visible else { return None }
  match self.preview_for(library) {
    Empty => None
    Loading(target~, ..) | Ready(target~, ..) | Failed(target~, ..) =>
      Some(target)
  }
}

///|
fn State::clear_preview(self : State) -> State {
  { ..self, preview: Empty, preview_library: None, detail_visible: false, }
}

///|
pub fn State::empty() -> State {
  {
    toolbar_generation: 0,
    selection: None,
    query: "",
    busy: [],
    action_request: 0,
    notices: [],
    preview: Empty,
    preview_cache: Map([]),
    preview_library: None,
    preview_request: 0,
    detail_visible: false,
    section: Discover,
    filter: AllSkills,
    installed_loading: false,
  }
}

///|
pub fn State::selection(self : State) -> Library? {
  self.selection
}

///|
/// Refresh the chosen library without making a background read select it.
pub fn State::with_library_loaded(
  self : State,
  library : Library,
  errors : Array[@protocol.BuiltinSkillError],
) -> State {
  if self.selection is Some(selected) && selected != library {
    return self
  }
  let state = {
    ..self,
    installed_loading: false,
    notices: self.notices.filter(notice => !(notice is LibraryLoadFailed(_))),
  }
  state.with_builtin_errors(library, errors)
}

///|
pub(all) enum Msg {
  QueryChanged(String)
  RefreshCatalog
  Install(Skill[RegistryRef])
  // Capture the source alongside the library id before the entry disappears.
  Uninstall(Installation)
  Update(Skill[RegistryRef])
  ToggleEnabled(String)
  ActionDone(request~ : Int32, result~ : Result[Change, String])
  PreviewMarket(Skill[RegistryRef])
  PreviewInstalled(Installation)
  PreviewLoaded(
    library~ : Library,
    request~ : Int32,
    target~ : PreviewTarget,
    content~ : String,
  )
  PreviewFailed(
    library~ : Library,
    request~ : Int32,
    target~ : PreviewTarget,
    message~ : String,
  )
  BackToList
  Browse(BrowseSection)
  FilterBy(StatusFilter)
  ClearFilters
  // Select a library in page state, then ask the root to read its contents.
  SelectLibrary(Library)
}

///|
/// Pin the selection while offline; operation errors belong to their skills.
pub fn State::opening(self : State, input : Input) -> State {
  let state = if self.preview_library == Some(input.library) {
    self
  } else {
    self.clear_preview()
  }
  {
    ..state,
    selection: Some(input.library),
    toolbar_generation: self.toolbar_generation + 1,
    installed_loading: input.available() && input.installed.is_empty(),
    notices: state.notices.filter(notice => !(notice is LibraryLoadFailed(_))),
  }
}

///|
/// Show a failure the page did not cause. The root-routed library refresh is
/// the only such source: the page has no other way to learn that the list
/// under "Installed" could not be read.
pub fn State::with_library_error(self : State, message : String) -> State {
  let notices = self.notices.filter(notice => !(notice is LibraryLoadFailed(_)))
  notices.push(LibraryLoadFailed(message))
  { ..self, notices, installed_loading: false, }
}

///|
/// Replace startup-sync failures with the focused host's authoritative reply.
/// Errors can identify a missing builtin, so they are independent of the list.
pub fn State::with_builtin_errors(
  self : State,
  library : Library,
  errors : Array[@protocol.BuiltinSkillError],
) -> State {
  let notices = self.notices.filter(notice => !(notice is BuiltinSyncFailed(..)))
  for error in errors {
    notices.push(BuiltinSyncFailed(library~, error~))
  }
  { ..self, notices, }
}

///|
/// The root calls this after refreshing the selected installed contents, including
/// changes announced by another client. Reload an open document when its
/// installation changes; versioned cache keys keep old instructions separate.
pub fn State::sync_library(
  self : State,
  emit : @cmd.Emit[Msg],
  input : Input,
) -> (@cmd.Cmd, State) {
  guard input.available() else { return (@cmd.none, self) }
  guard self.preview_library == Some(input.library) else {
    return (@cmd.none, self.clear_preview())
  }
  guard self.detail_visible else { return (@cmd.none, self) }
  let target = match self.preview {
    Empty => return (@cmd.none, self)
    Loading(target~, ..) | Ready(target~, ..) | Failed(target~, ..) => target
  }
  let current = match target {
    Market(item) => preview_target_for_market(input.installed, item)
    Installed(item) => {
      guard input.installed.iter().find_first(skill => skill.id == item.id)
        is Some(current) else {
        return (@cmd.none, self)
      }
      Installed(current)
    }
  }
  let document_changed = match (target, current) {
    (Installed(previous), Installed(current)) =>
      { ..previous, enabled: current.enabled, } != current
    _ => current != target
  }
  // Enablement comes from the live input. Keep the document snapshot so an
  // outstanding read can still settle against the target it was issued for;
  // its `enabled` stays historical until the document itself changes.
  guard document_changed else { return (@cmd.none, self) }
  self.load_preview(emit, input, current)
}

///|
fn State::load_preview(
  self : State,
  emit : @cmd.Emit[Msg],
  input : Input,
  target : PreviewTarget,
) -> (@cmd.Cmd, State) {
  // Clearing or replacing the preview must not reuse an in-flight read's ID.
  let request = self.preview_request + 1
  (
    fetch_content(emit, input.library, input.locale, request, target),
    { ..self, preview: Loading(target~, request~), preview_request: request, },
  )
}

///|
fn State::open_preview(
  self : State,
  emit : @cmd.Emit[Msg],
  input : Input,
  target : PreviewTarget,
) -> (@cmd.Cmd, State, Outcome?) {
  let state = {
    ..self,
    preview_library: Some(input.library),
    detail_visible: true,
    toolbar_generation: self.toolbar_generation + 1,
  }
  match
    self.preview_cache.get((input.library.key(), preview_cache_key(target))) {
    Some(content) =>
      (@cmd.none, { ..state, preview: Ready(target~, content~), }, None)
    None => {
      let (cmd, state) = state.load_preview(emit, input, target)
      (cmd, state, None)
    }
  }
}

///|
pub fn State::handle(
  self : State,
  emit : @cmd.Emit[Msg],
  msg : Msg,
  input : Input,
) -> (@cmd.Cmd, State, Outcome?) {
  // An unavailable device has no active management surface. Let replies to
  // earlier requests settle, but do not start reads or mutations for it.
  if !input.available() {
    match msg {
      RefreshCatalog
      | Install(_)
      | Uninstall(_)
      | Update(_)
      | ToggleEnabled(_)
      | PreviewMarket(_)
      | PreviewInstalled(_) => return (@cmd.none, self, None)
      _ => ()
    }
  }
  match msg {
    QueryChanged(value) =>
      (scroll_results_to_start(), { ..self, query: value, }, None)
    PreviewMarket(item) =>
      self.open_preview(
        emit,
        input,
        preview_target_for_market(input.installed, item),
      )
    PreviewInstalled(item) => self.open_preview(emit, input, Installed(item))
    PreviewLoaded(library~, request~, target~, content~) => {
      guard library == input.library && self.detail_open(library) else {
        return (@cmd.none, self, None)
      }
      guard self.preview is Loading(request=current, target=current_target) &&
        current == request &&
        current_target == target else {
        return (@cmd.none, self, None)
      }
      let content = parse_skill_document(content)
      let cache = self.preview_cache.copy()
      cache[(library.key(), preview_cache_key(target))] = content
      (
        @cmd.none,
        { ..self, preview: Ready(target~, content~), preview_cache: cache, },
        None,
      )
    }
    PreviewFailed(library~, request~, target~, message~) => {
      guard library == input.library && self.detail_open(library) else {
        return (@cmd.none, self, None)
      }
      guard self.preview is Loading(request=current, target=current_target) &&
        current == request &&
        current_target == target else {
        return (@cmd.none, self, None)
      }
      (@cmd.none, { ..self, preview: Failed(target~, message~), }, None)
    }
    // Retain the document for RUI's close transition without accepting any
    // further replies or refreshing it while hidden.
    BackToList if self.detail_visible =>
      (
        @cmd.none,
        {
          ..self,
          detail_visible: false,
          toolbar_generation: self.toolbar_generation + 1,
        },
        None,
      )
    BackToList => (@cmd.none, self, None)
    Browse(section) => (scroll_results_to_start(), { ..self, section, }, None)
    FilterBy(filter) => (scroll_results_to_start(), { ..self, filter, }, None)
    ClearFilters =>
      (
        scroll_results_to_start(),
        { ..self, query: "", filter: AllSkills, },
        None,
      )
    SelectLibrary(library) => {
      guard library != input.library &&
        input.choices.any(choice => choice.value == library && choice.available) else {
        return (@cmd.none, self, None)
      }
      let state = self.clear_preview()
      (
        @cmd.none,
        { ..state, selection: Some(library), },
        Some(LibrarySelected(library)),
      )
    }
    RefreshCatalog if input.refreshing => (@cmd.none, self, None)
    RefreshCatalog => (@cmd.none, self, Some(LibraryRefresh(input.library)))
    ToggleEnabled(id) => {
      guard input.installed.iter().find_first(item => item.id == id)
        is Some(item) &&
        !(item.management is Fixed) else {
        return (@cmd.none, self, None)
      }
      let enabled = !self.display_enabled(input.library, item)
      let action = SettingEnabled(source=item.skill.title(), id~, enabled~)
      self.start_action(input.library, item.target(), action, request => {
        set_enabled(
          emit,
          input.library,
          input.locale,
          { id, enabled, },
          request,
        )
      })
    }
    Install(item) | Update(item) => {
      guard !input.installed.any(current => {
        current.management is Fixed &&
        current.identity() == Some(item.registry.module_name)
      }) else {
        return (@cmd.none, self, None)
      }
      let source = item.registry.label()
      let action : PendingSkillAction = {
        guard msg is Update(_) else { Installing(source~) }
        Updating(source~)
      }
      self.start_action(
        input.library,
        PendingTarget::Registry(item.registry.module_name),
        action,
        request => install(emit, input.library, input.locale, item, request),
      )
    }
    Uninstall(item) => {
      guard item.management is Manageable &&
        !input.installed.any(current => {
          current.id == item.id && !(current.management is Manageable)
        }) else {
        return (@cmd.none, self, None)
      }
      let action = Uninstalling(source=item.skill.title(), id=item.id)
      self.start_action(input.library, item.target(), action, request => {
        uninstall(emit, input.library, input.locale, item.id, request)
      })
    }
    ActionDone(request~, result~) => {
      guard self.busy.iter().find_first(op => op.request == request)
        is Some(operation) else {
        return (@cmd.none, self, None)
      }
      let library = operation.library
      let busy = self.busy.filter(op => op.request != request)
      match result {
        Ok(change) =>
          (
            @cmd.none,
            { ..self, busy, },
            Some(LibraryChanged(library~, change~)),
          )
        Err(message) => {
          guard library == input.library else {
            return (@cmd.none, { ..self, busy, }, None)
          }
          let notices = self.notices.filter(notice => {
            !notice.belongs_to(library, operation.identity)
          })
          notices.push(SkillActionFailed(operation~, message~))
          (@cmd.none, { ..self, busy, notices, }, None)
        }
      }
    }
  }
}

///|
fn preview_cache_key(target : PreviewTarget) -> String {
  match target {
    Market(item) => "market:\{item.registry.label()}"
    Installed(item) => "installed:\{item.id}:\{item.skill.title()}"
  }
}

///|
fn preview_target_for_market(
  installed : Array[Installation],
  item : Skill[RegistryRef],
) -> PreviewTarget {
  for skill in installed {
    guard skill.identity() == Some(item.registry.module_name) else { continue }
    return Installed(skill)
  }
  Market(item)
}
