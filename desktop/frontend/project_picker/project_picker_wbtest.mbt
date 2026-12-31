///|
test "picker paths join with URI separators" {
  inspect("/home/u".picker_child_path("proj"), content="/home/u/proj")
  inspect("/".picker_child_path("etc"), content="/etc")
  inspect("/C:/code".picker_child_path("app"), content="/C:/code/app")
}

///|
test "a listing keeps its raw protocol path" {
  assert_true(
    reply_message(
      @interop.ChannelId::Local,
      @protocol.Listing(path="/C:/project", parent=Some("/C:/"), entries=[]),
      generation=7,
      drives=true,
    )
    is Loaded(
      channel=@interop.ChannelId::Local,
      location=Directory("/C:/project"),
      entries=[],
      generation=7,
    ),
  )
}

///|
fn emit() -> @cmd.Emit[Msg] {
  @cmd.Emit(_ => @cmd.none)
}

///|
/// Open the picker and land one listing at `location`.
fn opened(
  channel~ : @interop.ChannelId = @interop.ChannelId::Local,
  location~ : Location,
  entries~ : Array[String] = [],
) -> State raise {
  let (_, opening) = State::open(channel, emit())
  let (_, loaded, _) = State::handle(
    opening,
    emit(),
    Loaded(channel~, location~, entries~, generation=opening.generation),
  )
  guard loaded is Some(picker) else { fail("picker closed by its own listing") }
  picker
}

///|
fn updated(picker : State, msg : Msg) -> State raise {
  guard State::handle(picker, emit(), msg) is (_, Some(next), _) else {
    fail("message closed picker")
  }
  next
}

///|
test "the picker opens loading and adopts the first listing" {
  let home = "/home/u"
  let (_, opening) = State::open(@interop.ChannelId::Local, emit())
  assert_true(opening.loading)
  assert_true(opening.location is None)
  let (_, loaded, _) = State::handle(
    opening,
    emit(),
    Loaded(
      channel=@interop.ChannelId::Local,
      location=Directory(home),
      entries=["proj"],
      generation=opening.generation,
    ),
  )
  guard loaded is Some(picker) else { fail("picker closed by its own listing") }
  assert_true(picker.location is Some(Directory(path)) && path == "/home/u")
  inspect(picker.entries.length(), content="1")
  assert_true(!picker.loading)
}

///|
test "navigation keeps the current directory while loading" {
  let opening = opened(location=Directory("/home/u"), entries=["proj"])
  let (_, navigated, _) = State::handle(
    opening,
    emit(),
    Navigate("/home/u/proj"),
  )
  guard navigated is Some(browsing) else { fail("picker closed by navigation") }
  assert_true(browsing.loading)
  assert_true(browsing.location is Some(Directory(path)) && path == "/home/u")
}

///|
test "reopened pickers do not reuse request generations" {
  let (_, first) = State::open(@interop.ChannelId::Local, emit())
  let (_, second) = State::open(@interop.ChannelId::Local, emit())
  assert_true(first.generation != second.generation)
}

///|
test "confirm waits for an in-flight navigation" {
  let home = "/home/u"
  let opening = opened(location=Directory(home))
  let (_, browsing, _) = State::handle(
    opening,
    emit(),
    Navigate("/home/u/other"),
  )
  guard browsing is Some(navigating) else {
    fail("picker closed by navigation")
  }
  // The shown listing is stale while the navigation is in flight: Enter
  // must not attach the previous directory.
  let (_, held, outcome) = State::handle(navigating, emit(), Confirm)
  assert_true(held is Some(_))
  assert_true(outcome is None)
}

///|
test "path editing filters the loaded rows and ranks prefixes first" {
  let picker = opened(location=Directory("/home/u"), entries=[
    "alphabet", "Beryl", "beta", "coda",
  ])
  let editing = updated(picker, EditPath)
  assert_eq(editing.path_draft, Some("/home/u"))
  assert_eq(editing.visible_entries(), picker.entries)
  let (_, held, outcome) = State::handle(editing, emit(), Confirm)
  assert_true(held is Some(_))
  assert_true(outcome is None)
  let unchanged = updated(editing, BeginCreateFolder)
  assert_true(unchanged == editing)
  let filtered = updated(editing, PathChanged("/home/u/be"))
  assert_eq(filtered.path_filter(), "be")
  assert_eq(filtered.visible_entries(), ["Beryl", "beta", "alphabet"])
  assert_eq(filtered.selected_path_suggestion(), Some("Beryl"))
  assert_eq(filtered.path_destination(), Some("/home/u/Beryl"))
  let absolute = updated(filtered, PathChanged("/tmp/other/"))
  assert_false(absolute.loading)
  assert_eq(absolute.path_filter(), "")
  assert_eq(absolute.visible_entries(), picker.entries)
  assert_eq(absolute.path_destination(), Some("/tmp/other/"))
  let different_case = updated(filtered, PathChanged("/HOME/u/be"))
  assert_eq(different_case.path_filter(), "")
  assert_eq(different_case.path_destination(), Some("/HOME/u/be"))
  let windows = opened(location=Directory("/C:/Code"), entries=["Project"])
  let windows_editing = updated(windows, EditPath)
  let windows_filtered = updated(windows_editing, PathChanged("/C:/Code/pro"))
  assert_eq(windows_filtered.path_filter(), "pro")
  assert_eq(windows_filtered.selected_path_suggestion(), Some("Project"))
}

///|
test "path keyboard selection wraps and completion remains local" {
  let picker = opened(location=Directory("/home/u"), entries=[
    "alpha", "betterment", "better",
  ])
  let editing = updated(picker, EditPath)
  let filtered = updated(editing, PathChanged("/home/u/be"))
  let moved = updated(filtered, MovePathSelection(-1))
  assert_eq(moved.path_selection, 1)
  assert_eq(moved.selected_path_suggestion(), Some("better"))
  let completed = updated(moved, CompletePath)
  assert_eq(completed.path_draft, Some("/home/u/better"))
  assert_eq(completed.visible_entries(), ["betterment", "better"])
  assert_eq(completed.selected_path_suggestion(), None)
  assert_eq(completed.path_destination(), Some("/home/u/better"))
  assert_false(completed.loading)
  assert_true(completed.location == picker.location)
}

///|
test "typing a separator after an exact child navigates immediately" {
  let picker = opened(location=Directory("/Users/dii"), entries=["git", "go"])
  let editing = updated(picker, EditPath)
  let navigating = updated(editing, PathChanged("git/"))
  assert_true(navigating.loading)
  assert_eq(navigating.path_draft, Some("/Users/dii/git/"))

  let git = "/Users/dii/git"
  let cancelled = updated(navigating, CancelPathEdit)
  assert_false(cancelled.loading)
  assert_eq(cancelled.path_draft, None)
  assert_true(cancelled.generation != navigating.generation)
  let loaded_after_cancel = updated(
    cancelled,
    Loaded(
      channel=@interop.ChannelId::Local,
      location=Directory(git),
      entries=["openseek"],
      generation=navigating.generation,
    ),
  )
  assert_true(loaded_after_cancel == cancelled)

  let navigating = updated(editing, PathChanged("/Users/dii/git/"))
  let loaded = updated(
    navigating,
    Loaded(
      channel=@interop.ChannelId::Local,
      location=Directory(git),
      entries=["openseek"],
      generation=navigating.generation,
    ),
  )
  assert_eq(loaded.path_draft, Some("/Users/dii/git/"))
  let submitted = updated(loaded, SubmitPath)
  assert_false(submitted.loading)
  assert_eq(submitted.path_draft, None)
  assert_eq(submitted.generation, loaded.generation)
  assert_true(submitted.location == loaded.location)
  let nested = updated(loaded, PathChanged("/Users/dii/git/openseek/"))
  assert_true(nested.loading)
  assert_eq(nested.path_draft, Some("/Users/dii/git/openseek/"))

  let drives = opened(location=DriveList, entries=["C:", "D:"])
  let navigating_drive = updated(updated(drives, EditPath), PathChanged("/c:/"))
  assert_true(navigating_drive.loading)
  assert_eq(navigating_drive.path_draft, Some("/C:/"))
  let drive = "/C:/"
  let loaded_drive = updated(
    navigating_drive,
    Loaded(
      channel=@interop.ChannelId::Local,
      location=Directory(drive),
      entries=["Users"],
      generation=navigating_drive.generation,
    ),
  )
  assert_eq(loaded_drive.path_draft, Some("/C:/"))
  let submitted_drive = updated(loaded_drive, SubmitPath)
  assert_false(submitted_drive.loading)
  assert_eq(submitted_drive.path_draft, None)
  assert_eq(submitted_drive.generation, loaded_drive.generation)

  let code = opened(location=Directory("/C:/Code"), entries=["src"])
  let mixed_case = updated(updated(code, EditPath), PathChanged("/c:/CODE/"))
  let submitted_mixed_case = updated(mixed_case, SubmitPath)
  assert_true(submitted_mixed_case.loading)
  assert_eq(submitted_mixed_case.path_draft, None)
  assert_true(submitted_mixed_case.generation != mixed_case.generation)
  assert_true(submitted_mixed_case.location == code.location)
  let mixed_case_child = updated(
    updated(code, EditPath),
    PathChanged("/c:/CODE/src/"),
  )
  assert_false(mixed_case_child.loading)

  // A drive-shaped prefix is not proof that the host is Windows. These are
  // distinct legal POSIX paths, so the alternate spelling must be validated.
  let drive_shaped = opened(location=Directory("/c:/project"))
  let alternate = updated(
    updated(drive_shaped, EditPath),
    PathChanged("/C:/project"),
  )
  let validating = updated(alternate, SubmitPath)
  assert_true(validating.loading)
  assert_true(validating.generation != alternate.generation)

  let upper = opened(location=Directory("/C:/project"))
  let upper_editing = updated(upper, EditPath)
  assert_eq(upper_editing.path_draft, Some("/C:/project"))
  let upper_submitted = updated(upper_editing, SubmitPath)
  assert_false(upper_submitted.loading)
  assert_eq(upper_submitted.generation, upper_editing.generation)
  assert_true(upper_submitted.location == upper.location)
}

///|
test "submitting or cancelling a path keeps one navigation path" {
  let picker = opened(location=Directory("/home/u"), entries=["project"])
  let editing = updated(picker, EditPath)
  let typed = updated(editing, PathChanged("/home/u/pro"))
  let navigating = updated(typed, SubmitPath)
  assert_true(navigating.loading)
  assert_eq(navigating.path_draft, None)
  assert_true(navigating.generation != typed.generation)
  let cancelled = updated(updated(picker, EditPath), CancelPathEdit)
  assert_eq(cancelled.path_draft, None)
  assert_true(cancelled.location == picker.location)
  assert_false(cancelled.loading)
}

///|
test "the Windows drive list shows its drives" {
  let opening = opened(location=DriveList, entries=["C:", "D:"])
  assert_true(opening.location is Some(DriveList))
  inspect(opening.entries.length(), content="2")
  assert_true(!opening.loading)
}

///|
test "new folder creation enters the created directory" {
  let opening = opened(location=Directory("/home/u"), entries=["existing"])
  let (_, composing, _) = State::handle(opening, emit(), BeginCreateFolder)
  guard composing is Some(composing) else {
    fail("picker closed while opening the new-folder composer")
  }
  assert_eq(composing.new_folder, Some(""))
  let (_, held, outcome) = State::handle(composing, emit(), Confirm)
  assert_true(held is Some(_))
  assert_true(outcome is None)
  let (_, named, _) = State::handle(
    composing,
    emit(),
    NewFolderNameChanged("new project"),
  )
  guard named is Some(named) else {
    fail("picker closed while naming a folder")
  }
  let (_, creating, _) = State::handle(named, emit(), CreateFolder)
  guard creating is Some(creating) else {
    fail("picker closed while creating a folder")
  }
  assert_true(creating.loading)
  assert_true(creating.generation != named.generation)
  assert_eq(creating.new_folder, Some("new project"))
  let created = "/home/u/new project"
  let (_, loaded, outcome) = State::handle(
    creating,
    emit(),
    Loaded(
      channel=@interop.ChannelId::Local,
      location=Directory(created),
      entries=[],
      generation=creating.generation,
    ),
  )
  assert_true(outcome is None)
  guard loaded is Some(loaded) else { fail("created directory closed picker") }
  assert_true(loaded.location == Some(Directory(created)))
  assert_eq(loaded.new_folder, None)
  assert_false(loaded.loading)
}

///|
test "a failed folder create keeps its name editable" {
  let opening = opened(location=Directory("/home/u"))
  let (_, composing, _) = State::handle(opening, emit(), BeginCreateFolder)
  guard composing is Some(composing) else { fail("composer did not open") }
  let (_, named, _) = State::handle(
    composing,
    emit(),
    NewFolderNameChanged("taken"),
  )
  guard named is Some(named) else { fail("folder name was not kept") }
  let (_, creating, _) = State::handle(named, emit(), CreateFolder)
  guard creating is Some(creating) else { fail("create closed picker") }
  let (_, failed, outcome) = State::handle(
    creating,
    emit(),
    Failed(
      channel=@interop.ChannelId::Local,
      message="already exists",
      generation=creating.generation,
    ),
  )
  guard failed is Some(failed) else { fail("failed create closed picker") }
  assert_eq(failed.new_folder, Some("taken"))
  assert_false(failed.loading)
  assert_true(
    outcome is Some(Failed(message)) &&
    message == "Cannot create folder: already exists",
  )
}

///|
test "native folder selection only offers confirmed paths and loaded children" {
  let picker = opened(location=Directory("/C:/code"), entries=["lib"])
  let form = picker.native_form(English, Some("Cannot open folder"))
  assert_true(form.resolve("folder:/C:/", None) is Some(Navigate("/C:/")))
  assert_true(
    form.resolve("open:/C:/code/lib", None) is Some(Navigate("/C:/code/lib")),
  )
  assert_true(form.resolve("open:/missing", None) is None)
  assert_true(form.resolve("confirm", None) is Some(Confirm))
  let (_, browsing, _) = picker.handle(emit(), Navigate("/C:/code/lib"))
  assert_true(
    browsing.unwrap().native_form(English, None).resolve("confirm", None)
    is None,
  )
  let (_, editing, _) = picker.handle(emit(), EditPath)
  let path = editing.unwrap().native_form(English, None)
  assert_true(
    path.resolve("path", Some("/other")) is Some(PathChanged("/other")),
  )
  assert_true(path.resolve("confirm", None) is None)
  let (_, creating, _) = picker.handle(emit(), BeginCreateFolder)
  let create = creating.unwrap().native_form(English, None)
  assert_true(create.resolve("create", None) is None)
  assert_true(
    create.resolve("name", Some("new")) is Some(NewFolderNameChanged("new")),
  )
}

///|
test "a picker refuses to confirm before any listing" {
  let (_, opening) = State::open(@interop.ChannelId::Local, emit())
  let (_, held, outcome) = State::handle(opening, emit(), Confirm)
  assert_true(held is Some(_))
  assert_true(outcome is None)
}

///|
test "confirm picks the browsed directory and closes the picker" {
  let home = "/home/u/proj"
  let picker = opened(location=Directory(home))
  let (_, closed, outcome) = State::handle(picker, emit(), Confirm)
  assert_true(closed is None)
  assert_true(
    outcome is Some(Picked(channel, path)) &&
    channel == @interop.ChannelId::Local &&
    path == home,
  )
}

///|
test "a listing for another channel is dropped" {
  let picker = opened(location=Directory("/home/u"), entries=["proj"])
  let (_, foreign, outcome) = State::handle(
    picker,
    emit(),
    Loaded(
      channel=@interop.ChannelId::Remote("d_b"),
      location=Directory("/from-b"),
      entries=["wrong"],
      generation=picker.generation,
    ),
  )
  assert_true(outcome is None)
  guard foreign is Some(state) else {
    fail("current picker closed by a foreign listing")
  }
  assert_true(state == picker)
}

///|
test "a stale listing leaves the picker untouched" {
  let picker = opened(location=Directory("/home/u"), entries=["proj"])
  let (_, browsing, _) = State::handle(picker, emit(), Navigate("/home/u/proj"))
  guard browsing is Some(navigating) else {
    fail("picker closed by navigation")
  }
  let (_, stale, outcome) = State::handle(
    navigating,
    emit(),
    Loaded(
      channel=@interop.ChannelId::Local,
      location=Directory("/elsewhere"),
      entries=["wrong"],
      generation=picker.generation,
    ),
  )
  assert_true(outcome is None)
  guard stale is Some(state) else { fail("picker closed by a stale listing") }
  assert_true(state == navigating)
}

///|
test "a failed navigation reports the failure and keeps the picker" {
  let picker = opened(location=Directory("/home/u"), entries=["proj"])
  let (_, kept, outcome) = State::handle(
    picker,
    emit(),
    Failed(
      channel=@interop.ChannelId::Local,
      message="no such directory: /gone",
      generation=picker.generation,
    ),
  )
  guard kept is Some(state) else {
    fail("picker closed by a failed navigation")
  }
  assert_true(state == picker)
  assert_true(
    outcome is Some(Failed(message)) &&
    message == "Cannot open folder: no such directory: /gone",
  )
  let (_, stale, outcome) = State::handle(
    picker,
    emit(),
    Failed(
      channel=@interop.ChannelId::Local,
      message="stale",
      generation=picker.generation + 99,
    ),
  )
  guard stale is Some(state) else { fail("picker closed by a stale failure") }
  assert_true(state == picker)
  assert_true(outcome is None)
}

///|
test "the Windows drive list refuses a confirm" {
  let picker = opened(location=DriveList, entries=["C:", "D:"])
  let (_, held, outcome) = State::handle(picker, emit(), Confirm)
  assert_true(held is Some(_))
  assert_true(outcome is None)
}

///|
test "close empties the picker slot" {
  let picker = opened(location=DriveList)
  let (_, closed, outcome) = State::handle(picker, emit(), Close)
  assert_true(closed is None)
  assert_true(outcome is None)
}

///|
test "component request sync fences superseded runs and external close stays silent" {
  let comp_emit : @cmd.Emit[ComponentMsg] = @cmd.Emit(_ => @cmd.none)
  let bridge = NativeBridge::new()
  let events : Array[Event] = []
  let on_event = event => {
    events.push(event)
    @cmd.none
  }
  let req1 : OpenRequest = { seq: 1, channel: @interop.ChannelId::Local, }
  let input1 : ComponentInput = {
    request: Some(req1),
    locale: English,
    notice: None,
  }
  let (s1, _) = step_component(
    None,
    input1,
    SyncRequest(Some(req1)),
    comp_emit,
    on_event,
    bridge,
  )
  guard s1 is Some(first) else { fail("SyncRequest did not open picker") }
  assert_eq(first.seq, 1)
  // Repeated sync for the same request is a no-op.
  let (s1_repeat, _) = step_component(
    s1,
    input1,
    SyncRequest(Some(req1)),
    comp_emit,
    on_event,
    bridge,
  )
  assert_true(s1_repeat == s1)
  // Superseding with a new seq opens a fresh session with a new generation.
  let req2 : OpenRequest = {
    seq: 2,
    channel: @interop.ChannelId::Remote("ssh-b"),
  }
  let input2 : ComponentInput = {
    request: Some(req2),
    locale: English,
    notice: None,
  }
  let (s2, _) = step_component(
    s1,
    input2,
    SyncRequest(Some(req2)),
    comp_emit,
    on_event,
    bridge,
  )
  guard s2 is Some(second) else {
    fail("superseding SyncRequest closed picker")
  }
  assert_eq(second.seq, 2)
  assert_true(second.generation != first.generation)
  // Stale reply from run 1 is ignored on run 2.
  let (after_stale, _) = step_component(
    s2,
    input2,
    Picker(
      Loaded(
        channel=@interop.ChannelId::Local,
        location=Directory("/old"),
        entries=[],
        generation=first.generation,
      ),
    ),
    comp_emit,
    on_event,
    bridge,
  )
  assert_true(after_stale == s2)
  // A Picker message arriving after external request cleared is ignored.
  let closed_input : ComponentInput = {
    request: None,
    locale: English,
    notice: None,
  }
  let (fenced, _) = step_component(
    s2,
    closed_input,
    Picker(Close),
    comp_emit,
    on_event,
    bridge,
  )
  assert_true(fenced == s2)
  assert_true(events.is_empty())
  // External SyncRequest(None) clears state without emitting Closed.
  let (cleared, _) = step_component(
    s2,
    closed_input,
    SyncRequest(None),
    comp_emit,
    on_event,
    bridge,
  )
  assert_true(cleared is None)
  assert_true(events.is_empty())
  // Confirming on an active run closes state and emits Picked with matching seq.
  let (s2_loaded, _) = step_component(
    s2,
    input2,
    Picker(
      Loaded(
        channel=req2.channel,
        location=Directory("/srv/app"),
        entries=[],
        generation=second.generation,
      ),
    ),
    comp_emit,
    on_event,
    bridge,
  )
  // Native notice/locale refreshes keep picker state and generation untouched.
  let (s2_refreshed, _) = step_component(
    s2_loaded,
    { ..input2, locale: SimplifiedChinese, notice: Some("err"), },
    RefreshNative,
    comp_emit,
    on_event,
    bridge,
  )
  assert_true(s2_refreshed == s2_loaded)
  assert_true(events.is_empty())
  let (s2_confirmed, _) = step_component(
    s2_loaded,
    input2,
    Picker(Confirm),
    comp_emit,
    on_event,
    bridge,
  )
  assert_true(s2_confirmed is None)
  assert_eq(events.length(), 1)
  assert_true(
    events[0] is Picked(seq=2, channel=Remote("ssh-b"), path="/srv/app"),
  )
}
