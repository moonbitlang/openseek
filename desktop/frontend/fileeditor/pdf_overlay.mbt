///|
// The viewer can survive a save. Replace this snapshot on each refresh so
// every subsequent edit uses the current signature and callback generation.
priv struct PdfEditView {
  by_page : Map[Int32, Array[@protocol.PdfEditableLine]]
  generation : Int32
  write : PdfWriteState
  lines : Array[@protocol.PdfEditableLine]
  preview : async (@protocol.EditPdfTextPayload) -> @protocol.EditPdfTextReply
  path : String
  sig : String
  edit_label : String
  readonly_label : String
  preview_error : String
  conflict : String
  commit : (@protocol.EditPdfTextPayload) -> Unit
  send : (Msg) -> Unit
}

///|
priv struct PdfOverlay {
  host : @dom.Element
  session : PdfSession
  renderer : PdfRenderer
  mut view : PdfEditView
  mut active : PdfEditor?
  mut disconnect : () -> Unit
}

///|
// language = javascript
extern "js" fn pdf_overlay(host : @dom.Element) -> @js.Nullable[PdfOverlay] =
  #|host => host.__openSeekPdfEditor ?? null

///|
fn current_pdf_overlay(id : String) -> PdfOverlay? {
  pdf_surface(id).to_option().bind(host => pdf_overlay(host).to_option())
}

///|
fn active_pdf_draft(surface_id : String) -> PdfDraft? {
  guard current_pdf_overlay(surface_id) is Some({ active: Some(editor), .. }) &&
    editor.input.text != editor.input.line.text else {
    return None
  }
  let line = editor.input.line
  Some({
    page: line.page,
    line_id: line.block_id,
    original: line.text,
    text: editor.input.text,
  })
}

///|
fn clear_pdf_saved_previews(surface_id : String) -> Unit {
  guard current_pdf_overlay(surface_id) is Some(overlay) else { return }
  for canvas in overlay.host.query_selector_all(".pdf-inplace-hot-swap-preview") {
    pdf_remove(canvas)
  }
}

///|
fn dispose_pdf_text_edit_overlay(surface_id : String) -> Unit {
  guard current_pdf_overlay(surface_id) is Some(overlay) else { return }
  (overlay.disconnect)()
  overlay.renderer.disposed = true
  overlay.renderer.release()
  if overlay.active is Some(editor) {
    editor.close()
  }
  overlay.host.remove_attribute("data-pdf-edit-mode")
  overlay.host.remove_property("__openSeekPdfEditor")
  for layer in overlay.host.query_selector_all(".pdf-inplace-edit-layer") {
    pdf_remove(layer)
  }
}

///|
fn mount_pdf_edit_overlay_cmd(
  dispatch : @cmd.Emit[Msg],
  state : State,
  ctx : Ctx,
  path : @common.Uri,
  sig : String,
  document : PdfDocument,
  lines : Array[@protocol.PdfEditableLine],
) -> @cmd.Cmd {
  let owner = ctx.owner
  guard pdf_supports_edit(state, ctx, path) else { return @cmd.none }
  let epoch = state.surface_epoch(owner)
  let generation = document.generation
  @cmd.custom_cmd(
    scheduler => {
      guard pdf_surface(OfficeSurfaceId).to_option() is Some(surface) &&
        pdf_session(surface).to_option() is Some(session) else {
        return
      }
      let mounted = match pdf_overlay(surface).to_option() {
        Some(overlay) if physical_equal(overlay.session, session) =>
          Some(overlay)
        _ => None
      }
      // A write can change line locks without changing any text geometry.
      let by_page = if mounted is Some(overlay) &&
        physical_equal(overlay.view.lines, lines) {
        overlay.view.by_page
      } else {
        let index : Map[Int32, Array[@protocol.PdfEditableLine]] = Map([])
        for line in lines {
          if index.get(line.page) is Some(rows) {
            rows.push(line)
          } else {
            index[line.page] = [line]
          }
        }
        index
      }
      let send = (msg : Msg) => scheduler.add(dispatch(msg))
      let view : PdfEditView = {
        by_page,
        preview: edit => {
          match owner {
            Host(host) =>
              @interop.bridge_request(
                host.channel,
                @commands.fs_preview_pdf_text,
                edit,
              )
            Cloud(..) =>
              match client_pdf_request(document.bytes, Preview(edit)) {
                (Edit(reply), _) => reply
                (Failed(message), _) => PdfTextRefused(message~)
                _ => fail("Cannot preview PDF")
              }
          }
        },
        path: path.path,
        sig,
        generation,
        write: state.pdf_write(path),
        lines,
        edit_label: ui(ctx.locale, PdfEditTextLineLabel),
        readonly_label: ui(ctx.locale, PdfEditLineReadOnly),
        preview_error: ui(ctx.locale, PdfPreviewFailed),
        conflict: ui(ctx.locale, PdfEditConflict),
        send,
        commit: edit => {
          send(PdfTextEditCommitted(owner~, epoch~, path~, generation~, edit~))
        },
      }
      if mounted is Some(overlay) {
        let changed = !physical_equal(overlay.view.lines, lines)
        overlay.view = view
        if changed && overlay.active is Some(editor) {
          editor.rebase(lines)
        }
        overlay.layout()
        return
      }
      dispose_pdf_text_edit_overlay(OfficeSurfaceId)
      let overlay : PdfOverlay = {
        host: surface,
        session,
        view,
        renderer: PdfRenderer::new(),
        active: None,
        disconnect: () => (),
      }
      surface.set_property("__openSeekPdfEditor", @js.Value::cast_from(overlay))
      surface.set_attribute("data-pdf-edit-mode", "true")
      let keydown = event => overlay.history_key(event)
      @dom.window().add_event_listener_with_options(
        "keydown",
        keydown,
        capture=true,
      )
      let unwatch = session.observe(surface, () => overlay.layout())
      overlay.disconnect = () => {
        unwatch()
        @dom.window().remove_event_listener_with_options(
          "keydown",
          keydown,
          capture=true,
        )
      }
      overlay.layout()
    },
    kind=@cmd.after_render,
  )
}

///|
fn PdfOverlay::layout(self : PdfOverlay) -> Unit {
  // PDF.js can evict the page without a blur event in WebKit. A read-only
  // draft has already been captured for recovery.
  if self.active is Some(editor) && !editor.field.get_is_connected() {
    if editor.field.has_attribute("readonly") {
      editor.close()
    } else {
      editor.commit()
    }
  }
  for wrapper in self.host.query_selector_all(".pdfViewer .page .canvasWrapper") {
    guard wrapper.closest(".page") is Some(page) &&
      page.get_attribute("data-page-number") is Some(number) else {
      continue
    }
    let n = @string.parse_int(number) catch { _ => continue }
    guard self.projection(page, n) is Some(geom) else { continue }
    let layer = match wrapper.query_selector(".pdf-inplace-edit-layer") {
      Some(layer) => layer
      None => {
        let layer = pdf_child(wrapper, "div", "pdf-inplace-edit-layer")
        for
          name in [
            "pointerdown", "mousedown", "click", "dblclick", "keydown", "keyup",
          ] {
          layer.add_event_listener(name, event => event.stop_propagation())
        }
        layer.add_event_listener("pointerdown", event => {
          self.activate(page, n, layer, event, true)
        })
        layer.add_event_listener("click", event => {
          self.activate(page, n, layer, event, false)
        })
        layer
      }
    }
    let boxes : Map[String, @dom.Element] = Map([])
    for box in layer.query_selector_all("[data-pdf-edit-line]") {
      if box.get_attribute("data-pdf-edit-line") is Some(id) {
        boxes[id] = box
      }
    }
    for line in self.view.by_page.get(n).unwrap_or([]) {
      let box = match boxes.get(line.block_id) {
        Some(box) => {
          boxes.remove(line.block_id)
          box
        }
        None => {
          let box = pdf_child(layer, "button", "pdf-inplace-line-box")
          box.set_attribute("type", "button")
          box.set_attribute("data-pdf-edit-line", line.block_id)
          box.set_attribute("data-pdf-edit-page", number)
          box
        }
      }
      self.position_box(box, line, geom)
    }
    for _, box in boxes {
      pdf_remove(box)
    }
  }
}

///|
fn PdfOverlay::projection(
  self : PdfOverlay,
  page : @dom.Element,
  n : Int32,
) -> PdfProjection? {
  guard self.session.viewport(n).to_option() is Some(viewport) else {
    return None
  }
  let size = viewport.size()
  Some({
    viewport,
    sx: page.get_client_width() / size[0],
    sy: page.get_client_height() / size[1],
  })
}

///|
// Resolve the target when clicked. A save may have replaced the row or
// viewport since the layer was mounted.
fn PdfOverlay::activate(
  self : PdfOverlay,
  page : @dom.Element,
  n : Int32,
  layer : @dom.Element,
  event : @dom.Event,
  down : Bool,
) -> Unit {
  guard event.target().to_element() is Some(box) &&
    !box.has_attribute("disabled") &&
    box.get_attribute("data-pdf-edit-line") is Some(id) &&
    event.to_mouse_event() is Some(mouse) &&
    self.view.by_page.get(n) is Some(rows) &&
    rows.iter().find_first(row => row.block_id == id) is Some(line) &&
    self.projection(page, n) is Some(geom) else {
    return
  }
  if down {
    guard self.active is Some(current) && mouse.get_button() == 0 else {
      return
    }
    event.prevent_default()
    current.commit()
  }
  guard self.active is None else { return }
  event.prevent_default()
  let point = if down || pdf_click_count(mouse) > 0 {
    Some((mouse.get_client_x(), mouse.get_client_y()))
  } else {
    None
  }
  self.open_editor(layer, box, line, geom, point)
}

///|
fn PdfOverlay::position_box(
  self : PdfOverlay,
  box : @dom.Element,
  line : @protocol.PdfEditableLine,
  geom : PdfProjection,
) -> Unit {
  let disabled = !line.editable ||
    self.view.write.blocks(line.page, line.block_id)
  box.set_property("disabled", @js.Value::cast_from(disabled))
  let label = if line.editable {
    box.class_list().remove("readonly")
    box.set_attribute("title", line.text)
    self.view.edit_label
  } else {
    box.class_list().add("readonly")
    box.set_attribute("title", self.view.readonly_label)
    self.view.readonly_label
  }
  box.set_attribute("aria-label", "\{label}: \{line.text}")
  let r = geom.rect(line.bounds)
  PdfRect::{
    left: r.left - 1,
    top: r.top - 0.5,
    width: r.width + 2,
    height: r.height + 1,
  }.position(box)
  if self.active is Some(editor) && physical_equal(editor.input.line, line) {
    editor.box = box
    box.set_attribute("hidden", "")
    let changed = !physical_equal(editor.geom.viewport, geom.viewport)
    editor.geom = geom
    editor.layout()
    if changed {
      editor.preview()
    }
  } else {
    box.remove_attribute("hidden")
  }
}

///|
fn PdfOverlay::history_key(self : PdfOverlay, event : @dom.Event) -> Unit {
  guard self.active is None &&
    event.to_keyboard_event() is Some(key) &&
    (key.meta_key() || key.ctrl_key()) &&
    !key.alt_key() else {
    return
  }
  if event.target().to_element() is Some(el) &&
    el.closest("input,textarea,[contenteditable=true]") is Some(_) {
    return
  }
  let msg : Msg = match key.key().to_lower() {
    "z" =>
      if key.shift_key() {
        PdfEditRedoRequested
      } else {
        PdfEditUndoRequested
      }
    "y" if key.ctrl_key() && !key.meta_key() && !key.shift_key() =>
      PdfEditRedoRequested
    _ => return
  }
  event.prevent_default()
  (self.view.send)(msg)
}

///|
fn after_pdf_refresh() -> Unit {
  guard current_pdf_overlay(OfficeSurfaceId) is Some(overlay) else { return }
  for canvas in overlay.host.query_selector_all(".pdf-inplace-hot-swap-preview") {
    if canvas.get_attribute("data-pending") is Some(id) &&
      !overlay.view.write.queue().iter().any(item => item.id == id) {
      pdf_remove(canvas)
    }
  }
  overlay.layout()
}
