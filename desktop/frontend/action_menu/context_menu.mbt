// Content regions resolve their own right-click targets. The shared menu is a
// sibling overlay, never an ancestor of application content or editable controls.

///|
#derive(Eq)
pub(all) enum ClientPlatform {
  Web
  MacOS
  Windows
  Linux
}

///|
#derive(Eq)
pub(all) struct ContextInput {
  platform : ClientPlatform
  scope : String
  // Whether ordinary web links have a visible in-app Browser destination on
  // the current screen. This is a screen capability, not a platform fact.
  open_web_links_in_app : Bool
  // Reveal is intentionally local-window-only. A browser or a Desktop viewing
  // a remote host must not unexpectedly open a file manager on another device.
  reveal_files : Bool
  preview_files : Bool
  share_files : Bool
  download_files : Bool
  downloading : Bool
}

///|
pub(all) struct ContextActions {
  open_link : (String) -> @cmd.Cmd
  open_external_link : (String) -> @cmd.Cmd
  open_file : (String) -> @cmd.Cmd
  open_workspace_file : (String) -> @cmd.Cmd
  reveal_file : (String) -> @cmd.Cmd
  share_file : (String) -> @cmd.Cmd
  preview_file : (String) -> @cmd.Cmd
  download_file : (String) -> @cmd.Cmd
}

///|
#derive(Eq)
priv enum ContextTarget {
  NoTarget
  WebLink(String)
  EmailLink(url~ : String, address~ : String)
  FileLink(String, workspace_file~ : String?, workspace_dir~ : String?)
}

///|
#derive(Eq)
priv struct ContextOpen {
  request : ContextTarget
  x : Int32
  y : Int32
}

///|
const ContentContextEvent : String = "openseek-content-context-open"

///|
fn event_element(event : @dom.Event) -> @dom.Element? {
  match event.target().to_element() {
    Some(element) => Some(element)
    None => event.target().to_node().bind(node => node.get_parent_element())
  }
}

///|
fn element_context(
  element : @dom.Element,
  region : @dom.Element,
  links~ : Bool,
) -> ContextTarget {
  if element.closest("[data-context-file]") is Some(file) &&
    region.contains(file.as_node()) &&
    file.get_attribute("data-context-file") is Some(path) {
    return FileLink(
      path,
      workspace_file=file
        .get_attribute("data-context-workspace-file")
        .filter(path => !path.is_empty()),
      workspace_dir=file
        .get_attribute("data-context-workspace-dir")
        .filter(path => !path.is_empty()),
    )
  }
  guard links &&
    element.closest("a[href]") is Some(anchor) &&
    region.contains(anchor.as_node()) &&
    !anchor.has_attribute("download") else {
    return NoTarget
  }
  match anchor_protocol(anchor).to_lower() {
    "http:" | "https:" => WebLink(anchor_href(anchor))
    "mailto:" => {
      let href = anchor.get_attribute("href").unwrap_or(anchor_href(anchor))
      let raw = href[7:].split("?").next().unwrap_or(href[7:])
      let address = @uri.decode_component(raw)
      EmailLink(url=anchor_href(anchor), address~)
    }
    _ => NoTarget
  }
}

///|
fn context_keyboard_anchor(element : @dom.Element) -> (Int32, Int32) {
  let rect = if browser_selection().to_option() is Some(selection) &&
    selection.count() > 0 {
    let rect = selection.range(0).bounds()
    if rect.get_width() > 0 || rect.get_height() > 0 {
      rect
    } else {
      element.get_bounding_client_rect()
    }
  } else {
    element.get_bounding_client_rect()
  }
  (rect.get_left().round().to_int(), rect.get_bottom().round().to_int())
}

///|
fn context_editable(element : @dom.Element) -> Bool {
  element.closest("input, textarea, select, [contenteditable]") is Some(control) &&
  control.get_attribute("contenteditable") != Some("false")
}

///|
fn context_item(
  label : String,
  title : String,
  icon : @html.Html,
  command : @cmd.Cmd,
  enabled~ : Bool = true,
) -> Entry {
  Action({
    label,
    title,
    icon: Some(icon),
    enabled,
    destructive: false,
    command,
  })
}

///|
priv struct ContentMenu {
  entries : Array[Entry]
  copy_label : String
  copy_title : String
  text : String
}

///|
fn ContentMenu::web(self : ContentMenu, locale : @i18n.Locale) -> Definition {
  let copy = context_item(
    self.copy_label,
    self.copy_title,
    @icons.icon_copy(),
    @clipboard.copy(Text(self.text)),
  )
  let entries : Array[Entry] = if self.entries.is_empty() {
    [copy]
  } else {
    [..self.entries, Separator, copy]
  }
  { label: ui(locale, ContextMenu), entries, }
}

///|
fn reveal_label(
  locale~ : @i18n.Locale = English,
  platform : ClientPlatform,
) -> String? {
  match platform {
    MacOS => Some(ui(locale, ShowFinder))
    Windows => Some(ui(locale, ShowExplorer))
    Linux => Some(ui(locale, ShowFolder))
    Web => None
  }
}

///|
fn context_definition(
  locale~ : @i18n.Locale = English,
  input : ContextInput,
  request : ContextTarget,
  actions : ContextActions,
) -> ContentMenu? {
  let navigation : Array[Entry] = []
  let (copy_label, copy_title, text) = match request {
    NoTarget => return None
    WebLink(url) => {
      if input.platform is Web {
        let label = ui(
          locale,
          if @mobile_shell.owns(ContextMenu) {
            OpenLabel
          } else {
            OpenNewTab
          },
        )
        navigation.push(
          context_item(
            label,
            label,
            @icons.icon_link_external(),
            (actions.open_link)(url),
          ),
        )
      } else {
        if input.open_web_links_in_app {
          navigation.push(
            context_item(
              ui(locale, OpenLabel),
              ui(locale, OpenLabel),
              @icons.icon_browser(),
              (actions.open_link)(url),
            ),
          )
        }
        navigation.push(
          context_item(
            ui(locale, OpenDefaultBrowser),
            ui(locale, OpenSystemBrowser),
            @icons.icon_link_external(),
            (actions.open_external_link)(url),
          ),
        )
      }
      (ui(locale, CopyLink), ui(locale, CopyLinkAddress), url)
    }
    EmailLink(url~, address~) => {
      navigation.push(
        context_item(
          ui(locale, OpenLabel),
          ui(locale, OpenEmail),
          @icons.icon_link_external(),
          (actions.open_link)(url),
        ),
      )
      (ui(locale, CopyEmail), ui(locale, CopyEmailHint), address)
    }
    FileLink(path, workspace_file~, workspace_dir~) => {
      let is_cloud_dir = workspace_file is None &&
        workspace_dir.map_or(false, uri => uri.has_prefix("openseek-cloud://"))
      if !is_cloud_dir {
        let open_command = match workspace_file {
          Some(uri) if uri.has_prefix("openseek-cloud://") ||
            uri.has_prefix("openseek://") => (actions.open_workspace_file)(uri)
          _ =>
            match workspace_dir {
              Some(uri) if uri.has_prefix("openseek://") =>
                (actions.open_workspace_file)(uri)
              _ => (actions.open_file)(path)
            }
        }
        navigation.push(
          context_item(
            ui(locale, OpenLabel),
            ui(locale, OpenFile),
            @icons.icon_file(),
            open_command,
          ),
        )
      }
      let lower = path.to_lower()
      let cloud_artifact = input.download_files &&
        workspace_file.map_or(false, file => {
          file.has_prefix("openseek-cloud-artifact:") ||
          (
            @workspace_file_ref.parse(
              @workspace_file_ref.FenceLanguage,
              file,
              closed=true,
            )
            is Some(reference) &&
            reference.artifact_path() is Some(_)
          )
        })
      if input.preview_files &&
        !cloud_artifact &&
        workspace_file is Some(file) &&
        (lower.has_suffix(".html") || lower.has_suffix(".htm")) {
        navigation.push(
          context_item(
            ui(locale, PreviewFile),
            ui(locale, PreviewFile),
            @icons.icon_eye(),
            (actions.preview_file)(file),
          ),
        )
      }
      if input.reveal_files &&
        reveal_label(locale~, input.platform) is Some(label) {
        let reveal_target = match workspace_file {
          Some(uri) if uri.has_prefix("openseek://") => uri
          _ =>
            match workspace_dir {
              Some(uri) if uri.has_prefix("openseek://") => uri
              _ => path
            }
        }
        navigation.push(
          context_item(
            label,
            label,
            @icons.icon_folder_opened(),
            (actions.reveal_file)(reveal_target),
          ),
        )
      }
      if input.share_files && workspace_file is Some(path) {
        navigation.push(
          context_item(
            ui(locale, ShareFile),
            ui(locale, ShareFile),
            @icons.icon_link(),
            (actions.share_file)(path),
          ),
        )
      }
      if input.download_files && workspace_file is Some(path) {
        navigation.push(
          context_item(
            ui(locale, DownloadToLocal),
            ui(locale, DownloadToLocal),
            @icons.icon_arrow_down(),
            (actions.download_file)(path),
            enabled=!input.downloading,
          ),
        )
      }
      (ui(locale, CopyPath), ui(locale, CopyFilePath), path)
    }
  }
  Some({ entries: navigation, copy_label, copy_title, text, })
}

///|
/// Register a content region without installing menu keyboard handlers on its
/// descendants. Nested controls and editable elements retain first refusal.
fn content_attrs(region : String, links~ : Bool) -> @html.Attrs {
  let request = (event : @dom.Event, x, y, keyboard) => {
    guard !event.get_default_prevented() &&
      event_element(event) is Some(element) &&
      !context_editable(element) &&
      event.current_target().to_option().bind(target => target.to_element())
      is Some(container) &&
      element.closest("[data-content-context]") is Some(owner) &&
      owner.is_same_node(container.as_node()) else {
      return @cmd.none
    }
    let target = element_context(element, container, links~)
    guard target != NoTarget else { return @cmd.none }
    event.prevent_default()
    event.stop_propagation()
    let (x, y) = if keyboard {
      context_keyboard_anchor(element)
    } else {
      (x, y)
    }
    let req : ContextOpen = { request: target, x, y, }
    @cmd.custom_cmd(_ => {
      // An internal, typed in-memory event, not a JSON wire message.
      let event = @dom.CustomEvent::new(
        ContentContextEvent,
        detail=@js.Optional::from_option(Some(@js.Value::cast_from(req))),
      )
      @dom.document().as_event_target().dispatch_event(event.as_event())
    })
  }
  @html.Attrs::build()
  .data_set("content-context", region)
  .on_contextmenu(event => {
    let x = event.get_client_x().to_int()
    let y = event.get_client_y().to_int()
    request(event.as_event(), x, y, x == 0 && y == 0)
  })
  .on_keydown(event => {
    let is_context_key = match (event.key(), event.shift_key()) {
      ("ContextMenu", _) | ("F10", true) => true
      _ => false
    }
    guard !event.is_composing() && !event.repeat() && is_context_key else {
      return @cmd.none
    }
    request(event.as_event(), 0, 0, true)
  })
}

///|
/// Override the browser menu for links and file references in the transcript.
pub fn transcript_context_attrs() -> @html.Attrs {
  content_attrs("transcript", links=true)
}

///|
/// Only handle explicit file references; leave ordinary links to the browser.
pub fn file_context_attrs(region : String) -> @html.Attrs {
  content_attrs(region, links=false)
}

///|
priv suberror ContextSubscription {
  ContextSubscription(@cmd.Emit[ContextOpen])
}

///|
fn context_subscription(emit : @cmd.Emit[ContextOpen]) -> @sub.Sub {
  @sub.custom_sub("content-context-open", Local, ContextSubscription(emit), (
    payload,
    scheduler,
  ) => {
    guard payload is ContextSubscription(emit) else { return None }
    let mut emit = emit
    let stop_touch = if @mobile_shell.owns(ContextMenu) {
      install_context_press()
    } else {
      () => ()
    }
    let target = @dom.document().as_event_target()
    let listener : @dom.Listener = event => {
      if event.to_custom_event() is Some(event) {
        scheduler.add(emit(event.get_detail().cast()))
      }
    }
    target.add_event_listener(ContentContextEvent, listener)
    Some({
      unload: _ => {
        stop_touch()
        target.remove_event_listener(ContentContextEvent, listener)
      },
      update_tagger: payload => {
        if payload is ContextSubscription(next) {
          emit = next
        }
      },
    })
  })
}

///|
/// Shared headless menu overlay for content regions. Changing conversation /
/// workspace drops the open menu so file actions cannot apply to a different
/// owner.
pub fn context_component(
  locale : @rabbita.Val[@i18n.Locale],
  input : @rabbita.Val[ContextInput],
  actions : ContextActions,
) -> @rabbita.Val[@html.Html] {
  if @mobile_shell.owns(ContextMenu) {
    // Changing conversation must also retire the active native action sheet.
    return input.switch_by(_ => native_context_region(locale, input, actions), by=current => {
      current.scope
    })
  }
  let combined = input.map2(locale, (inp, loc) => (inp, loc))
  @menu.root(
    id="content-context",
    close_on_resize=true,
    on_open_sub=close => {
      @dismiss.on_back("content-context-back", level=TopLayer, _ => close)
    },
    children=(m : @menu.Menu[(String, ContextTarget)]) => {
      let (listener_node, _) = @rabbita.create_state_with_input(
        input=combined,
        init=(_, _) => ((), @cmd.none),
        update=(s, pair, req : ContextOpen, _) => {
          let (inp, _) = pair
          (
            s,
            m.open(
              target=(inp.scope, req.request),
              anchor=Point(req.x, req.y),
              side_offset=0,
            ),
          )
        },
        subscriptions=(_, _, emit) => context_subscription(emit),
      )
      let definition = combined.map2(m.target(), (pair, target) => {
        let (inp, loc) = pair
        guard target is Some((scope, req)) && scope == inp.scope else {
          return None
        }
        context_definition(locale=loc, inp, req, actions).map(menu => {
          menu.web(loc)
        })
      })
      let surface = content(m, definition)
      surface.view2(listener_node, (html, _) => html)
    },
  )
}
