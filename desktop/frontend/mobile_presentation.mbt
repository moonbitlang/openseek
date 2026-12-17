///|
#derive(Eq)
priv struct MobilePresentation {
  kind : String
  page : String?
  account_epoch : Int32
  transcript_visible : Bool
}

///|
fn Model::mobile_presentation(self : Model) -> MobilePresentation {
  let (kind, page) = if self.native_sheet() is Some(sheet) {
    sheet.presentation()
  } else if !self.native_toolbar_uncovered() ||
    (self.schedules_dialog_open && !self.native_schedules()) ||
    self.github_import is Some({ native_open: true, .. }) ||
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
  } else if self.sidebar_tool_dialog_open() || self.select_menu is Some(_) {
    ("web", None)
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
priv suberror MobilePresentationUpdate {
  MobilePresentationUpdate(MobilePresentation)
}

///|
fn Model::mobile_presentation_subscription(self : Model) -> @sub.Sub {
  @crash_page.until_crash(
    "mobile-presentation",
    MobilePresentationUpdate(self.mobile_presentation()),
    (payload, _) => {
      guard payload is MobilePresentationUpdate(initial) else { return None }
      let mut current = initial
      let mut covered = false
      fn publish() {
        let (kind, page) = if covered {
          ("web", None)
        } else {
          (current.kind, current.page)
        }
        @mobile_shell.present(
          kind,
          page,
          current.account_epoch,
          transcript_visible=current.transcript_visible,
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
