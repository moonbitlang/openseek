// A project chooser for host folders and named Cloud projects.
// The host picker can create and enter a folder inline. Keyboard capture
// lives in `keys.mbt`. Focused controls handle Enter and Escape here.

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
pub(all) enum Input {
  Folders(State)
  Cloud(
    title~ : String,
    name~ : String,
    label~ : String,
    error~ : String?,
    busy~ : Bool,
    on_input~ : (String) -> @cmd.Cmd,
    confirm_label~ : String,
    can_confirm~ : Bool,
  )
}

///|
pub fn view(
  locale~ : @i18n.Locale = English,
  emit : @cmd.Emit[Msg],
  picker : Input?,
  location? : @html.Html,
) -> @html.Html {
  if @mobile_shell.owns(ProjectPicker) {
    return @html.nothing
  }
  @rui.dialog(
    id="project-picker-dialog",
    class=if picker is Some(Cloud(..)) {
      "dialog-size-medium dialog-scroll-layout picker-cloud"
    } else {
      "dialog-size-medium dialog-scroll-layout"
    },
    close_label=ui(locale, ClosePicker),
    on_close=_ => emit(Close),
    attrs=@html.Attrs::build().aria_labelledby("project-picker-title"),
    match picker {
      None => []
      Some(Folders(state)) => picker_contents(locale, emit, state, location)
      Some(
        Cloud(
          title~,
          name~,
          label~,
          error~,
          busy~,
          on_input~,
          confirm_label~,
          can_confirm~,
        ),
      ) =>
        [
          picker_header(title),
          @html.div(class="dialog-scroll-body dialog-content", [
            @rui.input(
              id="cloud-project-name",
              value=name,
              autofocus=true,
              placeholder=label,
              on_input~,
              attrs=@html.Attrs::build()
                .aria_label(label)
                .data_set("focus-owner", "")
                .disabled(busy)
                .on_keydown(event => {
                  if !event.is_composing() && event.key() == "Enter" {
                    event.prevent_default()
                    emit(Confirm)
                  } else {
                    @cmd.none
                  }
                }),
            ),
            if error is Some(message) {
              @html.div(
                class="form-row-description danger",
                style=["margin-top:var(--space-3)"],
                attrs=@html.Attrs::build().role("alert"),
                message,
              )
            } else {
              @html.nothing
            },
          ]),
          picker_footer(locale~, emit, confirm_label, can_confirm),
        ]
    },
  )
}

///|
fn picker_header(title : String, subtitle? : String) -> @html.Html {
  @rui.dialog_header([
    @rui.dialog_title(id="project-picker-title", title),
    if subtitle is Some(text) {
      @html.div(class="picker-subtitle", text)
    } else {
      @html.nothing
    },
  ])
}

///|
fn picker_contents(
  locale : @i18n.Locale,
  emit : @cmd.Emit[Msg],
  picker : State,
  location : @html.Html?,
) -> Array[@html.Html] {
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
      picker_row(
        name.to_string(),
        @icons.icon(@icons.icon_folder),
        attrs=row_attrs,
        selected~,
        disabled=picker.loading,
        on_click=emit(Navigate(target)),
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
  [
    picker_header(
      ui(locale, AddProjectTitle),
      subtitle=ui(locale, ChooseFolder),
    ),
    @html.div(
      class="picker-content dialog-scroll-body dialog-content",
      [
        ..match location {
          Some(control) => [control]
          None => []
        },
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
      ],
    ),
    picker_footer(
      locale~,
      emit,
      ui(locale, AddProjectLabel),
      can_create,
      location=current_location(locale~, picker),
    ),
  ]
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
      @html.button(
        class="picker-path-editor-cancel",
        type_="button",
        title=ui(locale, CancelPathEditing),
        on_click=emit(CancelPathEdit),
        attrs=@html.Attrs::build().aria_label(ui(locale, CancelPathEditing)),
        @icons.icon(@icons.icon_close),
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
    @html.button(
      class="picker-create-cancel",
      type_="button",
      disabled=picker.loading,
      on_click=emit(CancelCreateFolder),
      ui(locale, CancelLabel),
    ),
    @html.button(
      class="picker-create-submit",
      type_="button",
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
  locale~ : @i18n.Locale = English,
  emit : @cmd.Emit[Msg],
  label : String,
  can_confirm : Bool,
  location? : @html.Html,
) -> @html.Html {
  @rui.dialog_footer(class="picker-footer", [
    location.unwrap_or(@html.nothing),
    @html.div(class="picker-actions", [
      @rui.button(
        variant=Outline,
        on_click=@dialog.close("project-picker-dialog"),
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
