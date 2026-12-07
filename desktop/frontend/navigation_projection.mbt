///|
fn Model::navigation_location(self : Model) -> @routes.Location? {
  let device = self.console.page_device
  let target : @routes.Target = if self.cloud_draft_identity()
    is Some(@interop.Cloud(account~, session=id)) {
    // The landing draft can be recreated after a reload at /cloud.
    if self.navigation.location is Some({ target: Cloud, .. }) {
      Cloud
    } else {
      CloudDraft(account=Some(account), id~)
    }
  } else if self.cloud_identity() is Some(@interop.Cloud(account~, session~)) {
    CloudSession(account=Some(account), session~)
  } else if self.cloud_selected() {
    Cloud
  } else if self.host_selection() is Some(selection) &&
    self.loading_conversation is Some(_) {
    Session(selection.session)
  } else if self.active_conversation() is Some(conv) {
    if conv.has_begun() ||
      self
      .focused_device()
      .map_or(false, dev => {
        dev.sessions.any(item => item.id == conv.session_id) ||
        dev.archived.any(item => item.id == conv.session_id)
      }) {
      Session(conv.session_id)
    } else if conv.draft_addressed || !conv.draft_empty() {
      ChatDraft(conv.session_id)
    } else {
      ChatNew
    }
  } else {
    ChatNew
  }
  match target {
    Cloud | CloudSession(..) | CloudDraft(..) => Some({ device: None, target, })
    _ => if device is Some(_) { Some({ device, target, }) } else { None }
  }
}

///|
fn navigation_screen(_target : @routes.Target) -> Screen {
  Chat
}

///|
/// A different work destination cancels the pending draft's project adoption.
fn Model::project_adoption_at(
  _self : Model,
  _location : @routes.Location,
) -> ProjectAdoption? {
  None
}
