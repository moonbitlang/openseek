///|
/// Bring the sidebar's active project row into view on the render that
/// applies it: the row a fresh add just activated can sit below the fold
/// of a long sidebar. `nearest` keeps everything still when the row is
/// already visible.
fn reveal_active_project() -> @cmd.Cmd {
  @cmd.custom_cmd(
    _ => {
      if @dom.document().query_selector(".workspace-row.active").to_option()
        is Some(row) {
        row.scroll_into_view_with_options(block="nearest")
      }
    },
    kind=@cmd.after_render,
  )
}

///|
fn reveal_new_conversation(id : @conversation.Id) -> @cmd.Cmd {
  @cmd.custom_cmd(
    _ => {
      reveal_sidebar_row(
        @conversation.open_id(id, scope="openseek.current-workspace"),
        @conversation.open_id(id),
      )
    },
    kind=@cmd.after_render,
  )
}

///|
/// In the recent layout the same conversation may also occur in the
/// workspace above it. Open only the target's enclosing disclosures. Each
/// owns its fold state, and keeps its children mounted even while collapsed.
// language = javascript
extern "js" fn reveal_sidebar_row(scoped : String, plain : String) -> Unit =
  #|(scoped, plain) => {
  #|  const button = document.getElementById(scoped) ?? document.getElementById(plain);
  #|  const row = button?.closest('.sidebar-conversation');
  #|  if (!row || button.getAttribute('aria-current') !== 'true') return;
  #|  const parents = [];
  #|  for (let node = row.parentElement; node; node = node.parentElement) {
  #|    if (node.classList.contains('sidebar-disclosure-content')) parents.push(node);
  #|  }
  #|  for (const node of parents.reverse()) {
  #|    if (node.inert) {
  #|      node.parentElement.querySelector('[aria-controls="' + CSS.escape(node.id) + '"]')?.click();
  #|    }
  #|  }
  #|  requestAnimationFrame(async () => {
  #|    // Expanding a parent animates its clipped height. Wait for the actual
  #|    // transitions before asking the browser for the nearest scroll offset.
  #|    const transitions = parents.flatMap(node => node.getAnimations());
  #|    await Promise.allSettled(transitions.map(t => t.finished));
  #|    if (row.isConnected && button.getAttribute('aria-current') === 'true' && !row.closest('[inert]')) {
  #|      row.scrollIntoView({block: 'nearest', inline: 'nearest'});
  #|    }
  #|  });
  #|}

///|
/// The media-query list for the host's dark-mode preference, or `None` in a
/// webview without `matchMedia`.
fn color_scheme_query() -> @js.Value? {
  guard @interop.js_prop(@js.globalThis, "matchMedia") is Some(_) else {
    return None
  }
  Some(
    @js.globalThis.apply_with_string("matchMedia", [
      @js.Value::cast_from("(prefers-color-scheme: dark)"),
    ]),
  )
}

///|
/// Initial browser preference. The native host supplies its own preference
/// over the bridge instead of using CEF's window-dependent media query.
fn host_prefers_dark(is_desktop : Bool) -> Bool {
  guard !is_desktop else { return false }
  guard color_scheme_query() is Some(query) else { return false }
  (@js.Cast::into(query.get_with_string("matches")) : Bool?) is Some(true)
}

///|
/// Read the semantic canvas palette even while the WebView backing is transparent.
// language = javascript
extern "js" fn canvas_channels(effective : String) -> FixedArray[Int32] =
  #|effective => {
  #|  const style = getComputedStyle(document.documentElement);
  #|  const css = (style.getPropertyValue('--mobile-' + effective + '-canvas') || style.getPropertyValue('--' + effective + '-bg-canvas')).trim();
  #|  return /^#[0-9a-f]{6}$/i.test(css) ? [1, 3, 5].map(i => parseInt(css.slice(i, i + 2), 16)) : [];
  #|}

///|
fn Theme::publish_appearance(self : Theme, system_dark : Bool) -> Unit {
  guard @mobile_shell.owns(Appearance) else { return }
  let effective = if self.is_dark(system_dark) { "dark" } else { "light" }
  let rgb = canvas_channels(effective)
  @mobile_shell.state(
    Appearance,
    if rgb.length() == 3 {
      { "mode": self.wire(), "canvas": rgb }
    } else {
      Json::null()
    },
  )
}

///|
/// Mirror the effective model theme onto the document root after update. CSS
/// owns the palette; the command keeps the DOM write out of the pure handler.
fn Theme::apply(self : Theme, system_dark : Bool) -> @cmd.Cmd {
  let value = if self.is_dark(system_dark) { "dark" } else { "light" }
  @cmd.batch([
    @cmd.custom_cmd(_ => {
      if @dom.document().get_document_element() is Some(root) {
        root.set_attribute("data-theme", value)
        self.publish_appearance(system_dark)
      }
    }),
    @fileeditor.apply_theme(value),
  ])
}

///|
/// The mounted document's root size comes from our integer-pixel CSS scale,
/// including when no user preference overrides the stylesheet default.
fn AppFontSize::current() -> AppFontSize {
  let root = @dom.document().get_document_element().unwrap()
  let size = @dom.window()
    .get_computed_style(root)
    .get_property_value("font-size")
    .trim()
    .to_owned()
  AppFontSize::parse(size.strip_suffix("px").unwrap().to_owned()).unwrap()
}

///|
/// Apply root CSS and measured-renderer updates together: CSS changes alone do
/// not update code/diff Viewer font metrics. Run even without a saved preference
/// so pre-mount pixel caches receive the stylesheet default.
fn apply_app_font_size(font_size : AppFontSize?) -> @cmd.Cmd {
  @cmd.custom_cmd(scheduler => {
    guard @dom.document().get_document_element() is Some(root) &&
      root.to_html_element() is Some(html) else {
      return
    }
    let style = html.get_style()
    match font_size {
      Some(size) =>
        style.set_property("--font-size-base", "\{size.base_pixels()}px")
      None => ignore(style.remove_property("--font-size-base"))
    }
    scheduler.add(
      @fileeditor.apply_font_size(
        (AppFontSize::current().base_pixels() - 1).to_double(),
      ),
    )
    // The terminal intentionally uses the compact scale, not the code/diff
    // Viewer's body scale. The registered <length> resolves rem/calc to pixels
    // after applying the root setting, as it does on mount.
    let size = @dom.window()
      .get_computed_style(root)
      .get_property_value("--font-size-sm")
      .trim()
      .to_owned()
    guard size.strip_suffix("px") is Some(value) else { return }
    let pixels = @string.parse_double(value) catch { _ => return }
    scheduler.add(@terminal.apply_font_size(pixels))
  })
}

///|
let color_scheme_watched : Ref[Bool] = Ref(false)

///|
/// Follow the host's dark-mode preference, feeding changes back as
/// `ColorSchemeChanged`. Update retains every report and applies it immediately
/// only while Settings remains on System.
fn watch_color_scheme(dispatch : @cmd.Emit[Msg], is_desktop : Bool) -> @cmd.Cmd {
  guard !is_desktop else { return @cmd.none }
  @cmd.custom_cmd(scheduler => {
    guard !color_scheme_watched.val else { return }
    guard color_scheme_query() is Some(query) else { return }
    color_scheme_watched.val = true
    @interop.add_capture_listener(query, "change", event => {
      let matches : @js.Value = @js.Cast::from(event).get_with_string("matches")
      scheduler.add(
        dispatch(
          ColorSchemeChanged((@js.Cast::into(matches) : Bool?) is Some(true)),
        ),
      )
    })
  })
}

///|
/// Write a custom property on the document element, where the stylesheets read
/// it. Going through CSSOM rather than the `style` attribute preserves the
/// properties other writers own (the sidebar's dragged width, the editor's).
fn set_root_custom_property(name : String, value : String) -> Unit {
  guard @dom.document().get_document_element() is Some(root) &&
    root.to_html_element() is Some(html) else {
    return
  }
  html.get_style().set_property(name, value)
}

///|
/// The property `styles/sidebar.css` subtracts from its right inset.
const ScrollbarLaneProperty = "--scrollbar-lane"

///|
/// Side of the throwaway scroller the lane is measured with. Arbitrary — only
/// its difference from the client width is read.
const ScrollbarProbeSide = 100

///|
/// Measure how much width a scrolling pane loses to its scrollbar and publish
/// it as `--scrollbar-lane`. macOS draws overlay scrollbars, which float above
/// the content and reserve nothing — `scrollbar-gutter: stable` leaves such a
/// pane's edge flush; Windows and Linux draw classic ones, which take a lane
/// out of the box. Nothing in CSS tells the two apart, and neither does the
/// platform: macOS switches to classic bars under System Settings › Appearance
/// › "Show scroll bars: Always". So measure a throwaway scroller and hand CSS
/// the number. Read once at startup, which is also when a change to that
/// system preference is picked up.
fn measure_scrollbar_lane() -> @cmd.Cmd {
  @cmd.custom_cmd(_ => {
    guard @dom.document().get_body() is Some(body) else { return }
    let probe = @dom.document().create_element("div")
    // Inline styles, so no stylesheet can reshape the probe. `overflow-y:
    // scroll` rather than `auto` puts a classic bar there even though the
    // probe has nothing to scroll; the scrollbar's own styling is inherited
    // from the document, so the probe sees whatever the real panes see.
    probe.set_attribute(
      "style",
      "position:absolute;top:-9999px;left:-9999px;border:0;padding:0;" +
      "width:\{ScrollbarProbeSide}px;height:\{ScrollbarProbeSide}px;overflow-y:scroll",
    )
    let node = probe.as_node()
    body.append_child(node)
    let lane = (ScrollbarProbeSide.to_double() - probe.get_client_width()).to_int()
    body.remove_child(node)
    set_root_custom_property(ScrollbarLaneProperty, "\{lane}px")
  })
}

///|
/// Serialize reads so a later OS notification cannot be overwritten by an
/// older startup reply. Query failures preserve the last known preference.
fn fetch_system_appearance(dispatch : @cmd.Emit[Msg]) -> @cmd.Cmd {
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let appearance = @interop.bridge_request_in_order(
        @interop.ChannelId::Local,
        @commands.app_system_appearance,
        @protocol.NoPayload,
      ) catch {
        error => {
          scheduler.add(
            dispatch(HostActionFailed(@interop.bridge_error_text(error))),
          )
          return
        }
      }
      scheduler.add(dispatch(ColorSchemeChanged(appearance.dark)))
    })
    |> ignore
  })
}
