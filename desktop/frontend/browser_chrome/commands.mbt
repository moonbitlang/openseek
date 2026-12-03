// Native browser view and window-control host commands over the bridge-local
// ordered lane (`ChannelId::Local`), plus DOM pane-measurement and link helpers.

///|
const BrowserPaneId = "browser-pane"

///|
#derive(Eq, Debug)
pub(all) enum WindowMsg {
  ToggleMaximized
  OpenDevTools
  Close
}

///|
pub(all) enum HostEvent {
  Preview(@preview.Msg)
  OpenRequested(request~ : String, session~ : String, url~ : String)
  CloudOpenRequested(
    account~ : String,
    request~ : String,
    session~ : String,
    url~ : String,
  )
  JobRequested(session~ : String, job~ : String, generation~ : String)
}

///|
/// One ordered bridge-local op. Omitting `on_error` makes best-effort geometry
/// calls fail silently; ordering prevents Proton from inverting sequences such
/// as create-then-place or bounds-before-visibility.
fn[Payload : ToJson] ordered_op(
  command : @commands.Command[Payload, @protocol.EmptyReply],
  payload : Payload,
  on_error? : @cmd.Emit[String],
) -> @cmd.Cmd {
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let _ : @protocol.EmptyReply = @interop.bridge_request_in_order(
        @interop.ChannelId::Local,
        command,
        payload,
      ) catch {
        error => {
          if on_error is Some(on_error) {
            scheduler.add(on_error(@interop.bridge_error_text(error)))
          }
          return
        }
      }
    })
    |> ignore
  })
}

///|
pub fn open_view(
  on_error~ : @cmd.Emit[String],
  id~ : Int32,
  url~ : String,
  dark~ : Bool,
  owner~ : @interop.ConversationKey?,
  request? : String,
) -> @cmd.Cmd {
  ordered_op(
    @commands.browser_open,
    { id, url, dark, session: owner.map(owner => owner.session), request, },
    on_error~,
  )
}

///|
pub fn navigate_view(
  on_error~ : @cmd.Emit[String],
  id~ : Int32,
  url~ : String,
  dark~ : Bool,
  owner~ : @interop.ConversationKey?,
) -> @cmd.Cmd {
  ordered_op(
    @commands.browser_navigate,
    {
      id,
      url,
      dark,
      session: owner.map(owner => owner.session),
      request: None,
    },
    on_error~,
  )
}

///|
fn set_theme(id~ : Int32, dark~ : Bool) -> @cmd.Cmd {
  ordered_op(@commands.browser_set_theme, { id, dark, })
}

///|
/// Theme every native page that already has a URL, including parked strips.
pub fn set_theme_for_pages(preview : @preview.State, dark~ : Bool) -> @cmd.Cmd {
  @cmd.batch(
    [
      for id, page in preview.pages if page.url is Some(_) => {
        set_theme(id~, dark~)
      }
    ],
  )
}

///|
pub fn reload_page(on_error~ : @cmd.Emit[String], id~ : Int32) -> @cmd.Cmd {
  ordered_op(@commands.browser_reload, { id, }, on_error~)
}

///|
pub fn preview_view(
  on_error~ : @cmd.Emit[String],
  id~ : Int32,
  path~ : String,
  root~ : String?,
  dark~ : Bool,
  session~ : String?,
) -> @cmd.Cmd {
  ordered_op(
    @commands.browser_preview,
    { id, path, root, dark, session, },
    on_error~,
  )
}

///|
pub fn apply_language(
  on_error~ : @cmd.Emit[String],
  language~ : String?,
) -> @cmd.Cmd {
  ordered_op(@commands.app_language_apply, { language, }, on_error~)
}

///|
fn set_visible(id~ : Int32, visible~ : Bool) -> @cmd.Cmd {
  ordered_op(@commands.browser_set_visible, { id, visible, })
}

///|
fn capture_element(
  dispatch : @cmd.Emit[Msg],
  payload : @protocol.BrowserPickPayload,
) -> @cmd.Cmd {
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let result : Result[@protocol.BrowserPickReply, String] = Ok(
        @interop.bridge_request(Local, @commands.browser_pick_element, payload),
      ) catch {
        error => Err(@interop.bridge_error_text(error))
      }
      scheduler.add(
        dispatch(Annotation(Picked(request=payload.request, result))),
      )
    })
    |> ignore
  })
}

///|
fn cancel_capture(id~ : Int32, request~ : String) -> @cmd.Cmd {
  ordered_op(@commands.browser_cancel_pick, { id, request, })
}

///|
pub fn window_command(
  on_error~ : @cmd.Emit[String],
  msg : WindowMsg,
  is_desktop~ : Bool,
) -> @cmd.Cmd {
  match msg {
    ToggleMaximized if is_desktop =>
      ordered_op(@commands.app_toggle_maximized, @protocol.NoPayload, on_error~)
    Close if is_desktop =>
      ordered_op(@commands.app_close_window, @protocol.NoPayload, on_error~)
    OpenDevTools =>
      ordered_op(@commands.app_open_devtools, @protocol.NoPayload, on_error~)
    _ => @cmd.none
  }
}

///|
/// The browser pane's CSS-pixel rectangle (logical view bounds at 100% zoom).
fn browser_pane_rect() -> @preview.Rect? {
  guard @dom.document().get_element_by_id(BrowserPaneId).to_option()
    is Some(element) else {
    return None
  }
  let rect = element.get_bounding_client_rect()
  Some({
    x: rect.get_x().to_int(),
    y: rect.get_y().to_int(),
    width: rect.get_width().to_int(),
    height: rect.get_height().to_int(),
  })
}

///|
pub fn measure_pane(dispatch : @cmd.Emit[Msg]) -> @cmd.Cmd {
  @cmd.custom_cmd(
    scheduler => {
      if browser_pane_rect() is Some(rect) {
        scheduler.add(dispatch(PaneMeasured(rect~)))
      }
    },
    kind=@cmd.after_render,
  )
}

///|
let browser_pane_watched : Ref[Bool] = Ref(false)

///|
/// Watch the pane and `.content` once so both direct resizes and sliding
/// sidebar shifts re-report the pane rectangle.
fn watch_pane(dispatch : @cmd.Emit[Msg]) -> @cmd.Cmd {
  @cmd.custom_cmd(
    scheduler => {
      guard !browser_pane_watched.val else { return }
      guard @dom.document().get_element_by_id(BrowserPaneId).to_option()
        is Some(element) else {
        return
      }
      guard @interop.js_prop(@js.globalThis, "ResizeObserver") is Some(ctor) else {
        return
      }
      browser_pane_watched.val = true
      let on_resize = (_entries : @js.Value) => {
        if browser_pane_rect() is Some(rect) {
          scheduler.add(dispatch(PaneMeasured(rect~)))
        }
      }
      let observer : @js.Value = ctor.new([@js.Value::cast_from(on_resize)])
      let _ : @js.Value = observer.apply_with_string("observe", [
        @js.Value::cast_from(element),
      ])
      if @dom.document().query_selector(".content").to_option() is Some(content) {
        let _ : @js.Value = observer.apply_with_string("observe", [
          @js.Value::cast_from(content),
        ])
      }
    },
    kind=@cmd.after_render,
  )
}

///|
pub fn focus_address() -> @cmd.Cmd {
  @cmd.custom_cmd(
    _ => {
      if @dom.document().get_element_by_id(@preview.AddressInputId).to_option()
        is Some(element) &&
        element.to_html_element() is Some(element) {
        element.focus()
      }
    },
    kind=@cmd.after_render,
  )
}

///|
/// Open an allowlisted link via the browser's own navigation surface (for
/// non-desktop browser consoles without the Proton-local system opener).
pub fn open_browser_link(url : String) -> @cmd.Cmd {
  @cmd.custom_cmd(_ => {
    guard resolve_browser_url(url) is Ok((href, protocol)) else { return }
    guard protocol == "mailto:" || protocol == "http:" || protocol == "https:" else {
      return
    }
    let anchor = @dom.document().create_element("a")
    anchor.set_attribute("href", href)
    if protocol != "mailto:" {
      anchor.set_attribute("target", "_blank")
      anchor.set_attribute("rel", "noopener noreferrer")
    }
    if anchor.to_html_element() is Some(element) {
      element.click()
    }
  })
}

///|
pub fn open_external_link(
  on_error~ : @cmd.Emit[String],
  url : String,
) -> @cmd.Cmd {
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      ignore(
        @interop.bridge_request(
          @interop.ChannelId::Local,
          @commands.shell_open_external,
          { url, },
        ) catch {
          error => {
            scheduler.add(on_error(@interop.bridge_error_text(error)))
            return
          }
        },
      )
    })
    |> ignore
  })
}

///|
pub fn resolve_browser_url(url : String) -> Result[(String, String), String] {
  let base : String = @js.Value::cast_from(@dom.document()).get_with_string(
    "baseURI",
  )
  @base_browser.resolve_url(url, base~)
}

///|
/// Apply UI policy to a decoded window-local `browser.event` notification.
pub fn classify_event(payload : @protocol.BrowserEventPayload) -> HostEvent? {
  match payload {
    CloudOpenRequested(account~, request~, session~, url~) =>
      Some(CloudOpenRequested(account~, request~, session~, url~))
    OpenRequested(request~, session~, url~) =>
      Some(OpenRequested(request~, session~, url~))
    JobRequested(session~, job~, generation~) =>
      Some(JobRequested(session~, job~, generation~))
    Navigated(id~, url~) => Some(Preview(@preview.Msg::Navigated(id~, url~)))
    LoadingChanged(id~, loading~) =>
      Some(Preview(@preview.Msg::LoadingChanged(id~, loading~)))
    TitleUpdated(id~, title~) =>
      Some(Preview(@preview.Msg::TitleUpdated(id~, title~)))
    // CEF reports ERR_ABORTED when a load is superseded.
    LoadFailed(code=-3, ..) => None
    // Renderer termination codes are not navigation errors: keep even -3.
    LoadFailed(id~, url~, text~, ..)
    | RendererProcessTerminated(id~, url~, text~, ..) =>
      Some(Preview(@preview.Msg::LoadFailed(id~, url~, text~)))
  }
}
