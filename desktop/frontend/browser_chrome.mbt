// Root-shell adapter for `desktop/frontend/browser_chrome`: wires host error
// toasts, dock-owned tab creation/reuse, and composer annotation attachment.

///|
using @cmd {trait Scheduler}

///|
fn open_external_link(dispatch : @cmd.Emit[Msg], url : String) -> @cmd.Cmd {
  @browser_chrome.open_external_link(
    on_error=dispatch.map(msg => HostActionFailed(msg)),
    url,
  )
}

///|
fn open_browser_tab(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  owner : @interop.ConversationKey?,
  url? : String,
  request? : String,
  cloud_preview~ : Bool = false,
) -> (@cmd.Cmd, Model) {
  let target_owner = owner
    .map(owner => @interop.Host(owner))
    .unwrap_or(model.dock_owner())
  let (id, model) = model.add_browser_tab(target_owner, url?, cloud_preview~)
  let cmd = if url is Some(url) {
    @browser_chrome.open_view(
      on_error=dispatch.map(msg => HostActionFailed(msg)),
      id~,
      url~,
      dark=model.display.theme.is_dark(model.system_dark),
      owner~,
      request?,
    )
  } else {
    @cmd.none
  }
  (cmd, model)
}

///|
fn Model::add_browser_tab(
  self : Model,
  owner : @interop.ConversationIdentity,
  url? : String,
  resolve_picker~ : Bool = false,
  cloud_preview~ : Bool = false,
) -> (Int32, Model) {
  let (preview, id) = @preview.open_page(self.preview, url?, cloud_preview~)
  let dock = self.dock_state_for(owner)
  let dock = if resolve_picker && dock.active is Some(FilePicker) {
    @dock.resolve_pick(dock, Browser(id~))
  } else {
    @dock.open_browser(dock, id)
  }
  let on_screen = owner == self.dock_owner()
  (
    id,
    {
      ..self.with_dock_state_for(owner, dock),
      preview,
      right_panel_open: self.right_panel_open || (on_screen && url is Some(_)),
      right_panel_menu_open: self.right_panel_menu_open && !on_screen,
    },
  )
}

///|
fn browser_event_msg(payload : @protocol.BrowserEventPayload) -> Msg? {
  match @browser_chrome.classify_event(payload) {
    None => None
    Some(Preview(msg)) => Some(Preview(msg))
    Some(OpenRequested(request~, session~, url~)) =>
      Some(BrowserOpenRequested(request~, session~, url~))
    Some(CloudOpenRequested(account~, request~, session~, url~)) =>
      Some(CloudBrowserOpenRequested(account~, request~, session~, url~))
    Some(JobRequested(session~, job~, generation~)) =>
      Some(BrowserJobRequested(session~, job~, generation~))
  }
}

///|
fn attach_browser_annotation(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  owner~ : @interop.ConversationIdentity,
  codex~ : Bool,
  element~ : @protocol.BrowserElement,
) -> (@cmd.Cmd, Model) {
  let mention : @composer.Mention = {
    ref_: BrowserAnnotation(element~),
    range: None,
  }
  if owner is @interop.Cloud(..) {
    guard model.composer_input().quote_target() is Some(identity) &&
      identity.owner == owner else {
      return (@cmd.none, model)
    }
    return (
      dispatch(
        ComposerReply({
          identity,
          content: @composer.Annotation(mention),
          images: [],
          send: false,
          accepted: @cmd.none,
          declined: @cmd.none,
        }),
      ),
      model,
    )
  }
  let model = if codex {
    { ..model, codex: model.codex.with_browser_annotation(mention), }
  } else if model.active_conversation() is Some(conv) {
    let draft : @composer.Draft = {
      task: conv.task,
      mentions: conv.mentions,
      images: conv.images,
    }
    model.replace_conversation({
      ..conv,
      mentions: draft.with_mention(mention).mentions,
    })
  } else {
    return (@cmd.none, model)
  }
  (@composer.focus_message_end(), model)
}

///|
/// Delegate a browser-chrome message and run any root effect it requests,
/// computing root-derived inputs only for variants that consume them.
fn apply_browser_chrome(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  msg : @browser_chrome.Msg,
) -> (@cmd.Cmd, Model) {
  let active_browser = if msg
    is (AddressEdited(_)
    | NavigateSubmitted
    | Back
    | Forward
    | Reload
    | OpenExternal
    | Annotation(Start)) {
    @dock.active_browser(model.dock_state())
  } else {
    None
  }
  let desired = if msg is (PaneMeasured(_) | Annotation(Picked(_, ..))) {
    desired_browser_view(model)
  } else {
    None
  }
  let owner = if msg is (NavigateSubmitted | Annotation(Start | Picked(_, ..))) {
    Some(model.dock_owner())
  } else {
    None
  }
  let can_compose = if msg is Annotation(Start) && owner is Some(owner) {
    !owner.session().is_empty() &&
    (!(owner is @interop.Cloud(..)) || model.cloud.can_compose(owner.session()))
  } else {
    false
  }
  let (cmd, browser_chrome, preview, effect) = model.browser_chrome.update(
    dispatch.map(m => Browser(m)),
    msg,
    preview=model.preview,
    active_browser?,
    desired?,
    is_desktop=model.is_desktop,
    dark=model.display.theme.is_dark(model.system_dark),
    owner?,
    codex=model.screen is Codex,
    can_compose~,
  )
  let next = if physical_equal(browser_chrome, model.browser_chrome) &&
    physical_equal(preview, model.preview) {
    model
  } else {
    { ..model, browser_chrome, preview, }
  }
  match effect {
    None => (cmd, next)
    Some(NotifyError(message)) => {
      let (notify_cmd, notified) = next.notify_error(dispatch, message)
      (@cmd.batch([cmd, notify_cmd]), notified)
    }
    Some(BeginEditorNavigation) => (cmd, next.begin_editor_navigation())
    Some(AttachAnnotation(owner~, codex~, element~)) => {
      let (attach_cmd, attached) = attach_browser_annotation(
        dispatch,
        next,
        owner~,
        codex~,
        element~,
      )
      (@cmd.batch([cmd, attach_cmd]), attached)
    }
  }
}

///|
fn open_user_link(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  url : String,
  cloud_preview~ : Bool = false,
) -> (@cmd.Cmd, Model) {
  if !model.is_desktop {
    (@browser_chrome.open_browser_link(url), model)
  } else if model.management_dialog is None && @preview.is_web_url(url) {
    let model = model.begin_editor_navigation()
    // Scan only this conversation's strip so a parked tab cannot shadow it.
    let reuse = for tab in model.dock_state().tabs {
      if tab is Browser(id~) &&
        @preview.page(model.preview, id) is Some(page) &&
        page.url is Some(page_url) &&
        page_url == url &&
        page.cloud_preview == cloud_preview {
        break Some(id)
      }
    } nobreak {
      None
    }
    match reuse {
      Some(id) =>
        // Re-navigate on reuse because the native view may have drifted or been
        // swept by a reload; drop placement so sync re-measures and shows it.
        (
          @browser_chrome.navigate_view(
            on_error=dispatch.map(m => HostActionFailed(m)),
            id~,
            url~,
            dark=model.display.theme.is_dark(model.system_dark),
            owner=model.dock_owner().host(),
          ),
          {
            ..model,
            preview: @preview.navigate(model.preview, id, url),
            browser_chrome: model.browser_chrome.reset_pane_for_reuse(id),
            right_panel_open: true,
            right_panel_menu_open: false,
          }.with_dock_state(@dock.open_browser(model.dock_state(), id)),
        )
      None =>
        open_browser_tab(
          dispatch,
          model,
          model.dock_owner().host(),
          url~,
          cloud_preview~,
        )
    }
  } else {
    (open_external_link(dispatch, url), model)
  }
}
