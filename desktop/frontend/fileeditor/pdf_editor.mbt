///|
priv struct PdfEditor {
  overlay : PdfOverlay
  input : PdfInput
  layer : @dom.Element
  mut box : @dom.Element
  field : @dom.Element
  frame : @dom.Element
  marks : @dom.Element
  feedback : @dom.Element
  mut canvas : @dom.Element
  mut geom : PdfProjection
  mut block : @protocol.PdfEditableLine
  mut rendered : String
  mut stops : Array[PdfCaret]
  mut row : Int32?
  mut composing : Bool
  mut revision : Int32
  mut preview_state : PdfPreview
}

///|
fn PdfOverlay::open_editor(
  self : PdfOverlay,
  layer : @dom.Element,
  box : @dom.Element,
  line : @protocol.PdfEditableLine,
  geom : PdfProjection,
  point : (Double, Double)?,
) -> Unit {
  let field = pdf_child(layer, "input", "pdf-inplace-edit-input")
  field.set_attribute("data-pdf-edit-input", line.block_id)
  field.set_attribute("aria-label", self.view.edit_label)
  field.set_attribute("spellcheck", "false")
  field.set_attribute("autocomplete", "off")
  field.set_property("value", @js.Value::cast_from(line.text))
  let editor : PdfEditor = {
    overlay: self,
    input: PdfInput::new(line),
    layer,
    box,
    field,
    geom,
    frame: pdf_child(layer, "div", "pdf-inplace-frame"),
    marks: pdf_child(layer, "div", "pdf-inplace-marks"),
    feedback: pdf_child(layer, "div", "pdf-inplace-feedback"),
    canvas: pdf_child(layer, "canvas", "pdf-inplace-preview"),
    block: line,
    rendered: line.text,
    stops: [],
    row: None,
    composing: false,
    revision: 0,
    preview_state: Idle,
  }
  self.active = Some(editor)
  editor.feedback.set_attribute("role", "status")
  editor.canvas.set_attribute("hidden", "")
  box.set_attribute("hidden", "")
  editor.bind_input()
  editor.bind_pointer()
  editor.layout()
  pdf_focus(field)
  if point is Some((x, y)) {
    let offset = editor.hit(x, y)
    editor.select(offset, offset)
  } else {
    editor.select(0, line.text.length())
  }
}

///|
fn PdfEditor::close(
  self : PdfEditor,
  focus~ : Bool = false,
  keep_preview~ : Bool = false,
) -> Unit {
  self.overlay.active = None
  self.revision += 1
  if self.preview_state is Painting(job) {
    job.cancel()
  }
  for el in [self.field, self.frame, self.marks, self.feedback] {
    pdf_remove(el)
  }
  if keep_preview && !self.canvas.has_attribute("hidden") {
    self.canvas.class_list().add("pdf-inplace-hot-swap-preview")
    self.canvas.set_attribute(
      "data-pending",
      pdf_edit_id(self.overlay.view.generation, self.input.line.block_id),
    )
  } else {
    pdf_remove(self.canvas)
  }
  self.box.remove_attribute("hidden")
  if focus {
    pdf_focus(self.box)
  }
}

///|
fn PdfEditor::commit(self : PdfEditor) -> Unit {
  guard self.overlay.active is Some(active) &&
    physical_equal(self, active) &&
    (!self.composing || !self.field.get_is_connected()) &&
    !self.field.has_attribute("readonly") else {
    return
  }
  let view = self.overlay.view
  if self.input.text == self.input.line.text {
    self.close(focus=true)
    return
  }
  self.close(keep_preview=true)
  (view.commit)(self.input.edit(view.path, view.sig))
}

///|
fn PdfEditor::rebase(
  self : PdfEditor,
  lines : Array[@protocol.PdfEditableLine],
) -> Unit {
  guard pdf_match_line(self.input.line, lines) is Some(line) else {
    // Keep an ambiguous draft selectable, but never submit it to another block.
    self.field.set_attribute("readonly", "")
    self.message(self.overlay.view.preview_error)
    self.revision += 1
    return
  }
  self.input.line = line
  self.field.set_attribute("data-pdf-edit-input", line.block_id)
  self.preview()
}

///|
fn PdfEditor::message(self : PdfEditor, text : String) -> Unit {
  self.feedback.set_property("textContent", @js.Value::cast_from(text))
}

///|
fn PdfEditor::layout(self : PdfEditor) -> Unit {
  self.stops = self.geom.carets(self.block, self.rendered)
  self.geom.rect(self.block.bounds).position(self.frame)
  self.paint_selection()
}

///|
fn PdfEditor::paint_selection(self : PdfEditor) -> Unit {
  let selection = pdf_selection(self.field)
  let (anchor, focus) = (selection[0], selection[1])
  guard pdf_caret_at(self.stops, focus, self.row) is Some(stop) else { return }
  let r = stop.rect
  self.field.set_attribute(
    "style",
    "left:\{r.left}px;top:\{r.top}px;height:\{r.height}px",
  )
  self.feedback.set_attribute(
    "style",
    "left:\{r.left}px;top:\{r.top+r.height}px",
  )
  self.marks.set_property("textContent", @js.Value::cast_from(""))
  if anchor == focus || self.rendered != self.input.text {
    let caret = if r.width == 0 {
      { ..r, width: 1.5, }
    } else {
      { ..r, height: 1.5, }
    }
    caret.position(pdf_child(self.marks, "div", "pdf-inplace-caret"))
  } else {
    for
      rect in pdf_selection_rects(
        self.stops,
        anchor.min(focus),
        anchor.max(focus),
      ) {
      rect.position(pdf_child(self.marks, "div", "pdf-inplace-selection"))
    }
  }
}

///|
fn PdfEditor::select(self : PdfEditor, anchor : Int32, focus : Int32) -> Unit {
  pdf_select(
    self.field,
    anchor.min(focus),
    anchor.max(focus),
    if anchor > focus {
      "backward"
    } else {
      "forward"
    },
  )
  self.paint_selection()
}

///|
fn PdfEditor::hit(
  self : PdfEditor,
  client_x : Double,
  client_y : Double,
) -> Int32 {
  let r = self.layer.get_bounding_client_rect()
  let x = (client_x - r.get_left()) *
    self.layer.get_client_width() /
    r.get_width()
  let y = (client_y - r.get_top()) *
    self.layer.get_client_height() /
    r.get_height()
  guard nearest_pdf_caret(self.stops, s => s.rect.distance_squared(x, y))
    is Some(stop) else {
    return 0
  }
  self.row = Some(stop.row)
  stop.offset
}

///|
fn PdfEditor::bind_pointer(self : PdfEditor) -> Unit {
  let frame = self.frame
  let mut anchor = 0
  frame.add_event_listener("pointerdown", event => {
    event.prevent_default()
    guard !self.composing &&
      self.rendered == self.input.text &&
      event.to_pointer_event() is Some(ev) else {
      return
    }
    frame.set_pointer_capture(ev.get_pointer_id())
    let at = self.hit(ev.get_client_x(), ev.get_client_y())
    anchor = if ev.get_shift_key() { pdf_selection(self.field)[0] } else { at }
    self.select(anchor, at)
  })
  frame.add_event_listener("pointermove", event => {
    if self.rendered == self.input.text &&
      event.to_pointer_event() is Some(ev) &&
      frame.has_pointer_capture(ev.get_pointer_id()) {
      self.select(anchor, self.hit(ev.get_client_x(), ev.get_client_y()))
    }
  })
  frame.add_event_listener("dblclick", event => {
    guard self.rendered == self.input.text && event.to_mouse_event() is Some(ev) else {
      return
    }
    let at = self.hit(ev.get_client_x(), ev.get_client_y())
    if pdf_word(self.input.text, at).to_option() is Some(word) {
      self.select(word[0], word[1])
    }
  })
}

///|
fn PdfEditor::bind_input(self : PdfEditor) -> Unit {
  let field = self.field
  let update = (history : Bool) => {
    let range = pdf_selection(field)
    self.input.update(pdf_value(field), range[0].min(range[1]), history~)
    self.preview()
  }
  for name in ["selectionchange", "select"] {
    field.add_event_listener(name, _ => self.paint_selection())
  }
  field.add_event_listener("compositionstart", _ => {
    self.composing = true
    self.preview()
  })
  field.add_event_listener("compositionupdate", event => {
    if event.to_composition_event() is Some(ev) {
      self.message(ev.get_data())
    }
  })
  field.add_event_listener("compositionend", _ => {
    self.composing = false
    update(false)
    if !(@dom.document().get_active_element() is Some(active) &&
      physical_equal(active, field)) {
      self.commit()
    }
  })
  field.add_event_listener("input", event => {
    if self.composing {
      return
    }
    update(
      event.to_input_event() is Some(input) &&
      input.input_type() is ("historyUndo" | "historyRedo"),
    )
  })
  field.add_event_listener("keydown", event => {
    guard event.to_keyboard_event() is Some(ev) &&
      !self.composing &&
      !ev.is_composing() &&
      pdf_key_code(ev) != 229 else {
      return
    }
    match ev.key() {
      "Enter" => {
        ev.prevent_default()
        self.commit()
      }
      "Escape" => {
        ev.prevent_default()
        self.close(focus=true)
      }
      "ArrowUp" | "ArrowDown" | "Home" | "End" as key if !ev.meta_key() &&
        !ev.ctrl_key() => {
        // The browser knows the current text. PDF stops describe the last paint.
        guard self.rendered == self.input.text else { return }
        let range = pdf_selection(field)
        guard pdf_caret_at(self.stops, range[1], self.row) is Some(focus) &&
          focus.navigate(self.stops, key) is Some(next) else {
          return
        }
        ev.prevent_default()
        self.row = Some(next.row)
        self.select(
          if ev.shift_key() {
            range[0]
          } else {
            next.offset
          },
          next.offset,
        )
      }
      _ => ()
    }
  })
  field.add_event_listener("blur", _ => self.commit())
}

///|
// One owner drains the latest draft. An edit while the host is busy
// invalidates that reply without starting a second host request.
fn PdfEditor::preview(self : PdfEditor) -> Unit {
  self.revision += 1
  if self.preview_state is Painting(job) {
    job.cancel()
  }
  if self.composing || self.field.has_attribute("readonly") {
    return
  }
  self.message("")
  if self.input.text == self.input.line.text {
    self.canvas.set_attribute("hidden", "")
    self.block = self.input.line
    self.rendered = self.input.text
    self.layout()
    return
  }
  guard self.preview_state is Idle else { return }
  self.preview_state = Waiting
  @js.Promise::from_async(() => {
    while self.field.get_is_connected() &&
          !self.composing &&
          !self.field.has_attribute("readonly") &&
          self.input.text != self.input.line.text {
      let revision = self.revision
      self.preview_state = Waiting
      self.render(revision) catch {
        _ =>
          if self.revision == revision {
            self.message(self.overlay.view.preview_error)
          }
      }
      if revision == self.revision {
        break
      }
    }
    self.preview_state = Idle
  })
  |> ignore
}

///|
async fn PdfEditor::render(self : PdfEditor, revision : Int32) -> Unit {
  let current = () => self.revision == revision && self.field.get_is_connected()
  let view = self.overlay.view
  let original = self.input.line
  let edit = self.input.edit(view.path, view.sig)
  let text = self.input.text
  let reply = @interop.bridge_request(
    view.channel,
    @commands.fs_preview_pdf_text,
    edit,
  )
  guard current() else { return }
  guard reply is PdfTextPreview(data_base64~, block~, dirty_rect~) else {
    self.message(
      match reply {
        PdfTextConflict(..) => view.conflict
        PdfTextRefused(message~) => message
        _ => view.preview_error
      },
    )
    return
  }
  guard self.layer.get_parent_element() is Some(wrapper) &&
    wrapper.query_selector(":scope > canvas:not(.hiddenCanvasElement)")
    is Some(source) &&
    source.to_html_canvas_element() is Some(page) else {
    return
  }
  guard self.paint(page, data_base64, dirty_rect, current) is Some(canvas) &&
    current() else {
    return
  }
  canvas.set_attribute("class", "pdf-inplace-preview")
  self.layer.replace_child(canvas.as_node(), self.canvas.as_node())
  self.canvas = canvas
  self.rendered = text
  self.block = block.unwrap_or(original)
  self.message("")
  self.layout()
}
