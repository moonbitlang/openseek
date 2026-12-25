///|
// language = javascript
extern "js" fn make_mock_buffer_term(
  rows_json : String,
  scrollback : Int32,
  term_rows : Int32,
  circular_wrap : Bool,
) -> @js.Value =
  #|(rowsJson, scrollback, termRows, circularWrap) => {
  #|  const specs = JSON.parse(rowsJson);
  #|  const lines = specs.map(spec => ({
  #|    isWrapped: Boolean(spec.wrapped),
  #|    length: spec.cells.length,
  #|    translateToString(trimRight) {
  #|      let end = spec.cells.length;
  #|      if (trimRight) {
  #|        while (end > 0 && spec.cells[end - 1].chars === "" && spec.cells[end - 1].width === 1) {
  #|          end -= 1;
  #|        }
  #|      }
  #|      let out = "";
  #|      for (let i = 0; i < end; i++) {
  #|        const c = spec.cells[i];
  #|        if (c.width === 0) continue;
  #|        out += c.chars === "" ? " " : c.chars;
  #|      }
  #|      return out;
  #|    },
  #|    getCell(idx) {
  #|      const c = spec.cells[idx];
  #|      if (!c) return null;
  #|      return {
  #|        getChars: () => c.chars,
  #|        getWidth: () => c.width,
  #|      };
  #|    },
  #|  }));
  #|  return {
  #|    rows: termRows,
  #|    options: { scrollback },
  #|    buffer: {
  #|      normal: {
  #|        length: lines.length,
  #|        getLine(y) {
  #|          if (circularWrap && lines.length > 0) {
  #|            return lines[y % lines.length];
  #|          }
  #|          return lines[y];
  #|        },
  #|      },
  #|    },
  #|  };
  #|}

///|
// language = javascript
extern "js" fn make_mock_runtime() -> @js.Value =
  #|() => {
  #|  const state = {
  #|    fitCalls: 0,
  #|    focusCalls: 0,
  #|    disposeCalls: 0,
  #|    writeBase64Calls: 0,
  #|    loadAddonCalls: 0,
  #|    webglConstructCalls: 0,
  #|    webglDisposeCalls: 0,
  #|    webglLossSubDisposeCalls: 0,
  #|    webglThrowOnConstruct: false,
  #|    webglThrowOnLoad: false,
  #|    webglLossCallback: null,
  #|    pendingWriteCallbacks: [],
  #|    pendingFenceCallbacks: [],
  #|    throwOnWrite: false,
  #|    proposedDimensions: { cols: 80, rows: 24 },
  #|    bufferText: "hello world",
  #|    prevGlobal: globalThis.__openseek_xterm,
  #|  };
  #|  const term = {
  #|    rows: 24,
  #|    cols: 80,
  #|    options: { scrollback: 10000 },
  #|    focus() { state.focusCalls += 1; },
  #|    dispose() { state.disposeCalls += 1; },
  #|    loadAddon(addon) {
  #|      state.loadAddonCalls += 1;
  #|      if (state.webglThrowOnLoad) throw new Error("loadAddon failed");
  #|      state.loadedAddon = addon;
  #|    },
  #|    write(data, cb) {
  #|      if (state.throwOnWrite) throw new Error("write overflow");
  #|      state.pendingFenceCallbacks.push({ data, cb });
  #|    },
  #|    buffer: {
  #|      normal: {
  #|        length: 1,
  #|        getLine(y) {
  #|          if (y !== 0) return undefined;
  #|          return {
  #|            isWrapped: false,
  #|            length: state.bufferText.length,
  #|            translateToString() { return state.bufferText; },
  #|            getCell() { return { getChars: () => "d", getWidth: () => 1 }; },
  #|          };
  #|        },
  #|      },
  #|    },
  #|  };
  #|  const fit = {
  #|    proposeDimensions() { return state.proposedDimensions; },
  #|    fit() { state.fitCalls += 1; },
  #|  };
  #|  const element = { clientWidth: 640, clientHeight: 240 };
  #|  class MockWebglAddon {
  #|    constructor() {
  #|      state.webglConstructCalls += 1;
  #|      if (state.webglThrowOnConstruct) throw new Error("webgl2 unsupported");
  #|    }
  #|    onContextLoss(cb) {
  #|      state.webglLossCallback = cb;
  #|      return {
  #|        dispose() { state.webglLossSubDisposeCalls += 1; },
  #|      };
  #|    }
  #|    dispose() {
  #|      state.webglDisposeCalls += 1;
  #|    }
  #|  }
  #|  globalThis.__openseek_xterm = {
  #|    WebglAddon: MockWebglAddon,
  #|    writeBase64(_term, data, done) {
  #|      state.writeBase64Calls += 1;
  #|      if (state.throwOnWrite) throw new Error("writeBase64 failed");
  #|      state.pendingWriteCallbacks.push({ data, done });
  #|    },
  #|  };
  #|  return {
  #|    state,
  #|    term,
  #|    fit,
  #|    element,
  #|    restore() {
  #|      if (state.prevGlobal === undefined) delete globalThis.__openseek_xterm;
  #|      else globalThis.__openseek_xterm = state.prevGlobal;
  #|    },
  #|    flushNextWrite(times) {
  #|      const next = state.pendingWriteCallbacks.shift();
  #|      if (!next) return;
  #|      for (let i = 0; i < times; i++) next.done(next.data.length);
  #|    },
  #|    flushNextFence(times) {
  #|      const next = state.pendingFenceCallbacks.shift();
  #|      if (!next) return;
  #|      for (let i = 0; i < times; i++) next.cb();
  #|    },
  #|    triggerWebglContextLoss() {
  #|      if (state.webglLossCallback) state.webglLossCallback();
  #|    },
  #|    removeWebglAddon() {
  #|      delete globalThis.__openseek_xterm.WebglAddon;
  #|    },
  #|  };
  #|}

///|
fn make_test_handle(
  mock : @js.Value,
  focus_tracker~ : FocusTracker = { consumed_seq: None, },
) -> Handle {
  let element_val : @js.Value = mock.get_with_string("element")
  let element : @dom.Element = element_val.cast()
  let mounted : MountedTerm = {
    term: mock.get_with_string("term"),
    fit: mock.get_with_string("fit"),
    element,
    observer: None,
    webgl: NotLoaded,
    disposables: [],
    focus_tracker,
    visible: true,
    unmounted: false,
    disposed: false,
    output_corrupted: false,
    pending_snapshots: 0,
    active_writes: [],
    deferred_fit: false,
    fit_scheduled: false,
    needs_initial_fit: true,
  }
  { mounted, }
}

///|
fn json_cell(chars : String, width : Int32) -> String {
  "{\"chars\":\"\{chars}\",\"width\":\{width}}"
}

///|
test "emulator_text bounds circular-buffer lookahead when row 0 is wrapped" {
  // Simulate a full circular buffer whose row 0 is a wrapped continuation of an
  // evicted line. Without `row + 1 < buffer.length`, getLine(length) wraps to
  // row 0 (isWrapped=true) and drops the final line completely.
  let row0 = "{\"wrapped\":true,\"cells\":[" +
    json_cell("A", 1) +
    "," +
    json_cell("B", 1) +
    "]}"
  let row1 = "{\"wrapped\":false,\"cells\":[" +
    json_cell("E", 1) +
    "," +
    json_cell("N", 1) +
    "," +
    json_cell("D", 1) +
    "]}"
  let term = make_mock_buffer_term("[\{row0},\{row1}]", 10000, 2, true)
  guard read_screen_snapshot(term, 12000) is Some(snap) else {
    fail("expected snapshot")
  }
  assert_eq(snap.text, "AB\nEND")
}

///|
test "emulator_text distinguishes wide-char wrap padding, fitted wide chars, and erased cells" {
  // Case 1 (fitted wide char on last two cols): trailing cell is ("", width=0).
  let fitted_row0 = "{\"wrapped\":false,\"cells\":[" +
    json_cell("a", 1) +
    "," +
    json_cell("文", 2) +
    "," +
    json_cell("", 0) +
    "]}"
  let fitted_row1 = "{\"wrapped\":true,\"cells\":[" +
    json_cell("件", 2) +
    "," +
    json_cell("", 0) +
    "]}"
  let fitted_term = make_mock_buffer_term(
    "[\{fitted_row0},\{fitted_row1}]",
    10000,
    24,
    false,
  )
  guard read_screen_snapshot(fitted_term, 12000) is Some(fitted) else {
    fail("expected fitted snapshot")
  }
  assert_eq(fitted.text, "a文件")

  // Case 2 (wide char wrapped onto row 1 col 0): trailing cell ("", width=1)
  // followed by next row's col 0 with width=2 -> strip wrap padding.
  let padded_row0 = "{\"wrapped\":false,\"cells\":[" +
    json_cell("a", 1) +
    "," +
    json_cell("", 1) +
    "]}"
  let padded_row1 = "{\"wrapped\":true,\"cells\":[" +
    json_cell("文", 2) +
    "," +
    json_cell("", 0) +
    "," +
    json_cell("件", 2) +
    "," +
    json_cell("", 0) +
    "]}"
  let padded_term = make_mock_buffer_term(
    "[\{padded_row0},\{padded_row1}]",
    10000,
    24,
    false,
  )
  guard read_screen_snapshot(padded_term, 12000) is Some(padded) else {
    fail("expected padded snapshot")
  }
  assert_eq(padded.text, "a文件")

  // Case 3 (erased cell via `\x1b[X` at end of wrapped row, followed by width=1
  // char `E` on row 1 col 0): must keep the erased blank cell as a space.
  let erased_row0 = "{\"wrapped\":false,\"cells\":[" +
    json_cell("a", 1) +
    "," +
    json_cell("b", 1) +
    "," +
    json_cell("c", 1) +
    "," +
    json_cell("", 1) +
    "]}"
  let erased_row1 = "{\"wrapped\":true,\"cells\":[" + json_cell("E", 1) + "]}"
  let erased_term = make_mock_buffer_term(
    "[\{erased_row0},\{erased_row1}]",
    10000,
    24,
    false,
  )
  guard read_screen_snapshot(erased_term, 12000) is Some(erased) else {
    fail("expected erased snapshot")
  }
  assert_eq(erased.text, "abc E")
}

///|
test "write_base64 defers fit outside write callbacks, preserves ack order on throw, and settles on dispose" {
  let mock = make_mock_runtime()
  defer {
    let _ : @js.Value = mock.apply_with_string("restore", no_args())
  }
  let handle = make_test_handle(mock)
  let state : @js.Value = mock.get_with_string("state")

  // Empty chunk settles immediately without calling writeBase64.
  let empty_done = Ref(0)
  handle.write_base64("", on_done=() => empty_done.val += 1)
  assert_eq(empty_done.val, 1)
  assert_eq((state.get_with_string("writeBase64Calls") : Int32), 0)

  // Fit requested during an active write is NOT called synchronously inside the
  // write callback (avoiding xterm WriteBuffer.flushSync reentrancy); it is
  // scheduled onto a microtask instead.
  let first_done = Ref(0)
  handle.write_base64("YWJj", on_done=() => first_done.val += 1)
  assert_false(handle.mounted.request_fit())
  assert_true(handle.mounted.deferred_fit)
  assert_eq((state.get_with_string("fitCalls") : Int32), 0)
  let _ : @js.Value = mock.apply_with_string("flushNextWrite", [
    @js.Value::cast_from(2),
  ])
  assert_eq(first_done.val, 1)
  assert_eq((state.get_with_string("fitCalls") : Int32), 0)
  assert_true(handle.mounted.fit_scheduled)

  // Ordered failure: chunk 1 is still parsing while chunk 2 throws. Chunk 2
  // must NOT settle ahead of chunk 1, and output_corrupted marks truncation.
  let order : Array[Int32] = []
  handle.write_base64("MQ==", on_done=() => order.push(1))
  state.set_with_string("throwOnWrite", true)
  handle.write_base64("Mg==", on_done=() => order.push(2))
  assert_true(order.is_empty())
  assert_true(handle.mounted.output_corrupted)
  state.set_with_string("throwOnWrite", false)
  let _ : @js.Value = mock.apply_with_string("flushNextWrite", [
    @js.Value::cast_from(1),
  ])
  assert_eq(order, [1, 2])
  guard read_screen_snapshot(
      handle.mounted.term,
      12000,
      corrupted=handle.mounted.output_corrupted,
    )
    is Some(corrupted_snap) else {
    fail("expected corrupted snapshot")
  }
  assert_true(corrupted_snap.truncated)

  // Disposing while an ordinary write is still outstanding settles its callback
  // once so flow-control windows cannot stall.
  let cancelled_done = Ref(0)
  handle.write_base64("ZGVm", on_done=() => cancelled_done.val += 1)
  handle.mounted.dispose_now()
  assert_eq(cancelled_done.val, 1)
  assert_eq((state.get_with_string("disposeCalls") : Int32), 1)
}

///|
test "request_fit keeps needs_initial_fit until proposeDimensions returns a valid grid" {
  let mock = make_mock_runtime()
  defer {
    let _ : @js.Value = mock.apply_with_string("restore", no_args())
  }
  let handle = make_test_handle(mock)
  let state : @js.Value = mock.get_with_string("state")
  let undef : @js.Value = mock.get_with_string("nonexistent")
  state.set_with_string("proposedDimensions", undef)
  assert_false(handle.mounted.request_fit())
  assert_true(handle.mounted.needs_initial_fit)
  assert_eq((state.get_with_string("fitCalls") : Int32), 0)
  let dims = @js.Object::new()
  dims["cols"] = 80
  dims["rows"] = 24
  state.set_with_string("proposedDimensions", dims.to_value())
  assert_true(handle.mounted.request_fit())
  assert_false(handle.mounted.needs_initial_fit)
  assert_eq((state.get_with_string("fitCalls") : Int32), 1)
}

///|
test "snapshot_text drains across unmount before disposing and settles on write throw" {
  let mock = make_mock_runtime()
  defer {
    let _ : @js.Value = mock.apply_with_string("restore", no_args())
  }
  let handle = make_test_handle(mock)
  let state : @js.Value = mock.get_with_string("state")
  let captured : Array[ScreenSnapshot?] = []

  // Issue snapshot before unmount (same ordering as TabClosed's immediate drain).
  handle.mounted.begin_snapshot(max_chars=12000, on_done=snap => {
    captured.push(snap)
  })
  assert_eq(handle.mounted.pending_snapshots, 1)

  // Unmount while snapshot is pending: must NOT dispose yet.
  handle.mounted.unmounted = true
  if handle.mounted.pending_snapshots == 0 {
    handle.mounted.dispose_now()
  }
  assert_eq((state.get_with_string("disposeCalls") : Int32), 0)

  // Fence callback fires (even twice): delivers snapshot once, then disposes.
  let _ : @js.Value = mock.apply_with_string("flushNextFence", [
    @js.Value::cast_from(2),
  ])
  assert_eq(captured.length(), 1)
  assert_true(captured[0] == Some({ text: "hello world", truncated: false, }))
  assert_eq((state.get_with_string("disposeCalls") : Int32), 1)

  // Synchronous write throw settles with None and disposes when unmounted.
  let handle2 = make_test_handle(mock)
  state.set_with_string("throwOnWrite", true)
  let failed : Array[ScreenSnapshot?] = []
  handle2.mounted.begin_snapshot(max_chars=12000, on_done=snap => {
    failed.push(snap)
  })
  assert_true(failed == [None])
  assert_eq(handle2.mounted.pending_snapshots, 0)
}

///|
test "Handle::focus consumes a sequence once across remounts" {
  let mock = make_mock_runtime()
  defer {
    let _ : @js.Value = mock.apply_with_string("restore", no_args())
  }
  let tracker : FocusTracker = { consumed_seq: None, }
  let first = make_test_handle(mock, focus_tracker=tracker)
  let state : @js.Value = mock.get_with_string("state")
  first.focus(seq=3)
  first.focus(seq=3)
  assert_eq((state.get_with_string("focusCalls") : Int32), 1)
  // Replacement instance sharing the widget's FocusTracker must not replay seq=3.
  let second = make_test_handle(mock, focus_tracker=tracker)
  second.focus(seq=3)
  assert_eq((state.get_with_string("focusCalls") : Int32), 1)
  second.focus(seq=4)
  assert_eq((state.get_with_string("focusCalls") : Int32), 2)
}

///|
suberror MockXtermLoadFailed

///|
async test "mount_widget_slot reports load errors, retries via LazyModule, and cancels on unmount" {
  let mock = make_mock_runtime()
  defer {
    let _ : @js.Value = mock.apply_with_string("restore", no_args())
  }
  let el : @dom.Element = (mock.get_with_string("element") : @js.Value).cast()
  let attempts = Ref(0)
  let loader : @base_browser.LazyModule[@js.Value] = @base_browser.LazyModule(() => {
    attempts.val += 1
    @async.sleep(0)
    if attempts.val == 1 {
      raise MockXtermLoadFailed
    }
    @js.Object::new().to_value()
  })
  let errors : Array[String] = []
  let ready_count = Ref(0)
  let attach_count = Ref(0)
  let initial = Props(visible=true, focus_seq=1, dark_mode=false, font_scale=15)

  // Attempt 1 fails -> slot transitions to Failed and invokes on_load_error.
  let slot1 = mount_widget_slot(
    loader,
    el,
    initial,
    { consumed_seq: None, },
    _ => attach_count.val += 1,
    _ => {
      ready_count.val += 1
      @cmd.none
    },
    msg => {
      errors.push(msg)
      @cmd.none
    },
    (_, _) => (),
    (_, _) => (),
    _ => @cmd.none,
    None,
    _ => (),
  )
  assert_true(slot1.state is Loading)
  @async.sleep(20)
  assert_eq(attempts.val, 1)
  assert_true(slot1.state is Failed)
  assert_eq(errors.length(), 1)
  assert_eq(attach_count.val, 0)
  assert_eq(ready_count.val, 0)

  // Attempt 2 retries after the detached failure, but unmounting before load
  // settles cancels cleanly with no mount, attach, ready, or error callback.
  let slot2 = mount_widget_slot(
    loader,
    el,
    initial,
    { consumed_seq: None, },
    _ => attach_count.val += 1,
    _ => {
      ready_count.val += 1
      @cmd.none
    },
    msg => {
      errors.push(msg)
      @cmd.none
    },
    (_, _) => (),
    (_, _) => (),
    _ => @cmd.none,
    None,
    _ => (),
  )
  assert_true(slot2.state is Loading)
  let updated = Props(visible=false, focus_seq=2, dark_mode=true, font_scale=16)
  update_widget_slot(slot2, updated)
  assert_eq(slot2.props, updated)
  unmount_widget_slot(slot2, _ => ())
  assert_true(slot2.unmounted)
  @async.sleep(20)
  assert_eq(attempts.val, 2)
  assert_true(slot2.state is Loading)
  assert_eq(errors.length(), 1)
  assert_eq(attach_count.val, 0)
  assert_eq(ready_count.val, 0)
}

///|
test "should_restore_focus skips focus when activeElement moved away from baseline" {
  let prev_doc : @js.Value = @js.globalThis.get_with_string("document")
  let body = @js.Object::new().to_value()
  let root = @js.Object::new().to_value()
  let button = @js.Object::new().to_value()
  let composer = @js.Object::new().to_value()
  let doc = @js.Object::new()
  doc["body"] = body
  doc["documentElement"] = root
  doc["activeElement"] = button
  @js.globalThis.set_with_string("document", doc.to_value())
  defer @js.globalThis.set_with_string("document", prev_doc)

  let baseline = current_active_element()
  // Unchanged baseline keeps focus restoration enabled.
  assert_true(should_restore_focus(baseline))
  // Moving focus to another control (e.g. composer) blocks stealing focus.
  doc["activeElement"] = composer
  assert_false(should_restore_focus(baseline))
  // Blur back to document.body still permits focusing the terminal.
  doc["activeElement"] = body
  assert_true(should_restore_focus(baseline))
}

///|
async test "mount_widget_slot leaves focus on the previous control until xterm finishes loading" {
  let prev_doc : @js.Value = @js.globalThis.get_with_string("document")
  let body = @js.Object::new().to_value()
  let root = @js.Object::new().to_value()
  let composer = @js.Object::new().to_value()
  let search = @js.Object::new().to_value()
  let doc = @js.Object::new()
  doc["body"] = body
  doc["documentElement"] = root
  doc["activeElement"] = composer
  @js.globalThis.set_with_string("document", doc.to_value())
  defer @js.globalThis.set_with_string("document", prev_doc)

  let host_focus_calls = Ref(0)
  let host_obj = @js.Object::new()
  let host_val = host_obj.to_value()
  host_obj["focus"] = @js.Value::cast_from(() => host_focus_calls.val += 1)
  let el : @dom.Element = host_val.cast()
  let loader : @base_browser.LazyModule[@js.Value] = @base_browser.LazyModule(() => {
    @async.sleep(20)
    @js.Object::new().to_value()
  })
  let slot = mount_widget_slot(
    loader,
    el,
    Props(visible=true, focus_seq=1, dark_mode=false, font_scale=15),
    { consumed_seq: None, },
    _ => (),
    _ => @cmd.none,
    _ => @cmd.none,
    (_, _) => (),
    (_, _) => (),
    _ => @cmd.none,
    None,
    _ => (),
  )
  // Do not move focus onto the empty host while loading; keep composer active
  // and transfer focus to xterm only once mounted if the user stayed put.
  assert_eq(host_focus_calls.val, 0)
  assert_true(should_restore_focus(slot.focus_baseline))
  doc["activeElement"] = search
  assert_false(should_restore_focus(slot.focus_baseline))
  unmount_widget_slot(slot, _ => ())
}

///|
test "ensure_webgl loads once and falls back cleanly on context loss" {
  let mock = make_mock_runtime()
  defer {
    let _ : @js.Value = mock.apply_with_string("restore", no_args())
  }
  let handle = make_test_handle(mock)
  let state : @js.Value = mock.get_with_string("state")

  // First call loads WebglAddon once; repeated calls are no-ops.
  handle.mounted.ensure_webgl()
  handle.mounted.ensure_webgl()
  assert_eq((state.get_with_string("webglConstructCalls") : Int32), 1)
  assert_eq((state.get_with_string("loadAddonCalls") : Int32), 1)
  assert_true(handle.mounted.webgl is Loaded(_, Some(_)))

  // Context loss disposes listener and addon once and disables retries.
  let _ : @js.Value = mock.apply_with_string(
    "triggerWebglContextLoss",
    no_args(),
  )
  let _ : @js.Value = mock.apply_with_string(
    "triggerWebglContextLoss",
    no_args(),
  )
  assert_eq((state.get_with_string("webglLossSubDisposeCalls") : Int32), 1)
  assert_eq((state.get_with_string("webglDisposeCalls") : Int32), 1)
  assert_eq((state.get_with_string("fitCalls") : Int32), 1)
  assert_true(handle.mounted.webgl is Disabled)
  handle.mounted.ensure_webgl()
  assert_eq((state.get_with_string("webglConstructCalls") : Int32), 1)
}

///|
test "ensure_webgl falls back to DOM when addon is unavailable or throws" {
  // Missing WebglAddon constructor.
  let mock1 = make_mock_runtime()
  defer {
    let _ : @js.Value = mock1.apply_with_string("restore", no_args())
  }
  let _ : @js.Value = mock1.apply_with_string("removeWebglAddon", no_args())
  let h1 = make_test_handle(mock1)
  h1.mounted.ensure_webgl()
  assert_true(h1.mounted.webgl is Disabled)

  // Constructor throws (e.g. WebGL2 unsupported).
  let mock2 = make_mock_runtime()
  defer {
    let _ : @js.Value = mock2.apply_with_string("restore", no_args())
  }
  let state2 : @js.Value = mock2.get_with_string("state")
  state2.set_with_string("webglThrowOnConstruct", true)
  let h2 = make_test_handle(mock2)
  h2.mounted.ensure_webgl()
  assert_true(h2.mounted.webgl is Disabled)
  assert_eq((state2.get_with_string("loadAddonCalls") : Int32), 0)

  // loadAddon throws: disposes listener and addon and disables WebGL.
  let mock3 = make_mock_runtime()
  defer {
    let _ : @js.Value = mock3.apply_with_string("restore", no_args())
  }
  let state3 : @js.Value = mock3.get_with_string("state")
  state3.set_with_string("webglThrowOnLoad", true)
  let h3 = make_test_handle(mock3)
  h3.mounted.ensure_webgl()
  assert_true(h3.mounted.webgl is Disabled)
  assert_eq((state3.get_with_string("webglLossSubDisposeCalls") : Int32), 1)
  assert_eq((state3.get_with_string("webglDisposeCalls") : Int32), 1)
}

///|
test "detach_listeners disposes WebGL context-loss listener without forcing DOM recreation" {
  let mock = make_mock_runtime()
  defer {
    let _ : @js.Value = mock.apply_with_string("restore", no_args())
  }
  let handle = make_test_handle(mock)
  let state : @js.Value = mock.get_with_string("state")
  handle.mounted.ensure_webgl()
  handle.mounted.unmounted = true
  handle.mounted.detach_listeners()
  assert_eq((state.get_with_string("webglLossSubDisposeCalls") : Int32), 1)
  assert_eq((state.get_with_string("webglDisposeCalls") : Int32), 0)
  // Late context-loss callback after unmount is a no-op.
  let _ : @js.Value = mock.apply_with_string(
    "triggerWebglContextLoss",
    no_args(),
  )
  assert_eq((state.get_with_string("webglDisposeCalls") : Int32), 0)
  handle.mounted.dispose_now()
  assert_true(handle.mounted.webgl is Disabled)
  assert_eq((state.get_with_string("disposeCalls") : Int32), 1)
}

///|
// language = javascript
extern "js" fn make_mock_clipboard_env(reject_write : Bool) -> @js.Value =
  #|(rejectWrite) => {
  #|  const hadNav = Object.prototype.hasOwnProperty.call(globalThis, "navigator");
  #|  const prevNavDesc = Object.getOwnPropertyDescriptor(globalThis, "navigator");
  #|  const state = {
  #|    writes: [],
  #|    reads: 0,
  #|    addonBase64Arg: "unset",
  #|    addonProviderArg: null,
  #|    oscHandlers: [],
  #|    addonHandlerCalls: 0,
  #|    disposedCount: 0,
  #|  };
  #|  Object.defineProperty(globalThis, "navigator", {
  #|    configurable: true,
  #|    writable: true,
  #|    value: {
  #|      clipboard: {
  #|        readText() {
  #|          state.reads += 1;
  #|          return Promise.resolve("secret-token");
  #|        },
  #|        writeText(text) {
  #|          state.writes.push(text);
  #|          if (rejectWrite) return Promise.reject(new Error("denied"));
  #|          return Promise.resolve();
  #|        },
  #|      },
  #|    },
  #|  });
  #|  const parser = {
  #|    registerOscHandler(id, cb) {
  #|      const entry = { id, cb };
  #|      state.oscHandlers.push(entry);
  #|      return {
  #|        dispose() {
  #|          state.disposedCount += 1;
  #|          const idx = state.oscHandlers.indexOf(entry);
  #|          if (idx >= 0) state.oscHandlers.splice(idx, 1);
  #|        },
  #|      };
  #|    },
  #|  };
  #|  class MockClipboardAddon {
  #|    constructor(base64, provider) {
  #|      state.addonBase64Arg = base64;
  #|      state.addonProviderArg = provider;
  #|    }
  #|    activate(term) {
  #|      this._sub = term.parser.registerOscHandler(52, (data) => {
  #|        state.addonHandlerCalls += 1;
  #|        const sep = data.indexOf(";");
  #|        if (sep < 0) return true;
  #|        const sel = data.slice(0, sep);
  #|        const payload = data.slice(sep + 1);
  #|        if (payload === "?") {
  #|          state.addonProviderArg.readText(sel);
  #|          return true;
  #|        }
  #|        state.addonProviderArg.writeText(sel, atob(payload));
  #|        return true;
  #|      });
  #|    }
  #|    dispose() {
  #|      state.disposedCount += 1;
  #|      this._sub?.dispose();
  #|    }
  #|  }
  #|  return {
  #|    state,
  #|    parser,
  #|    mod: { ClipboardAddon: MockClipboardAddon },
  #|    dispatchOsc52(data) {
  #|      // Match xterm OscParser: try the most recently registered handler first.
  #|      for (let i = state.oscHandlers.length - 1; i >= 0; i--) {
  #|        if (state.oscHandlers[i].id !== 52) continue;
  #|        if (state.oscHandlers[i].cb(data) === true) return true;
  #|      }
  #|      return false;
  #|    },
  #|    restore() {
  #|      if (hadNav && prevNavDesc) Object.defineProperty(globalThis, "navigator", prevNavDesc);
  #|      else delete globalThis.navigator;
  #|    },
  #|  };
  #|}

///|
test "install_clipboard allows visible OSC 52 writes and blocks reads and hidden tabs" {
  let mock = make_mock_runtime()
  defer {
    let _ : @js.Value = mock.apply_with_string("restore", no_args())
  }
  let env = make_mock_clipboard_env(false)
  defer {
    let _ : @js.Value = env.apply_with_string("restore", no_args())
  }
  let term : @js.Value = mock.get_with_string("term")
  let parser : @js.Value = env.get_with_string("parser")
  term.set_with_string("parser", parser)
  // Ensure mock loadAddon invokes addon.activate(term).
  let prev_load : @js.Value = term.get_with_string("loadAddon")
  let activate_load = (addon : @js.Value) => {
    let _ : @js.Value = prev_load.apply_with_string("call", [term, addon])
    if js_prop(addon, "activate") is Some(_) {
      let _ : @js.Value = addon.apply_with_string("activate", [term])
    }
  }
  term.set_with_string("loadAddon", @js.Value::cast_from(activate_load))

  let handle = make_test_handle(mock)
  let state : @js.Value = env.get_with_string("state")
  handle.mounted.install_clipboard(env.get_with_string("mod"))

  // First arg (base64) must be undefined so ClipboardAddon keeps its UTF-8 decoder.
  assert_true(
    (state.get_with_string("addonBase64Arg") : @js.Value).is_undefined(),
  )

  // OSC 52 read query (`?`) is intercepted by the guard before ClipboardAddon.
  let read_handled : Bool = env.apply_with_string("dispatchOsc52", [
    @js.Value::cast_from("c;?"),
  ])
  assert_true(read_handled)
  assert_eq((state.get_with_string("addonHandlerCalls") : Int32), 0)
  assert_eq((state.get_with_string("reads") : Int32), 0)

  // Defense in depth: calling provider.readText directly never reads system clipboard.
  let provider : @js.Value = state.get_with_string("addonProviderArg")
  let read_text : String = provider.apply_with_string("readText", [
    @js.Value::cast_from("c"),
  ])
  assert_eq(read_text, "")
  assert_eq((state.get_with_string("reads") : Int32), 0)

  // Visible terminal OSC 52 write ("hello") reaches navigator.clipboard.writeText.
  let write_handled : Bool = env.apply_with_string("dispatchOsc52", [
    @js.Value::cast_from("c;aGVsbG8="),
  ])
  assert_true(write_handled)
  assert_eq((state.get_with_string("addonHandlerCalls") : Int32), 1)
  let writes : @js.Value = state.get_with_string("writes")
  assert_eq((writes.get_with_string("length") : Int32), 1)
  assert_eq((writes.get_with_index(0) : String), "hello")

  // Non-clipboard selection ("p") is ignored.
  let _ : @js.Value = env.apply_with_string("dispatchOsc52", [
    @js.Value::cast_from("p;aGVsbG8="),
  ])
  assert_eq((writes.get_with_string("length") : Int32), 1)

  // Hidden tab cannot overwrite the system clipboard.
  handle.mounted.visible = false
  let _ : @js.Value = env.apply_with_string("dispatchOsc52", [
    @js.Value::cast_from("c;aGlkZGVu"),
  ])
  assert_eq((writes.get_with_string("length") : Int32), 1)
}

///|

///|
// language = javascript
extern "js" fn make_mock_web_links_mod() -> @js.Value =
  #|() => {
  #|  const state = { activated: null, constructCalls: 0 };
  #|  class MockWebLinksAddon {
  #|    constructor(handler) {
  #|      state.constructCalls += 1;
  #|      state.activated = handler;
  #|    }
  #|    dispose() {}
  #|  }
  #|  return { state, mod: { WebLinksAddon: MockWebLinksAddon } };
  #|}

///|
test "install_link_handlers routes OSC 8 linkHandler and WebLinksAddon through on_link" {
  let mock = make_mock_runtime()
  defer {
    let _ : @js.Value = mock.apply_with_string("restore", no_args())
  }
  let web_links = make_mock_web_links_mod()
  let wl_state : @js.Value = web_links.get_with_string("state")
  let handle = make_test_handle(mock)
  let received : Array[String] = []
  handle.mounted.install_link_handlers(
    web_links.get_with_string("mod"),
    url => {
      received.push(url)
      @cmd.none
    },
    _ => (),
  )
  assert_eq((wl_state.get_with_string("constructCalls") : Int32), 1)
  let options : @js.Value = handle.mounted.term.get_with_string("options")
  let handler : @js.Value = options.get_with_string("linkHandler")
  assert_false(handler.is_undefined())
  // Leave allowNonHttpProtocols unset so xterm core restricts OSC 8 to http(s).
  assert_true(
    (handler.get_with_string("allowNonHttpProtocols") : @js.Value).is_undefined(),
  )
  let _ : @js.Value = handler.apply_with_string("activate", [
    @js.Object::new().to_value(),
    @js.Value::cast_from("https://moonbitlang.com/docs"),
  ])
  let wl_activate : @js.Value = wl_state.get_with_string("activated")
  let _ : @js.Value = wl_activate.apply_with_string("call", [
    @js.Object::new().to_value(),
    @js.Object::new().to_value(),
    @js.Value::cast_from("https://example.com/plain"),
  ])
  assert_eq(received, [
    "https://moonbitlang.com/docs", "https://example.com/plain",
  ])

  // After unmount, late link activation is ignored.
  handle.mounted.unmounted = true
  let _ : @js.Value = handler.apply_with_string("activate", [
    @js.Object::new().to_value(),
    @js.Value::cast_from("https://example.com/ignored"),
  ])
  assert_eq(received, [
    "https://moonbitlang.com/docs", "https://example.com/plain",
  ])
}
