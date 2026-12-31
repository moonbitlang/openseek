///|
#derive(Eq)
priv struct MobilePresentation {
  kind : String
  page : String?
  account_epoch : Int32
  transcript_visible : Bool
}

///|
fn Model::mobile_presentation(
  self : Model,
  review~ : Bool = false,
) -> MobilePresentation {
  let inline = @mobile_shell.owns(InlineSurfaces)
  let workspace = @mobile_shell.owns(WorkspacePanel) &&
    self.file_panel_visible()
  let (kind, page) = if @mobile_shell.owns(ProjectPicker) &&
    self.project_picker is Some(_) {
    ("projectPicker", None)
  } else if self.native_sheet() is Some(sheet) {
    sheet.presentation()
  } else if !self.native_toolbar_uncovered() {
    ("web", None)
  } else if self.native_incompatible_tool() {
    ("none", None)
  } else if (self.schedules_dialog_open && !self.native_schedules()) ||
    self.right_panel_menu_open ||
    self.git_details_open {
    ("web", None)
  } else if self.native_schedules() {
    (
      "schedules",
      Some(if self.schedules.form is Some(_) { "edit" } else { "list" }),
    )
  } else if self.skills_dialog_open && @mobile_shell.owns(Skills) {
    (
      "skills",
      Some(if self.skills_detail_dialog_open() { "detail" } else { "list" }),
    )
  } else if self.settings_navigation_page() is Some(page) &&
    @mobile_shell.owns(SettingsNavigation) {
    ("settings", Some(page))
  } else if self.sidebar_tool_dialog_open() {
    ("web", None)
  } else if inline && self.inline_kind(review) is Some(kind) {
    ("inlineSurfaces", Some(kind))
  } else if self.select_menu is Some(_) {
    ("web", None)
  } else if workspace {
    (
      "workspacePanel",
      self.dock_state().active.map(tab => self.workspace_tab_kind(Some(tab))),
    )
  } else if @mobile_shell.owns(Overview) &&
    self.overview_open &&
    self.transcript_slot() is Some(_) &&
    !self.file_panel_visible() &&
    !self.terminal_panel_visible() {
    ("overview", None)
  } else {
    ("none", None)
  }
  {
    kind,
    page,
    account_epoch: self.account_epoch,
    transcript_visible: self.transcript_is_visible(),
  }
}

///|
priv struct NativeSurface {
  fields : Map[String, Json]
  form : @mobile_shell.Form[Msg]
}

///|
priv suberror NativeSurfaceUpdate {
  NativeSurfaceUpdate(Model)
}

///|
/// Keep the same token for unchanged foreground controls, but not across owners.
fn Model::surface_subscription(
  self : Model,
  emit : @cmd.Emit[Msg],
  key : String,
  endpoint : @mobile_shell.Endpoint[@mobile_shell.Control],
  project : (Model) -> NativeSurface?,
) -> @sub.Sub {
  let domain = endpoint.domain
  @crash_page.until_crash(key, NativeSurfaceUpdate(self), (payload, scheduler) => {
    guard payload is NativeSurfaceUpdate(initial) else { return None }
    let mut current = initial
    let mut visible = false
    let mut active : (String, NativeSurface)? = None
    fn refresh(replace : Bool) {
      let next = if visible { project(current) } else { None }
      guard next is Some(surface) else {
        if active is Some(_) {
          @mobile_shell.state(domain, Json::null())
        }
        active = None
        return
      }
      if !replace &&
        active is Some((token, previous)) &&
        previous.fields == surface.fields {
        active = Some((token, surface))
        return
      }
      let token = @repo_uuid.mint()
      active = Some((token, surface))
      let fields = surface.fields.copy()
      fields["token"] = Json::string(token)
      @mobile_shell.state(domain, Json::object(fields))
    }
    let stop = endpoint.bind(
      (command, finish) => {
        guard active is Some((token, surface)) &&
          command.token == token &&
          surface.form.resolve(command.id, command.value) is Some(msg) else {
          return false
        }
        let owner = current
        scheduler.add(
          emit(
            MobileAction(
              model => {
                active is Some((published, _)) &&
                published == token &&
                @mobile_shell.allows(domain) &&
                model.same_surface_owner(owner)
              },
              msg,
              finish,
            ),
          ),
        )
        true
      },
      on_visibility=shown => {
        visible = shown
        refresh(true)
      },
    )
    Some({
      unload: _ => {
        stop()
        visible = false
        refresh(true)
      },
      update_tagger: payload => {
        if payload is NativeSurfaceUpdate(next) {
          let replace = !next.same_surface_owner(current)
          current = next
          if visible {
            refresh(replace)
          }
        }
      },
    })
  })
}

///|
fn Model::same_surface_owner(self : Model, other : Model) -> Bool {
  self.account_epoch == other.account_epoch &&
  self.chat_navigation_generation == other.chat_navigation_generation &&
  self.dock_owner() == other.dock_owner()
}

///|
priv suberror MobilePresentationUpdate {
  MobilePresentationUpdate(MobilePresentation)
}

///|
fn Model::mobile_presentation_subscription(
  self : Model,
  review~ : Bool = false,
) -> @sub.Sub {
  @crash_page.until_crash(
    "mobile-presentation",
    MobilePresentationUpdate(self.mobile_presentation(review~)),
    (payload, _) => {
      guard payload is MobilePresentationUpdate(initial) else { return None }
      let mut current = initial
      let mut covered = false
      fn publish() {
        // File dialogs block commands via allows() without replacing the viewer.
        let workspace_overlay = covered &&
          @mobile_shell.is_file_workspace(current.kind, current.page)
        let (kind, page) = if covered && !workspace_overlay {
          ("web", None)
        } else {
          (current.kind, current.page)
        }
        @mobile_shell.present(
          kind,
          page,
          current.account_epoch,
          transcript_visible=current.transcript_visible,
          workspace_overlay~,
        )
      }
      let stop = @mobile_shell.observe_web_overlay(next => {
        covered = next
        publish()
      })
      publish()
      Some({
        unload: _ => stop(),
        update_tagger: payload => {
          if payload is MobilePresentationUpdate(next) && next != current {
            current = next
            publish()
          }
        },
      })
    },
  )
}
