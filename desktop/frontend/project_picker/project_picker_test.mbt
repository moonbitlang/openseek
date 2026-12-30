// The picker's contract as the shell sees it: what it reports and what
// makes it close. `State` is opaque from here — runs are built by driving
// `State::open` and `State::handle`, and only the public outcomes and state
// identity are asserted, the way `frontend` consumes the package.

///|
fn emit() -> @cmd.Emit[@project_picker.Msg] {
  @cmd.Emit(_ => @cmd.none)
}

///|
/// Open the picker on `channel` and land one listing at `location`.
fn listed(
  channel~ : @interop.ChannelId,
  location~ : @project_picker.Location,
  entries~ : Array[String],
) -> @project_picker.State raise {
  let (_, opening) = @project_picker.State::open(channel, emit())
  let (_, loaded, outcome) = @project_picker.State::handle(
    opening,
    emit(),
    @project_picker.Msg::Loaded(
      channel~,
      location~,
      entries~,
      generation=opening.request_generation(),
    ),
  )
  assert_true(outcome is None)
  guard loaded is Some(picker) else { fail("picker closed by its own listing") }
  picker
}

///|
test "native folder selection only offers confirmed paths and loaded children" {
  let channel = @interop.ChannelId::Local
  let picker = listed(channel~, location=Directory("/C:/code"), entries=["lib"])
  let form = picker.native_form(English, None)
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
  let (_, opening) = @project_picker.State::open(
    @interop.ChannelId::Local,
    emit(),
  )
  let (_, held, outcome) = @project_picker.State::handle(
    opening,
    emit(),
    @project_picker.Msg::Confirm,
  )
  assert_true(held is Some(_))
  assert_true(outcome is None)
}

///|
test "confirm picks the browsed directory and closes the picker" {
  let home = "/home/u/proj"
  let picker = listed(
    channel=@interop.ChannelId::Local,
    location=@project_picker.Location::Directory(home),
    entries=[],
  )
  let (_, closed, outcome) = @project_picker.State::handle(
    picker,
    emit(),
    @project_picker.Msg::Confirm,
  )
  assert_true(closed is None)
  assert_true(
    outcome is Some(@project_picker.Outcome::Picked(channel, path)) &&
    channel == @interop.ChannelId::Local &&
    path == home,
  )
}

///|
test "a listing for another channel is dropped" {
  let picker = listed(
    channel=@interop.ChannelId::Local,
    location=@project_picker.Location::Directory("/home/u"),
    entries=["proj"],
  )
  let (_, foreign, outcome) = @project_picker.State::handle(
    picker,
    emit(),
    @project_picker.Msg::Loaded(
      channel=@interop.ChannelId::Remote("d_b"),
      location=@project_picker.Location::Directory("/from-b"),
      entries=["wrong"],
      generation=picker.request_generation(),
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
  let home = "/home/u"
  let picker = listed(
    channel=@interop.ChannelId::Local,
    location=@project_picker.Location::Directory(home),
    entries=["proj"],
  )
  let (_, browsing, _) = @project_picker.State::handle(
    picker,
    emit(),
    @project_picker.Msg::Navigate("/home/u/proj"),
  )
  guard browsing is Some(navigating) else {
    fail("picker closed by navigation")
  }
  // The reply to the original listing lands after navigation moved to a new
  // generation: it must not move the picker back.
  let (_, stale, outcome) = @project_picker.State::handle(
    navigating,
    emit(),
    @project_picker.Msg::Loaded(
      channel=@interop.ChannelId::Local,
      location=@project_picker.Location::Directory("/elsewhere"),
      entries=["wrong"],
      generation=picker.request_generation(),
    ),
  )
  assert_true(outcome is None)
  guard stale is Some(state) else { fail("picker closed by a stale listing") }
  assert_true(state == navigating)
}

///|
test "a failed navigation reports the failure and keeps the picker" {
  let home = "/home/u"
  let picker = listed(
    channel=@interop.ChannelId::Local,
    location=@project_picker.Location::Directory(home),
    entries=["proj"],
  )
  let (_, kept, outcome) = @project_picker.State::handle(
    picker,
    emit(),
    @project_picker.Msg::Failed(
      channel=@interop.ChannelId::Local,
      message="no such directory: /gone",
      generation=picker.request_generation(),
    ),
  )
  guard kept is Some(state) else {
    fail("picker closed by a failed navigation")
  }
  assert_true(state == picker)
  assert_true(
    outcome is Some(@project_picker.Outcome::Failed(message)) &&
    message == "Cannot open folder: no such directory: /gone",
  )
  // A failure answering a superseded navigation stays silent.
  let (_, stale, outcome) = @project_picker.State::handle(
    picker,
    emit(),
    @project_picker.Msg::Failed(
      channel=@interop.ChannelId::Local,
      message="stale",
      generation=99,
    ),
  )
  guard stale is Some(state) else { fail("picker closed by a stale failure") }
  assert_true(state == picker)
  assert_true(outcome is None)
}

///|
test "the Windows drive list refuses a confirm" {
  let picker = listed(
    channel=@interop.ChannelId::Local,
    location=@project_picker.Location::DriveList,
    entries=["C:", "D:"],
  )
  // The drive list is not a directory: Enter and "Add" have nothing to
  // register, so the picker stays open with nothing picked.
  let (_, held, outcome) = @project_picker.State::handle(
    picker,
    emit(),
    @project_picker.Msg::Confirm,
  )
  assert_true(held is Some(_))
  assert_true(outcome is None)
}

///|
test "close empties the picker slot" {
  let picker = listed(
    channel=@interop.ChannelId::Local,
    location=@project_picker.Location::DriveList,
    entries=[],
  )
  let (_, closed, outcome) = @project_picker.State::handle(
    picker,
    emit(),
    @project_picker.Msg::Close,
  )
  assert_true(closed is None)
  assert_true(outcome is None)
}

///|
test "controlled project picker modal component constructs valid Val[Html] for closed and open states" {
  let locale = @rabbita.Val::constant(@i18n.Locale::English)
  let closed : @rabbita.Val[@html.Html] = @project_picker.component(
    locale~,
    emit=emit(),
    state=@rabbita.Val::constant(None),
  )
  ignore(closed)

  let picker = listed(
    channel=@interop.ChannelId::Local,
    location=@project_picker.Location::Directory("/home/u/proj"),
    entries=["src"],
  )
  let folders : @rabbita.Val[@html.Html] = @project_picker.component(
    locale~,
    emit=emit(),
    state=@rabbita.Val::constant(Some(picker)),
  )
  ignore(folders)
}
