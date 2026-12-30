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
  #|    dimensionsCallbacks: [],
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
  #|    onData() { return { dispose() {} }; },
  #|    onBinary() { return { dispose() {} }; },
  #|    onResize() { return { dispose() {} }; },
  #|    onDimensionsChange(cb) {
  #|      state.dimensionsCallbacks.push(cb);
  #|      return { dispose() {} };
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
  #|    triggerDimensionsChange() {
  #|      for (const cb of state.dimensionsCallbacks) cb({});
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
test "request_fit skips fitting until proposeDimensions returns a valid grid" {
  let mock = make_mock_runtime()
  defer {
    let _ : @js.Value = mock.apply_with_string("restore", no_args())
  }
  let handle = make_test_handle(mock)
  let state : @js.Value = mock.get_with_string("state")
  let undef : @js.Value = mock.get_with_string("nonexistent")
  state.set_with_string("proposedDimensions", undef)
  assert_false(handle.mounted.request_fit())
  assert_eq((state.get_with_string("fitCalls") : Int32), 0)
  let dims = @js.Object::new()
  dims["cols"] = 80
  dims["rows"] = 24
  state.set_with_string("proposedDimensions", dims.to_value())
  assert_true(handle.mounted.request_fit())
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
extern "js" fn make_mock_web_fonts_mod(throw_on_construct : Bool) -> @js.Value =
  #|(throwOnConstruct) => {
  #|  const calls = { constructCalls: 0, disposed: 0 };
  #|  class MockWebFontsAddon {
  #|    constructor() {
  #|      calls.constructCalls += 1;
  #|      if (throwOnConstruct) throw new Error("web fonts init failed");
  #|    }
  #|    dispose() {
  #|      calls.disposed += 1;
  #|    }
  #|  }
  #|  return { mod: { WebFontsAddon: MockWebFontsAddon }, calls };
  #|}

///|
test "install_web_fonts loads WebFontsAddon, tracks disposable, and ignores failures" {
  let mock = make_mock_runtime()
  defer {
    let _ : @js.Value = mock.apply_with_string("restore", no_args())
  }
  let wf = make_mock_web_fonts_mod(false)
  let h = make_test_handle(mock)
  let state : @js.Value = mock.get_with_string("state")
  let calls : @js.Value = wf.get_with_string("calls")
  h.mounted.install_web_fonts(wf.get_with_string("mod"))
  assert_eq((calls.get_with_string("constructCalls") : Int32), 1)
  assert_eq((state.get_with_string("loadAddonCalls") : Int32), 1)
  assert_eq(h.mounted.disposables.length(), 1)
  h.mounted.detach_listeners()
  assert_eq((calls.get_with_string("disposed") : Int32), 1)

  // Absent addon or constructor failure degrades cleanly.
  let h2 = make_test_handle(mock)
  h2.mounted.install_web_fonts(@js.Object::new().to_value())
  h2.mounted.install_web_fonts(
    make_mock_web_fonts_mod(true).get_with_string("mod"),
  )
  assert_eq(h2.mounted.disposables.length(), 0)
}

///|
async test "onDimensionsChange coalesces back-to-back font relayouts into one fit" {
  let mock = make_mock_runtime()
  let state : @js.Value = mock.get_with_string("state")
  let h = make_test_handle(mock)
  h.mounted.install_listeners(_ => (), (_, _) => (), (_, _) => (), _ => {
    @cmd.none
  })
  // Restore globalThis.__openseek_xterm before yielding to other async tests.
  let _ : @js.Value = mock.apply_with_string("restore", no_args())
  // Simulate WebFontsAddon toggling fontFamily fallback -> final synchronously.
  let _ : @js.Value = mock.apply_with_string(
    "triggerDimensionsChange",
    no_args(),
  )
  let _ : @js.Value = mock.apply_with_string(
    "triggerDimensionsChange",
    no_args(),
  )
  assert_eq((state.get_with_string("fitCalls") : Int32), 0)
  @async.sleep(0)
  assert_eq((state.get_with_string("fitCalls") : Int32), 1)
}

///|
test "OSC 52 policy classifies read queries and gates clipboard writes by target, size, and lifecycle" {
  assert_true(is_osc52_read_query("c;?"))
  assert_true(is_osc52_read_query(";?"))
  assert_true(is_osc52_read_query("pc;?"))
  assert_true(is_osc52_read_query("c;?;extra"))
  assert_false(is_osc52_read_query("c;aGVsbG8="))
  assert_false(is_osc52_read_query("c;??"))
  assert_false(is_osc52_read_query("?"))

  let mock = make_mock_runtime()
  defer {
    let _ : @js.Value = mock.apply_with_string("restore", no_args())
  }
  let handle = make_test_handle(mock)

  // Visible active terminal: allow system clipboard targets within size cap.
  assert_true(
    handle.mounted.can_write_osc52_clipboard("", "hello", max_chars=5),
  )
  assert_true(
    handle.mounted.can_write_osc52_clipboard("c", "hello", max_chars=5),
  )
  assert_true(
    handle.mounted.can_write_osc52_clipboard("pc", "hello", max_chars=5),
  )
  assert_false(
    handle.mounted.can_write_osc52_clipboard("p", "hello", max_chars=5),
  )
  assert_false(
    handle.mounted.can_write_osc52_clipboard("s0", "hello", max_chars=5),
  )
  assert_false(
    handle.mounted.can_write_osc52_clipboard("c", "hello!", max_chars=5),
  )

  // Hidden, unmounted, or disposed terminals cannot overwrite the clipboard.
  handle.mounted.visible = false
  assert_false(handle.mounted.can_write_osc52_clipboard("c", "hello"))
  handle.mounted.visible = true
  handle.mounted.unmounted = true
  assert_false(handle.mounted.can_write_osc52_clipboard("c", "hello"))
  handle.mounted.unmounted = false
  handle.mounted.disposed = true
  assert_false(handle.mounted.can_write_osc52_clipboard("c", "hello"))
}

///|
fn make_mock_mouse_event(
  button~ : Int32 = 0,
  meta_key~ : Bool = false,
  ctrl_key~ : Bool = false,
  alt_key~ : Bool = false,
  shift_key~ : Bool = false,
) -> @js.Value {
  let ev = @js.Object::new()
  ev["button"] = button
  ev["metaKey"] = meta_key
  ev["ctrlKey"] = ctrl_key
  ev["altKey"] = alt_key
  ev["shiftKey"] = shift_key
  ev.to_value()
}

///|
fn make_mock_link_term(
  mouse_tracking_mode~ : String = "none",
  selected~ : Bool = false,
) -> @js.Value {
  let modes = @js.Object::new()
  modes["mouseTrackingMode"] = mouse_tracking_mode
  let term = @js.Object::new()
  term["modes"] = modes.to_value()
  term["options"] = @js.Object::new().to_value()
  term["hasSelection"] = () => selected
  term.to_value()
}

///|
test "is_supported_link_url accepts http, https, and file and rejects unsafe schemes" {
  assert_true(is_supported_link_url("https://example.com/docs"))
  assert_true(is_supported_link_url("HTTP://127.0.0.1:8080/"))
  assert_true(is_supported_link_url("file:///Users/alice/src/main.mbt:228"))
  assert_true(is_supported_link_url("FILE://localhost/workspace/a.mbt"))
  assert_true(is_supported_link_url("file:///workspace/中文 路径.mbt"))
  assert_false(is_supported_link_url(""))
  assert_false(is_supported_link_url("   "))
  assert_false(is_supported_link_url("javascript:alert(1)"))
  assert_false(
    is_supported_link_url("data:text/html,<script>alert(1)</script>"),
  )
  assert_false(is_supported_link_url("mailto:user@example.com"))
  assert_false(is_supported_link_url("vscode://file/tmp/a.mbt"))
  assert_false(is_supported_link_url("https://example.com/\nfoo"))
  assert_false(is_supported_link_url("https://example.com/\u{0}foo"))
  assert_false(is_supported_link_url("https://example.com/\u{1f}foo"))
  assert_false(is_supported_link_url("https://example.com/\u{7f}foo"))
}

///|
test "should_activate_link enforces Cmd/Ctrl in TUI mouse mode and preserves normal clicks" {
  let normal_term = make_mock_link_term(mouse_tracking_mode="none")
  let mouse_term = make_mock_link_term(mouse_tracking_mode="vt200")
  let selected_term = make_mock_link_term(
    mouse_tracking_mode="none",
    selected=true,
  )
  let plain_click = make_mock_mouse_event()
  let right_click = make_mock_mouse_event(button=2)
  let cmd_click = make_mock_mouse_event(meta_key=true)
  let ctrl_click = make_mock_mouse_event(ctrl_key=true)
  let alt_click = make_mock_mouse_event(alt_key=true)
  let shift_click = make_mock_mouse_event(shift_key=true)

  // Normal shell mode: plain click and Cmd/Ctrl+click work; right-click,
  // active text selection, macOS Option-click, and non-macOS Shift-click do
  // not activate links.
  assert_true(should_activate_link(normal_term, plain_click, is_apple=true))
  assert_true(should_activate_link(normal_term, plain_click, is_apple=false))
  assert_true(should_activate_link(normal_term, cmd_click, is_apple=true))
  assert_true(should_activate_link(normal_term, ctrl_click, is_apple=false))
  assert_false(should_activate_link(normal_term, right_click, is_apple=true))
  assert_false(should_activate_link(normal_term, alt_click, is_apple=true))
  assert_true(should_activate_link(normal_term, alt_click, is_apple=false))
  assert_true(should_activate_link(normal_term, shift_click, is_apple=true))
  assert_false(should_activate_link(normal_term, shift_click, is_apple=false))
  assert_false(should_activate_link(selected_term, plain_click, is_apple=true))
  assert_false(should_activate_link(selected_term, cmd_click, is_apple=true))

  // TUI mouse-reporting mode: plain clicks go to the TUI; only Cmd+click
  // (macOS) or Ctrl+click (non-macOS) activates links.
  assert_false(should_activate_link(mouse_term, plain_click, is_apple=true))
  assert_false(should_activate_link(mouse_term, plain_click, is_apple=false))
  assert_true(should_activate_link(mouse_term, cmd_click, is_apple=true))
  assert_false(should_activate_link(mouse_term, ctrl_click, is_apple=true))
  assert_true(should_activate_link(mouse_term, ctrl_click, is_apple=false))
  assert_false(should_activate_link(mouse_term, cmd_click, is_apple=false))
  assert_false(should_activate_link(mouse_term, alt_click, is_apple=true))
}

///|
test "install_link_handlers configures OSC 8 linkHandler with allowNonHttpProtocols and filters activation" {
  let mock = make_mock_runtime()
  defer {
    let _ : @js.Value = mock.apply_with_string("restore", no_args())
  }
  let handle = make_test_handle(mock)
  let modes = @js.Object::new()
  modes["mouseTrackingMode"] = "none"
  handle.mounted.term.set_with_string("modes", modes.to_value())
  let activated : Array[String] = []
  let empty_module = @js.Object::new().to_value()
  handle.mounted.install_link_handlers(
    empty_module,
    _ => (),
    url => {
      activated.push(url)
      @cmd.none
    },
    is_apple=true,
  )
  let options : @js.Value = handle.mounted.term.get_with_string("options")
  guard js_prop(options, "linkHandler") is Some(handler) else {
    fail("expected linkHandler to be installed on term.options")
  }
  assert_true(js_bool(handler, "allowNonHttpProtocols"))
  let _ : @js.Value = handler.apply_with_string("activate", [
    make_mock_mouse_event(),
    @js.Value::cast_from("file:///workspace/src/cc/ast.mbt:228"),
    @js.Object::new().to_value(),
  ])
  let _ : @js.Value = handler.apply_with_string("activate", [
    make_mock_mouse_event(),
    @js.Value::cast_from("javascript:alert(1)"),
    @js.Object::new().to_value(),
  ])
  assert_eq(activated, ["file:///workspace/src/cc/ast.mbt:228"])

  // Switch to mouse reporting mode: plain click is ignored, Cmd+click opens.
  modes["mouseTrackingMode"] = "vt200"
  let _ : @js.Value = handler.apply_with_string("activate", [
    make_mock_mouse_event(),
    @js.Value::cast_from("https://example.com/ignored"),
    @js.Object::new().to_value(),
  ])
  let _ : @js.Value = handler.apply_with_string("activate", [
    make_mock_mouse_event(meta_key=true),
    @js.Value::cast_from("https://example.com/opened"),
    @js.Object::new().to_value(),
  ])
  assert_eq(activated, [
    "file:///workspace/src/cc/ast.mbt:228", "https://example.com/opened",
  ])
  handle.mounted.detach_listeners()
}
