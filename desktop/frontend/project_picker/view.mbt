// A host folder chooser that can create and enter folders inline.
// Dialog-scoped keyboard and paste shortcuts live in `keys.mbt`; focused
// inputs handle their own editing keys here.

///|
pub const DialogId : String = "project-picker-dialog"

///|
const PathInputId : String = "project-picker-path-input"

///|
const PathListId : String = "project-picker-folder-list"

///|
fn path_row_id(index : Int32) -> String {
  "project-picker-folder-\{index}"
}

///|
/// Focus the path after rendering it. Opening the editor selects the whole
/// value; resuming after a browse leaves the caret at the end.
fn focus_path_after_render(select_all : Bool) -> @cmd.Cmd {
  if @mobile_shell.owns(ProjectPicker) {
    return @cmd.none
  }
  @cmd.custom_cmd(_ => focus_path_input(select_all), kind=@cmd.after_render)
}

///|
/// Keep keyboard completion visible while focus stays in the combobox.
fn scroll_path_row_after_render(index : Int32) -> @cmd.Cmd {
  @cmd.custom_cmd(
    _ => scroll_path_row(path_row_id(index)),
    kind=@cmd.after_render,
  )
}

///|
/// `nearest` leaves every row that is already visible where it is.
fn scroll_path_row(id : String) -> Unit {
  if @dom.document().get_element_by_id(id).to_option() is Some(row) {
    row.scroll_into_view_with_options(block="nearest")
  }
}

///|
#derive(Eq)
priv struct ComponentInput {
  request : OpenRequest?
  locale : @i18n.Locale
  notice : String?
}

///|
priv enum ComponentMsg {
  SyncRequest(OpenRequest?)
  RefreshNative
  Picker(Msg)
  NativeControl(
    token~ : String,
    msg~ : Msg,
    finish~ : (@mobile_shell.Outcome) -> Unit,
  )
}

///|
fn step_picker(
  picker : State,
  locale : @i18n.Locale,
  msg : Msg,
  emit : @cmd.Emit[ComponentMsg],
  on_event : (Event) -> @cmd.Cmd,
) -> (State?, @cmd.Cmd) {
  let picker_emit = emit.map(m => Picker(m))
  let (cmd, next, outcome) = picker.handle(locale~, picker_emit, msg)
  let event_cmd = match outcome {
    Some(Picked(channel, path)) =>
      on_event(Picked(seq=picker.seq, channel~, path~))
    Some(Failed(message)) => on_event(Failed(seq=picker.seq, message~))
    None =>
      if next is None {
        on_event(Closed(seq=picker.seq))
      } else {
        @cmd.none
      }
  }
  (next, @cmd.batch([cmd, event_cmd]))
}

///|
fn step_component(
  state : State?,
  input : ComponentInput,
  msg : ComponentMsg,
  emit : @cmd.Emit[ComponentMsg],
  on_event : (Event) -> @cmd.Cmd,
  native_bridge : NativeBridge,
) -> (State?, @cmd.Cmd) {
  let picker_emit = emit.map(m => Picker(m))
  match msg {
    SyncRequest(None) => (None, @cmd.none)
    SyncRequest(Some(req)) =>
      if state is Some(picker) && picker.matches_request(Some(req)) {
        (state, @cmd.none)
      } else {
        let (browse_cmd, opened) = State::open(
          seq=req.seq,
          req.channel,
          picker_emit,
        )
        (Some(opened), browse_cmd)
      }
    RefreshNative => (state, @cmd.none)
    Picker(msg) => {
      guard state is Some(picker) && picker.matches_request(input.request) else {
        return (state, @cmd.none)
      }
      step_picker(picker, input.locale, msg, emit, on_event)
    }
    NativeControl(token~, msg~, finish~) => {
      guard native_bridge.active_token == Some(token) &&
        @mobile_shell.allows(ProjectPicker) &&
        state is Some(picker) &&
        picker.matches_request(input.request) else {
        if native_bridge.pending_token == Some(token) {
          native_bridge.pending_token = None
        }
        return (state, @cmd.custom_cmd(_ => finish(Rejected)))
      }
      let (next, cmd) = step_picker(picker, input.locale, msg, emit, on_event)
      let complete = @cmd.custom_cmd(_ => {
        if native_bridge.pending_token == Some(token) {
          native_bridge.pending_token = None
        }
        finish(Completed)
      })
      (next, @cmd.batch([cmd, complete]))
    }
  }
}

///|
/// Self-contained host folder picker component mounted via `ui/modal` on
/// desktop/Web and `@mobile_shell.project_picker` on native mobile shells.
///
/// Must be mounted unconditionally once at the application root so the
/// declarative `request` driver stays active across open/close cycles.
pub fn component(
  request~ : @rabbita.Val[OpenRequest?],
  locale~ : @rabbita.Val[@i18n.Locale],
  notice~ : @rabbita.Val[String?],
  on_event~ : (Event) -> @cmd.Cmd,
  on_open_sub? : (@cmd.Cmd) -> @sub.Sub,
) -> @rabbita.Val[@html.Html] {
  let native_bridge = NativeBridge::new()
  let input : @rabbita.Val[ComponentInput] = request.map3(locale, notice, (
    request,
    locale,
    notice,
  ) => { request, locale, notice, })
  let (state, emit) = @rabbita.create_state_with_input(
    input~,
    init=(emit, initial) => {
      match initial.request {
        Some(req) => {
          let (browse_cmd, opened) = State::open(
            seq=req.seq,
            req.channel,
            emit.map(m => Picker(m)),
          )
          (Some(opened), browse_cmd)
        }
        None => (None, @cmd.none)
      }
    },
    update=(current, current_input, msg, emit) => {
      step_component(current, current_input, msg, emit, on_event, native_bridge)
    },
    subscriptions=(current, current_input, emit) => {
      if @mobile_shell.owns(ProjectPicker) &&
        current is Some(picker) &&
        picker.matches_request(current_input.request) {
        native_picker_subscription(
          {
            picker,
            locale: current_input.locale,
            notice: current_input.notice,
          },
          native_bridge,
          emit,
        )
      } else {
        @sub.none
      }
    },
  )
  let request_driver = request.switch_by(
    by=req => {
      match req {
        Some({ seq, .. }) => seq.to_string()
        None => ""
      }
    },
    req => {
      let (sig, _) = @rabbita.create_state_with_init(
        init=_ => ((), emit(SyncRequest(req))),
        update=(s, _ : Unit, _) => (s, @cmd.none),
      )
      sig
    },
  )
  // `create_state_with_input` refreshes `subscriptions` only when the store
  // handles a message, not on reactive `input` updates. Drive a no-op refresh
  // whenever `locale` or `notice` changes so the native mobile sheet stays in
  // sync without reopening or restarting browse.
  let native_refresh_driver = if @mobile_shell.owns(ProjectPicker) {
    locale
    .map2(notice, (locale, notice) => (locale, notice))
    .switch_by(
      by=pair => {
        let (locale, notice) = pair
        let notice_key = match notice {
          Some(text) => "1:\{text}"
          None => "0"
        }
        "\{locale.tag()}:\{notice_key}"
      },
      _ => {
        let (sig, _) = @rabbita.create_state_with_init(
          init=_ => ((), emit(RefreshNative)),
          update=(s, _ : Unit, _) => (s, @cmd.none),
        )
        sig
      },
    )
  } else {
    @rabbita.Val::constant(())
  }
  let effects = request_driver.map2(native_refresh_driver, (_, _) => ())
  let picker_emit = emit.map(m => Picker(m))
  let target : @rabbita.Val[State?] = state.map2(request, (picker, req) => {
    if @mobile_shell.owns(ProjectPicker) {
      None
    } else {
      match picker {
        Some(picker) if picker.matches_request(req) => Some(picker)
        _ => None
      }
    }
  })
  let modal_html = @modal.view(
    id=DialogId,
    target~,
    on_close=picker_emit(Close),
    initial_focus_id=DialogId,
    on_open_sub=close => {
      match on_open_sub {
        Some(extra) =>
          @sub.batch([shortcuts_subscription(picker_emit), extra(close)])
        None => shortcuts_subscription(picker_emit)
      }
    },
    class="dialog-size-medium dialog-scroll-layout dialog-surface",
    attrs=@html.Attrs::build().tabindex(-1),
    children=(modal, state_val) => {
      state_val.view2(locale, (state, locale) => {
        picker_contents(modal~, locale, picker_emit, state)
      })
    },
  )
  modal_html.map2(effects, (html, _) => html)
}

///|
fn picker_header(
  modal~ : @modal.Modal,
  locale~ : @i18n.Locale = English,
  title : String,
  subtitle? : String,
) -> @html.Html {
  @modal.header([
    @html.div(class="picker-header-text", [
      @modal.title(modal~, title),
      if subtitle is Some(text) {
        @html.div(class="picker-subtitle", text)
      } else {
        @html.nothing
      },
    ]),
    @modal.close_button(
      modal~,
      aria_label=ui(locale, ClosePicker),
      title=ui(locale, ClosePicker),
      @icons.icon(@icons.icon_close),
    ),
  ])
}

///|
fn picker_contents(
  modal~ : @modal.Modal,
  locale : @i18n.Locale,
  emit : @cmd.Emit[Msg],
  picker : State,
) -> @html.Html {
  let visible_entries = picker.visible_entries()
  let filter_active = !picker.path_filter().is_empty()
  let suggestion_active = picker.selected_path_suggestion() is Some(_)
  let path_editing = picker.path_draft is Some(_)
  let rows : Array[@html.Html] = []
  if picker.new_folder is Some(name) {
    rows.push(new_folder_row(locale~, emit, picker, name))
  }
  for index, name in visible_entries {
    let target = picker.entry_target(name)
    let selected = suggestion_active && index == picker.path_selection
    let row_attrs = @html.Attrs::build()
      .id(path_row_id(index))
      .aria_label(dynamic_text(locale, DOpenFolder(name.to_string())))
    let row_attrs = if path_editing {
      row_attrs.role("option").aria_selected(selected.to_string())
    } else {
      row_attrs
    }
    rows.push(
      @ui.picker_row(
        name.to_string(),
        @icons.icon(@icons.icon_folder),
        Compact(emit(Navigate(target)), disabled=picker.loading),
        attrs=row_attrs,
        selected~,
        trailing=@html.span(
          class="picker-row-chevron",
          attrs=@html.Attrs::build().aria_hidden("true"),
          @icons.icon(@icons.icon_chevron_down),
        ),
      ),
    )
  }
  if visible_entries.is_empty() && picker.new_folder is None {
    rows.push(empty_view(locale~, picker, filter_active))
  }
  let can_create = picker.can_choose_folder()
  let folder_count = visible_entries.length()
  let folder_count_label = if filter_active {
    if folder_count == 1 {
      ui(locale, OneMatch)
    } else {
      dynamic_text(locale, DMatches(folder_count.to_string()))
    }
  } else if folder_count == 1 {
    ui(locale, OneFolder)
  } else {
    dynamic_text(locale, DFolders(folder_count.to_string()))
  }
  let list_attrs = @html.Attrs::build()
    .id(PathListId)
    .aria_label(ui(locale, FoldersLabel))
    .aria_busy(picker.loading.to_string())
  let list_attrs = if path_editing {
    list_attrs.role("listbox")
  } else {
    list_attrs
  }
  @html.fragment([
    picker_header(
      modal~,
      locale~,
      ui(locale, AddProjectTitle),
      subtitle=ui(locale, ChooseFolder),
    ),
    @html.div(class="picker-content dialog-scroll-body dialog-content", [
      @html.div(class="picker-location-bar", [
        match picker.path_draft {
          Some(value) =>
            path_editor(locale~, emit, picker, value, suggestion_active)
          None => picker_breadcrumbs(locale~, emit, picker)
        },
        @html.button(
          class="picker-new-folder",
          type_="button",
          disabled=!can_create,
          on_click=emit(BeginCreateFolder),
          [@icons.icon(@icons.icon_add), @html.span(ui(locale, NewFolder))],
        ),
      ]),
      picker_list(
        ui(locale, NameLabel),
        if picker.loading {
          ui(locale, LoadingLabel)
        } else {
          folder_count_label
        },
        attrs=list_attrs,
        rows,
      ),
    ]),
    picker_footer(
      modal~,
      locale~,
      emit,
      ui(locale, AddProjectLabel),
      can_create,
      location=current_location(locale~, picker),
    ),
  ])
}

///|
fn path_editor(
  locale~ : @i18n.Locale = English,
  emit : @cmd.Emit[Msg],
  picker : State,
  value : String,
  suggestion_active : Bool,
) -> @html.Html {
  let base_attrs = @html.Attrs::build()
    .id(PathInputId)
    .role("combobox")
    .aria_label(ui(locale, FolderPath))
    .aria_controls(PathListId)
    .aria_expanded("true")
    .aria_autocomplete("list")
    .aria_keyshortcuts("Meta+L Control+L")
    .data_set("focus-owner", "")
    .disabled(picker.loading)
    .on_keydown(event => {
      if event.is_composing() {
        return @cmd.none
      }
      match event.key() {
        "ArrowDown" => {
          event.prevent_default()
          emit(MovePathSelection(1))
        }
        "ArrowUp" => {
          event.prevent_default()
          emit(MovePathSelection(-1))
        }
        "Tab" =>
          if picker.selected_path_suggestion() is Some(_) {
            event.prevent_default()
            emit(CompletePath)
          } else {
            @cmd.none
          }
        "Enter" => {
          event.prevent_default()
          emit(SubmitPath)
        }
        "Escape" => {
          event.prevent_default()
          emit(CancelPathEdit)
        }
        _ => @cmd.none
      }
    })
  let input_attrs = if suggestion_active &&
    picker.visible_entries().get(picker.path_selection) is Some(_) {
    base_attrs.aria_activedescendant(path_row_id(picker.path_selection))
  } else {
    base_attrs
  }
  @rui.input_group(class="picker-path-editor", [
    @rui.input_group_addon(
      for_=PathInputId,
      @icons.icon(@icons.icon_folder_opened),
    ),
    @rui.input_group_input(
      input_type=@html.InputType::Text,
      value~,
      autofocus=true,
      placeholder=ui(locale, EnterFolderPath),
      on_input=emit.map(next => PathChanged(next)),
      attrs=input_attrs,
    ),
    @rui.input_group_addon(
      align=InputInlineEnd,
      @ui.icon_button(
        ui(locale, CancelPathEditing),
        @icons.icon(@icons.icon_close),
        size=Action,
        class="picker-path-editor-cancel",
        on_click=emit(CancelPathEdit),
      ),
    ),
  ])
}

///|
fn new_folder_row(
  locale~ : @i18n.Locale = English,
  emit : @cmd.Emit[Msg],
  picker : State,
  name : String,
) -> @html.Html {
  let valid = !name.is_blank()
  @html.div(class="picker-create-row", [
    @html.span(class="picker-create-icon", @icons.icon(@icons.icon_folder)),
    @rui.input(
      input_type=@html.InputType::Text,
      value=name,
      autofocus=true,
      placeholder=ui(locale, NewFolderName),
      on_input=emit.map(value => NewFolderNameChanged(value)),
      attrs=@html.Attrs::build()
        .aria_label(ui(locale, NewFolderName))
        .data_set("focus-owner", "")
        .disabled(picker.loading)
        .on_keydown(event => {
          if event.is_composing() {
            return @cmd.none
          }
          match event.key() {
            "Enter" => {
              event.prevent_default()
              if valid {
                emit(CreateFolder)
              } else {
                @cmd.none
              }
            }
            "Escape" => {
              event.prevent_default()
              emit(CancelCreateFolder)
            }
            _ => @cmd.none
          }
        }),
    ),
    @rui.button(
      class="picker-create-cancel",
      variant=Outline,
      disabled=picker.loading,
      on_click=emit(CancelCreateFolder),
      ui(locale, CancelLabel),
    ),
    @rui.button(
      class="picker-create-submit",
      disabled=picker.loading || !valid,
      on_click=emit(CreateFolder),
      if picker.loading {
        ui(locale, CreatingLabel)
      } else {
        ui(locale, CreateLabel)
      },
    ),
  ])
}

///|
fn empty_view(
  locale~ : @i18n.Locale = English,
  picker : State,
  filter_active : Bool,
) -> @html.Html {
  let (title, detail) = picker.empty_message(locale, filter_active)
  @html.div(class="picker-empty", attrs=@html.Attrs::build().role("status"), [
    @html.div(class="picker-empty-title", title),
    @html.div(class="picker-empty-detail", detail),
  ])
}

///|
fn State::empty_message(
  picker : State,
  locale : @i18n.Locale,
  filter_active : Bool,
) -> (String, String) {
  if picker.loading {
    (ui(locale, LoadingFolders), ui(locale, OnlyAMoment))
  } else if filter_active {
    (ui(locale, NoMatchingFolders), ui(locale, TryAnotherPath))
  } else {
    (ui(locale, NoFolders), ui(locale, CreateOrAdd))
  }
}

///|
fn picker_footer(
  modal~ : @modal.Modal,
  locale~ : @i18n.Locale = English,
  emit : @cmd.Emit[Msg],
  label : String,
  can_confirm : Bool,
  location? : @html.Html,
) -> @html.Html {
  @modal.footer(class="picker-footer", [
    location.unwrap_or(@html.nothing),
    @html.div(class="picker-actions", [
      @rui.button(
        variant=Outline,
        on_click=modal.close(),
        ui(locale, CancelLabel),
      ),
      @rui.button(
        id="project-picker-confirm",
        disabled=!can_confirm,
        on_click=emit(Confirm),
        label,
      ),
    ]),
  ])
}

///|
/// The footer keeps the directory being confirmed visible even when the
/// breadcrumb has scrolled horizontally, mirroring a native picker's compact
/// selection summary. A loading navigation intentionally keeps showing the
/// last successful location while the primary action is disabled.
fn current_location(
  locale~ : @i18n.Locale = English,
  picker : State,
) -> @html.Html {
  let (label, path) = match picker.location {
    Some(Directory(path)) => (ui(locale, CurrentFolder), path)
    Some(DriveList) => (ui(locale, LocationLabel), ui(locale, ThisPc))
    None => (ui(locale, LocationLabel), ui(locale, LoadingLabel))
  }
  @html.div(class="picker-current-location", [
    @html.span(class="picker-current-label", label),
    @html.span(class="picker-current-path", path),
  ])
}

///|
/// The current location as a clickable trail: every ancestor is a button
/// that navigates back up to it, the way a system chooser's path bar works.
/// All protocol paths root at `/`. The host interprets that as the POSIX
/// filesystem root or the Windows drive list, so the frontend never needs to
/// guess a platform from a drive-shaped path. UNC never reaches this UI
/// because the backend rejects it.
fn picker_breadcrumbs(
  locale~ : @i18n.Locale = English,
  emit : @cmd.Emit[Msg],
  picker : State,
) -> @html.Html {
  let crumbs : Array[@html.Html] = []
  guard picker.location is Some(location) else {
    return @html.div(class="picker-crumbs", crumbs)
  }
  guard location is Directory(path) else {
    crumbs.push(
      @html.button(
        class="picker-crumb current",
        type_="button",
        title=ui(locale, EditPath),
        disabled=picker.loading,
        on_click=emit(EditPath),
        attrs=@html.Attrs::build().aria_label(ui(locale, EditCurrentPath)),
        ui(locale, ThisPc),
      ),
    )
    return @html.div(class="picker-crumbs", crumbs)
  }
  let segments = path_segments(path)
  crumbs.push(
    @html.button(
      class=if segments.is_empty() {
        "picker-crumb current"
      } else {
        "picker-crumb"
      },
      type_="button",
      title=if segments.is_empty() {
        ui(locale, EditPath)
      } else {
        ui(locale, OpenRoot)
      },
      disabled=picker.loading,
      on_click=if segments.is_empty() {
        emit(EditPath)
      } else {
        emit(Navigate("/"))
      },
      attrs=if segments.is_empty() {
        @html.Attrs::build().aria_label(ui(locale, EditCurrentPath))
      } else {
        @html.Attrs::build().aria_label(ui(locale, OpenRootFolder))
      },
      "/",
    ),
  )
  for index, pair in segments {
    let (segment, prefix) = pair
    crumbs.push(
      @html.span(
        class="picker-crumb-sep",
        attrs=@html.Attrs::build().aria_hidden("true"),
        "›",
      ),
    )
    crumbs.push(
      @html.button(
        class=if index == segments.length() - 1 {
          "picker-crumb current"
        } else {
          "picker-crumb"
        },
        type_="button",
        title=if index == segments.length() - 1 {
          ui(locale, EditPath)
        } else {
          dynamic_text(locale, DOpenSegment(segment.to_string()))
        },
        disabled=picker.loading,
        on_click=if index == segments.length() - 1 {
          emit(EditPath)
        } else {
          emit(Navigate(prefix))
        },
        attrs=if index == segments.length() - 1 {
          @html.Attrs::build().aria_label(ui(locale, EditCurrentPath))
        } else {
          @html.Attrs::build().aria_label(
            dynamic_text(locale, DOpenSegmentFolder(segment.to_string())),
          )
        },
        segment,
      ),
    )
  }
  @html.div(class="picker-crumbs", crumbs)
}

///|
fn path_segments(path : String) -> Array[(String, String)] {
  let mut prefix = ""
  let segments = []
  for part in path.split("/") {
    if part.is_empty() {
      continue
    }
    let segment = part.to_owned()
    // The host spells a Windows drive root with a trailing slash.
    prefix = if prefix.is_empty() && segment.has_suffix(":") {
      "/" + segment + "/"
    } else if prefix.has_suffix("/") {
      prefix + segment
    } else {
      prefix + "/" + segment
    }
    segments.push((segment, prefix))
  }
  segments
}
