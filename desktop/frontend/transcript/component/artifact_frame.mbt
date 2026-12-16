///|
fn artifact_theme(dark_mode : Bool) -> String {
  if dark_mode {
    "dark"
  } else {
    "light"
  }
}

///|
/// Keep in sync with `--font-size-base` in `desktop/styles/tokens.css`.
const ARTIFACT_DEFAULT_FONT_SIZE : Int32 = 15

///|
/// Bounds for `openseek-artifact-followup` messages posted by untrusted
/// artifact frames, matching the bounded-payload contract of `artifact_snapshot`.
const ARTIFACT_FOLLOWUP_MAX_PROMPT_BYTES : Int32 = 16 * 1024

///|
const ARTIFACT_FOLLOWUP_MAX_TITLE_CHARS : Int32 = 160

///|
/// Runs inside the frame before the artifact, with `token` (inbound-only),
/// `contextToken` (outbound-only), `initialTheme`, `initialLocale`, and
/// `initialFontSize` bound by `artifact_srcdoc`.
/// Serializes inside the frame, so the parent only receives a string and
/// validates it as JSON. State that is not plain JSON data posts no payload.
let artifact_frame_bridge : String =
  #|document.currentScript?.remove();
  #|const postToParent = parent.postMessage.bind(parent);
  #|const DEFAULT_FONT_SIZE = 15;
  #|const normalizeFontSize = value =>
  #|  typeof value === "number" && Number.isFinite(value) && value >= 10 && value <= 32
  #|    ? Math.round(value)
  #|    : DEFAULT_FONT_SIZE;
  #|const plain = value => {
  #|  const type = typeof value;
  #|  if (value === null || type === "string" || type === "boolean") return true;
  #|  if (type === "number") return Number.isFinite(value);
  #|  if (type !== "object") return false;
  #|  const proto = Object.getPrototypeOf(value);
  #|  return Array.isArray(value) || proto === Object.prototype || proto === null;
  #|};
  #|let hostContext = null;
  #|const applyHostContext = next => {
  #|  const prev = hostContext;
  #|  const theme = next?.theme === "dark" ? "dark" : "light";
  #|  const locale = typeof next?.locale === "string" && next.locale ? next.locale : "en";
  #|  const fontSize = normalizeFontSize(next?.fontSize);
  #|  const nextZoom = fontSize === DEFAULT_FONT_SIZE
  #|    ? ""
  #|    : String(Math.round((fontSize / DEFAULT_FONT_SIZE) * 10000) / 10000);
  #|  hostContext = Object.freeze({ theme, locale, fontSize });
  #|  const root = document.documentElement;
  #|  if (root) {
  #|    root.dataset.theme = theme;
  #|    root.style.colorScheme = theme;
  #|    const prevZoom = root.style.zoom;
  #|    if (prevZoom !== nextZoom) {
  #|      root.style.zoom = nextZoom;
  #|    }
  #|    const zoomChanged = root.style.zoom !== prevZoom;
  #|    if (prev && (prev.fontSize !== fontSize || zoomChanged)) {
  #|      dispatchEvent(new Event("resize"));
  #|    }
  #|  }
  #|  return hostContext;
  #|};
  #|applyHostContext({ theme: initialTheme, locale: initialLocale, fontSize: initialFontSize });
  #|addEventListener("DOMContentLoaded", () => applyHostContext(hostContext));
  #|const contextListeners = new Set();
  #|addEventListener("message", event => {
  #|  if (event.source !== parent) return;
  #|  const data = event.data;
  #|  if (!data || data.type !== "openseek-artifact-context" || data.version !== 2 || data.token !== contextToken) return;
  #|  const prev = hostContext;
  #|  const next = applyHostContext(data);
  #|  if (next.theme === prev.theme && next.locale === prev.locale && next.fontSize === prev.fontSize) return;
  #|  for (const listener of contextListeners) {
  #|    try { listener(next); } catch {}
  #|  }
  #|});
  #|window.openseekArtifact = {
  #|  get hostContext() {
  #|    return hostContext;
  #|  },
  #|  onHostContextChange: listener => {
  #|    if (typeof listener !== "function") return () => {};
  #|    contextListeners.add(listener);
  #|    return () => contextListeners.delete(listener);
  #|  },
  #|  setState: (title, state) => {
  #|    let payload = null;
  #|    try {
  #|      payload = JSON.stringify({ title, state }, (_key, value) => {
  #|        if (plain(value)) return value;
  #|        throw new TypeError("Component state must be JSON data");
  #|      });
  #|    } catch {}
  #|    postToParent({ type: "openseek-artifact-state", version: 2, token, payload }, "*");
  #|  },
  #|};

///|
let artifact_frame_followup : String =
  #|const getNow = performance.now.bind(performance);
  #|const invoke = Function.prototype.call.bind(Function.prototype.call);
  #|const getterOf = (proto, prop) => {
  #|  const fn = proto ? Object.getOwnPropertyDescriptor(proto, prop)?.get : null;
  #|  return typeof fn === "function" ? fn : null;
  #|};
  #|const userActivation = navigator.userActivation;
  #|const isActiveGetter = getterOf(
  #|  userActivation ? Object.getPrototypeOf(userActivation) : null,
  #|  "isActive",
  #|);
  #|const isUserActive = isActiveGetter ? isActiveGetter.bind(userActivation) : null;
  #|const readEventType = getterOf(Event.prototype, "type");
  #|const readPointerType = getterOf(
  #|  typeof PointerEvent === "function" ? PointerEvent.prototype : null,
  #|  "pointerType",
  #|);
  #|const readMouseButton = getterOf(
  #|  typeof MouseEvent === "function" ? MouseEvent.prototype : null,
  #|  "button",
  #|);
  #|const readKeyRepeat = getterOf(
  #|  typeof KeyboardEvent === "function" ? KeyboardEvent.prototype : null,
  #|  "repeat",
  #|);
  #|const readKeyValue = getterOf(
  #|  typeof KeyboardEvent === "function" ? KeyboardEvent.prototype : null,
  #|  "key",
  #|);
  #|let lastTrustedInputAt = -Infinity;
  #|const clearTrustedInput = () => {
  #|  lastTrustedInputAt = -Infinity;
  #|};
  #|const markTrustedInput = event => {
  #|  if (!event.isTrusted) return;
  #|  const type = readEventType ? invoke(readEventType, event) : event.type;
  #|  if (type === "pointerdown" || type === "pointerup") {
  #|    const pointerType = readPointerType ? invoke(readPointerType, event) : event.pointerType;
  #|    const button = readMouseButton ? invoke(readMouseButton, event) : event.button;
  #|    if (pointerType === "touch" || button !== 0) return;
  #|  }
  #|  if (type === "keydown") {
  #|    const repeat = readKeyRepeat ? invoke(readKeyRepeat, event) : event.repeat;
  #|    const key = readKeyValue ? invoke(readKeyValue, event) : event.key;
  #|    if (repeat || key === "Escape" || key === "Shift" || key === "Control" || key === "Alt" || key === "Meta" || key === "Tab") return;
  #|  }
  #|  lastTrustedInputAt = getNow();
  #|};
  #|for (const type of ["pointerdown", "pointerup", "click", "keydown"]) {
  #|  addEventListener(type, markTrustedInput, { capture: true, passive: true });
  #|}
  #|for (const type of ["blur", "pointercancel"]) {
  #|  addEventListener(type, clearTrustedInput, { capture: true, passive: true });
  #|}
  #|window.openseekArtifact.sendFollowUpMessage = ({ prompt, title = "" } = {}) => {
  #|  const childActive = isUserActive ? isUserActive() : userActivation?.isActive;
  #|  if (childActive === false || getNow() - lastTrustedInputAt > 1000) return;
  #|  lastTrustedInputAt = -Infinity;
  #|  postToParent({ type: "openseek-artifact-followup", version: 2, token, followupToken, prompt, title }, "*");
  #|};

///|
fn artifact_srcdoc(
  content : String,
  token : String,
  context_token~ : String,
  followup_token~ : String? = None,
  theme~ : String,
  locale~ : String,
  font_size~ : Int32 = ARTIFACT_DEFAULT_FONT_SIZE,
) -> String {
  let token_literal = Json::string(token).stringify()
  let context_token_literal = Json::string(context_token).stringify()
  let initial_theme = Json::string(theme).stringify()
  let initial_locale = Json::string(locale).stringify()
  let followup = match followup_token {
    Some(followup_token) => {
      let followup_token = Json::string(followup_token).stringify()
      "const followupToken = \{followup_token};\n\{artifact_frame_followup}"
    }
    None => ""
  }
  let bridge_script = "const token = \{token_literal};\nconst contextToken = \{context_token_literal};\nconst initialTheme = \{initial_theme};\nconst initialLocale = \{initial_locale};\nconst initialFontSize = \{font_size};\n\{artifact_frame_bridge}\n\{followup}"
  @workspace_file_ref.artifact_srcdoc(
    content,
    bridge_script~,
    height_token=token,
  )
}

///|
fn sync_artifact_frame_context(
  frame : @dom.Element,
  theme : String,
  locale : String,
  font_size : Int32,
) -> Unit {
  guard frame.get_attribute("data-artifact-context-token")
    is Some(context_token) else {
    return
  }
  let font_size_attr = font_size.to_string()
  if frame.get_attribute("data-artifact-theme") == Some(theme) &&
    frame.get_attribute("data-artifact-locale") == Some(locale) &&
    frame.get_attribute("data-artifact-font-size") == Some(font_size_attr) {
    return
  }
  frame.set_attribute("data-artifact-theme", theme)
  frame.set_attribute("data-artifact-locale", locale)
  frame.set_attribute("data-artifact-font-size", font_size_attr)
  if frame.get_attribute("data-artifact-load-state") == Some("loaded") {
    post_context_to_frame(frame, context_token, theme, locale, font_size)
  }
}

///|
fn sync_artifact_frames_context(
  theme : String,
  locale : String,
  font_size : Int32,
) -> Unit {
  for
    frame in @dom.document().query_selector_all(
      "#transcript .chat-artifact-frame",
    ) {
    sync_artifact_frame_context(frame, theme, locale, font_size)
  }
}

///|
fn is_hidden(element : @dom.Element) -> Bool {
  element.to_html_element() is Some(element) &&
  element.get_style().get_property_value("display") == "none"
}

///|
/// An empty `display` removes the inline value.
fn set_display(element : @dom.Element, display : String) -> Unit {
  if element.to_html_element() is Some(element) {
    element.get_style().set_property("display", display)
  }
}

///|
fn revoke_artifact_frame(frame : @dom.Element, button : @dom.Element?) -> Unit {
  frame.remove_attribute("srcdoc")
  frame.remove_attribute("data-artifact-loaded")
  frame.remove_attribute("data-artifact-load-state")
  frame.remove_attribute("data-artifact-reference")
  frame.remove_attribute("data-artifact-token")
  frame.remove_attribute("data-artifact-context-token")
  frame.remove_attribute("data-artifact-followup-token")
  frame.remove_attribute("data-artifact-theme")
  frame.remove_attribute("data-artifact-locale")
  frame.remove_attribute("data-artifact-font-size")
  set_display(frame, "none")
  if frame.to_html_element() is Some(element) {
    let style = element.get_style()
    style.set_property("height", "1px")
    style.set_property("opacity", "0")
  }
  if button is Some(button) {
    set_display(button, "none")
  }
}

///|
fn sync_artifact_frame_errors(
  files : ArtifactFileCache,
  owner : String,
  locale : @i18n.Locale,
) -> Unit {
  for node in @dom.document().query_selector_all("[data-transcript-artifact]") {
    guard node.get_attribute("data-artifact-owner") == Some(owner) &&
      node.get_attribute("data-transcript-artifact") is Some(reference) &&
      files.0.get(reference) is Some(FailedArtifact(failure)) else {
      continue
    }
    let error = failure.message(locale)
    if node.get_attribute("title") != Some(error) {
      node.set_attribute("title", error)
    }
    if node.query_selector("[data-artifact-error]") is Some(note) {
      set_text_content(note, error)
    }
    if node.query_selector("[data-artifact-retry]") is Some(retry) {
      let label = ui(locale, ArtifactRetry)
      set_text_content(retry, label)
      if node.get_attribute("data-artifact-name") is Some(name) &&
        !name.is_empty() {
        retry.set_attribute("aria-label", "\{label} \{name}")
      }
      retry.remove_attribute("disabled")
      set_display(retry, if failure.is_retryable() { "" } else { "none" })
    }
  }
}

///|
fn settle_artifact_frames(
  reference : String,
  state : ArtifactFileState,
  owner : String,
  followup_enabled~ : Bool,
  theme~ : String,
  locale~ : @i18n.Locale,
  font_size~ : Int32,
) -> Unit {
  let locale_tag = locale.tag()
  for node in @dom.document().query_selector_all("[data-transcript-artifact]") {
    guard node.get_attribute("data-transcript-artifact") == Some(reference) &&
      node.get_attribute("data-artifact-owner") == Some(owner) &&
      node.query_selector("iframe") is Some(frame) else {
      continue
    }
    // A frame revoked by the single-load navigation fence stays permanently
    // inert for this owner instance even when later transcript updates trigger
    // `ContentRendered`. Genuine owner transitions mount a fresh `<iframe>`.
    if frame.get_attribute("data-artifact-load-state") == Some("revoked") {
      continue
    }
    if frame.get_attribute("data-artifact-loaded") == Some(owner) &&
      frame.get_attribute("data-artifact-reference") == Some(reference) {
      sync_artifact_frame_context(frame, theme, locale_tag, font_size)
      continue
    }
    let button = node.query_selector(".chat-artifact-context")
    if frame.has_attribute("data-artifact-loaded") {
      revoke_artifact_frame(frame, button)
    }
    let fallback = node.query_selector("[data-artifact-fallback]")
    let error_note = node.query_selector("[data-artifact-error]")
    let retry_button = node.query_selector("[data-artifact-retry]")
    let hide_fallback = () => {
      if node.has_attribute("title") {
        node.remove_attribute("title")
      }
      if fallback is Some(fallback) && !is_hidden(fallback) {
        set_display(fallback, "none")
      }
      if error_note is Some(note) {
        set_text_content(note, "")
        if !is_hidden(note) {
          set_display(note, "none")
        }
      }
      if retry_button is Some(retry) {
        retry.remove_attribute("disabled")
        if !is_hidden(retry) {
          set_display(retry, "none")
        }
      }
    }
    match state {
      ReadyArtifact(content) => {
        let token = @uuid.mint()
        let context_token = @uuid.mint()
        let followup_token = if followup_enabled {
          let value = @uuid.mint()
          frame.set_attribute("data-artifact-followup-token", value)
          Some(value)
        } else {
          frame.remove_attribute("data-artifact-followup-token")
          None
        }
        frame.set_attribute("data-artifact-token", token)
        frame.set_attribute("data-artifact-context-token", context_token)
        frame.set_attribute("data-artifact-load-state", "pending")
        frame.set_attribute("data-artifact-theme", theme)
        frame.set_attribute("data-artifact-locale", locale_tag)
        frame.set_attribute("data-artifact-font-size", font_size.to_string())
        if button is Some(button) {
          set_display(button, "none")
        }
        if frame.to_html_element() is Some(element) {
          let style = element.get_style()
          style.set_property("height", "1px")
          style.set_property("opacity", "0")
        }
        frame.set_attribute(
          "srcdoc",
          artifact_srcdoc(
            content,
            token,
            context_token~,
            followup_token~,
            theme~,
            locale=locale_tag,
            font_size~,
          ),
        )
        frame.set_attribute("data-artifact-loaded", owner)
        frame.set_attribute("data-artifact-reference", reference)
        set_display(frame, "block")
        hide_fallback()
      }
      FailedArtifact(failure) => {
        if button is Some(button) && !is_hidden(button) {
          set_display(button, "none")
        }
        let error = failure.message(locale)
        if node.get_attribute("title") != Some(error) {
          node.set_attribute("title", error)
        }
        if fallback is Some(fallback) && is_hidden(fallback) {
          set_display(fallback, "")
        }
        if error_note is Some(note) {
          set_text_content(note, error)
          if is_hidden(note) {
            set_display(note, "")
          }
        }
        if retry_button is Some(retry) {
          let label = ui(locale, ArtifactRetry)
          set_text_content(retry, label)
          if node.get_attribute("data-artifact-name") is Some(name) &&
            !name.is_empty() {
            retry.set_attribute("aria-label", "\{label} \{name}")
          }
          retry.remove_attribute("disabled")
          set_display(retry, if failure.is_retryable() { "" } else { "none" })
        }
      }
      LoadingArtifact(_) => {
        if button is Some(button) && !is_hidden(button) {
          set_display(button, "none")
        }
        // Initial load keeps the fallback hidden; retrying a visible failure
        // keeps the fallback mounted and disables Retry to avoid a 0px flash.
        if fallback is Some(fallback) && !is_hidden(fallback) {
          if retry_button is Some(retry) && !is_hidden(retry) {
            retry.set_attribute("disabled", "")
          }
        } else {
          hide_fallback()
        }
      }
    }
  }
}

///|
priv enum ArtifactFrameMessage {
  ArtifactHeight(token~ : String, height~ : Int32)
  /// `payload` is absent when the frame could not serialize its state.
  ArtifactState(token~ : String, payload~ : String?)
  ArtifactFollowup(
    token~ : String,
    followup_token~ : String,
    prompt~ : String,
    title~ : String,
  )
}

///|
fn ArtifactFrameMessage::decode(data : @js.Value) -> ArtifactFrameMessage? {
  guard data.is_object() && !data.is_null() else { return None }
  let string = (name : String) => {
    let value : @js.Value = data.get_with_string(name)
    if value.is_string() {
      Some(value.cast())
    } else {
      None
    }
  }
  let number = (name : String) => {
    let value : @js.Value = data.get_with_string(name)
    if value.is_number() {
      let value : Double = value.cast()
      if value.is_nan() || value.is_inf() {
        None
      } else {
        Some(value)
      }
    } else {
      None
    }
  }
  match string("type") {
    Some("openseek-artifact-height") => {
      guard string("token") is Some(token) &&
        !token.is_empty() &&
        number("height") is Some(height) else {
        return None
      }
      Some(
        ArtifactHeight(
          token~,
          height=height
            .ceil()
            .clamp(
              min=64.0,
              max=@workspace_file_ref.ArtifactFrameMaxHeight.to_double(),
            )
            .to_int(),
        ),
      )
    }
    Some("openseek-artifact-state") => {
      guard number("version") == Some(2.0) && string("token") is Some(token) else {
        return None
      }
      Some(ArtifactState(token~, payload=string("payload")))
    }
    Some("openseek-artifact-followup") => {
      guard number("version") == Some(2.0) &&
        string("token") is Some(token) &&
        string("followupToken") is Some(followup_token) &&
        !followup_token.is_empty() &&
        string("prompt") is Some(prompt) &&
        string("title") is Some(title) else {
        return None
      }
      let prompt = prompt.trim().to_owned()
      let title = title.trim().to_owned()
      guard !prompt.is_empty() &&
        !utf8_byte_length_exceeds(prompt, ARTIFACT_FOLLOWUP_MAX_PROMPT_BYTES) &&
        title.length() <= ARTIFACT_FOLLOWUP_MAX_TITLE_CHARS else {
        return None
      }
      Some(ArtifactFollowup(token~, followup_token~, prompt~, title~))
    }
    _ => None
  }
}

///|
fn source_frame(event : @dom.Event) -> @dom.Element? {
  for
    frame in @dom.document().query_selector_all(
      "#transcript .chat-artifact-frame",
    ) {
    if message_from_frame(event, frame) {
      return Some(frame)
    }
  }
  None
}

///|
fn current_artifact_frame(
  frame : @dom.Element,
  token : String,
) -> (@dom.Element, String, String)? {
  guard frame.get_attribute("data-artifact-token") == Some(token) &&
    frame.closest("[data-transcript-artifact]") is Some(node) &&
    node.get_attribute("data-transcript-artifact") is Some(reference) &&
    node.get_attribute("data-artifact-owner") is Some(owner) &&
    frame.get_attribute("data-artifact-reference") == Some(reference) &&
    frame.get_attribute("data-artifact-loaded") == Some(owner) else {
    return None
  }
  Some((node, reference, owner))
}

///|
fn is_frame_above_viewport(
  frame_bottom : Double,
  frame_width : Double,
  frame_height : Double,
  viewport_top : Double,
) -> Bool {
  (frame_width > 0.0 || frame_height > 0.0) &&
  frame_bottom <= viewport_top + 1.0
}

///|
fn artifact_above_viewport(
  frame : @dom.Element,
  transcript : @dom.Element,
) -> Bool {
  let viewport_top = transcript.get_bounding_client_rect().get_top()
  let rect = frame.get_bounding_client_rect()
  if rect.get_width() > 0.0 || rect.get_height() > 0.0 {
    return is_frame_above_viewport(
      rect.get_bottom(),
      rect.get_width(),
      rect.get_height(),
      viewport_top,
    )
  }
  match frame.closest("#stream > *") {
    Some(row) => {
      let row_rect = row.get_bounding_client_rect()
      is_frame_above_viewport(
        row_rect.get_bottom(),
        row_rect.get_width(),
        row_rect.get_height(),
        viewport_top,
      )
    }
    None => false
  }
}

///|
/// Installs the frame message and selection listeners. Returns the uninstaller.
fn artifact_frame_listener(
  on_resize : (@dom.Element, () -> Bool) -> Unit,
  interact : (String, ArtifactInteraction) -> Unit,
  retry : (String, String) -> Unit,
) -> () -> Unit {
  // Keyed by frame generation token; a reloaded frame gets a new token, so
  // a stale entry is never read again.
  let snapshots : Map[String, @mention_context.ArtifactSnapshot] = Map([])
  let message : @dom.Listener = event => {
    guard event.to_message_event() is Some(message_event) &&
      ArtifactFrameMessage::decode(message_event.get_data()) is Some(message) &&
      source_frame(event) is Some(frame) else {
      return
    }
    match message {
      ArtifactHeight(token~, height~) => {
        guard current_artifact_frame(frame, token) is Some(_) else { return }
        let height = "\{height}px"
        on_resize(frame, () => {
          if frame.to_html_element() is Some(frame) {
            let style = frame.get_style()
            let height_changed = style.get_property_value("height") != height
            if height_changed {
              style.set_property("height", height)
            }
            if style.get_property_value("opacity") != "1" {
              style.set_property("opacity", "1")
            }
            height_changed
          } else {
            false
          }
        })
      }
      ArtifactState(token~, payload~) => {
        guard current_artifact_frame(frame, token) is Some((node, reference, _)) else {
          return
        }
        let button = node.query_selector(".chat-artifact-context")
        if payload is Some(payload) &&
          @mention_context.artifact_snapshot(reference, payload)
          is Some(snapshot) {
          snapshots[token] = snapshot
          if button is Some(button) &&
            !button.has_attribute("disabled") &&
            is_hidden(button) {
            set_display(button, "")
          }
        } else {
          snapshots.remove(token)
          if button is Some(button) && !is_hidden(button) {
            set_display(button, "none")
          }
        }
      }
      ArtifactFollowup(token~, followup_token~, prompt~, title~) => {
        guard current_artifact_frame(frame, token) is Some((_, _, owner)) &&
          frame.get_attribute("data-artifact-followup-token") ==
          Some(followup_token) &&
          frame_has_user_activation(frame) else {
          return
        }
        interact(
          owner,
          RequestFollowup(prompt~, title~, snapshot=snapshots.get(token)),
        )
      }
    }
  }
  let click : @dom.Listener = event => {
    guard event_is_trusted(event) && event.target().to_element() is Some(target) else {
      return
    }
    if target.closest("#transcript [data-artifact-retry]") is Some(button) {
      guard button.closest("[data-transcript-artifact]") is Some(node) &&
        node.get_attribute("data-artifact-owner") is Some(owner) &&
        node.get_attribute("data-transcript-artifact") is Some(reference) else {
        return
      }
      retry(owner, reference)
      return
    }
    guard target.closest("#transcript .chat-artifact-context") is Some(button) &&
      !button.has_attribute("disabled") &&
      button.closest("[data-transcript-artifact]") is Some(node) &&
      node.query_selector("iframe") is Some(frame) &&
      node.get_attribute("data-artifact-owner") is Some(owner) &&
      frame.get_attribute("data-artifact-loaded") == Some(owner) &&
      frame.get_attribute("data-artifact-reference") ==
      node.get_attribute("data-transcript-artifact") &&
      frame.get_attribute("data-artifact-token") is Some(token) &&
      snapshots.get(token) is Some(snapshot) else {
      return
    }
    interact(owner, AttachState(snapshot))
  }
  let load : @dom.Listener = event => {
    guard event.target().to_element() is Some(frame) &&
      frame.get_attribute("data-artifact-token") is Some(token) &&
      frame.closest("#transcript") is Some(_) else {
      return
    }
    // Each minted `srcdoc` frame allows exactly one `load` event. A second
    // `load` for the same token means the iframe navigated away from its
    // `about:srcdoc` document; revoke trust immediately instead of re-posting
    // host context or revealing the navigated page.
    if frame.get_attribute("data-artifact-load-state") != Some("pending") {
      snapshots.remove(token)
      let button = frame
        .closest("[data-transcript-artifact]")
        .bind(node => node.query_selector(".chat-artifact-context"))
      revoke_artifact_frame(frame, button)
      frame.set_attribute("data-artifact-load-state", "revoked")
      return
    }
    frame.set_attribute("data-artifact-load-state", "loaded")
    // Re-sync the frame's recorded host context once `about:srcdoc` has loaded
    // so any theme/locale/font-size change sent during navigation is not lost.
    if frame.get_attribute("data-artifact-context-token") is Some(context_token) &&
      frame.get_attribute("data-artifact-theme") is Some(theme) &&
      frame.get_attribute("data-artifact-locale") is Some(locale) {
      let font_size = frame
        .get_attribute("data-artifact-font-size")
        .bind(raw => {
          match (@json.parse(raw) catch { _ => Json::null() }) {
            Number(value, ..) => Some(value.to_int())
            _ => None
          }
        })
        .unwrap_or(ARTIFACT_DEFAULT_FONT_SIZE)
      post_context_to_frame(frame, context_token, theme, locale, font_size)
    }
    schedule_frame_reveal_failsafe(frame, token, on_resize)
  }
  let doc_target = @dom.document().as_event_target()
  @dom.window().add_event_listener("message", message)
  @dom.document().add_event_listener("click", click)
  doc_target.add_event_listener_with_options("load", load, capture=true)
  () => {
    @dom.window().remove_event_listener("message", message)
    doc_target.remove_event_listener("click", click)
    doc_target.remove_event_listener_with_options("load", load, capture=true)
  }
}

///|
/// `MessageEvent.source` and `HTMLIFrameElement.contentWindow` have no
/// Rabbita bindings.
extern "js" fn message_from_frame(
  event : @dom.Event,
  frame : @dom.Element,
) -> Bool =
  #|(event, frame) => event.source === frame.contentWindow

///|
extern "js" fn event_is_trusted(event : @dom.Event) -> Bool =
  #|(event) => event.isTrusted

///|
/// On WebKit / iOS WKWebView, tapping a `<button>` inside a sandboxed `srcdoc`
/// iframe propagates transient user activation to the parent document without
/// necessarily moving `document.activeElement` onto the `<iframe>`. Combined
/// with the closure-private `followupToken` gated on trusted input inside the
/// frame itself, checking parent `userActivation` preserves the anti-spoofing
/// invariant while supporting mobile WebViews.
extern "js" fn frame_has_user_activation(frame : @dom.Element) -> Bool =
  #|frame => document.activeElement === frame ? (navigator.userActivation?.isActive ?? true) : navigator.userActivation?.isActive === true

///|
extern "js" fn post_context_to_frame(
  frame : @dom.Element,
  token : String,
  theme : String,
  locale : String,
  font_size : Int32,
) -> Unit =
  #|(frame, token, theme, locale, fontSize) => {
  #|  frame.contentWindow?.postMessage(
  #|    { type: "openseek-artifact-context", version: 2, token, theme, locale, fontSize },
  #|    "*",
  #|  );
  #|}

///|
extern "js" fn set_text_content(element : @dom.Element, text : String) -> Unit =
  #|(element, text) => {
  #|  if (element.textContent !== text) element.textContent = text;
  #|}

///|
/// If an artifact replaces its own document or never posts a height, reveal
/// the frame at the default height two animation frames after `load` so it
/// never remains stuck invisible at `1px; opacity: 0`.
extern "js" fn schedule_frame_reveal_failsafe(
  frame : @dom.Element,
  token : String,
  on_resize : (@dom.Element, () -> Bool) -> Unit,
) -> Unit =
  #|(frame, token, onResize) => {
  #|  requestAnimationFrame(() => requestAnimationFrame(() => {
  #|    if (!frame.isConnected) return;
  #|    if (frame.getAttribute("data-artifact-token") !== token) return;
  #|    if (frame.style.display === "none" || frame.style.opacity === "1") return;
  #|    onResize(frame, () => {
  #|      const prevHeight = frame.style.height;
  #|      if (!prevHeight || prevHeight === "1px") {
  #|        frame.style.height = "420px";
  #|      }
  #|      frame.style.opacity = "1";
  #|      return frame.style.height !== prevHeight;
  #|    });
  #|  }));
  #|}
