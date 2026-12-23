///|
async fn test_fail_without_document() -> Unit {
  let script = @base_browser.LazyModule(() => {
    @assets.load_script("/assets/snapdom.js")
  })
  let style = @base_browser.LazyModule(() => {
    @assets.load_stylesheet("/assets/xterm.css")
  })
  let script_failed = try {
    script.get()
    false
  } catch {
    _ => true
  }
  let style_failed = try {
    style.get()
    false
  } catch {
    _ => true
  }
  assert_true(script_failed)
  assert_true(style_failed)
  assert_eq(script.try_get(), None)
  assert_eq(style.try_get(), None)
}

///|
async fn test_stylesheet_dedup_and_retry() -> Unit {
  let prev_doc : @js.Value = @js.globalThis.get_with_string("document")
  let links : Array[(@js.Object, Map[String, () -> Unit])] = []
  let head = @js.Object::new()
  head["appendChild"] = @js.Value::cast_from((_el : @js.Value) => ())
  let doc = @js.Object::new()
  doc["head"] = head.to_value()
  doc["querySelector"] = @js.Value::cast_from((selector : @js.Value) => {
    let sel : String = selector.cast()
    for entry in links {
      let href : @js.Value = entry.0.to_value().get_with_string("href")
      if !href.is_undefined() && sel.contains((href.cast() : String)) {
        return entry.0.to_value()
      }
    }
    @js.Value::cast_from((@js.Nullable::null() : @js.Nullable[@js.Value]))
  })
  doc["createElement"] = @js.Value::cast_from((_tag : @js.Value) => {
    let el = @js.Object::new()
    let listeners : Map[String, () -> Unit] = Map([])
    el["setAttribute"] = @js.Value::cast_from((
      name : @js.Value,
      value : @js.Value,
    ) => {
      let key : String = name.cast()
      el[key] = value
    })
    el["addEventListener"] = @js.Value::cast_from((
      event_type : @js.Value,
      cb : @js.Value,
      _opts : @js.Value,
    ) => {
      let kind : String = event_type.cast()
      listeners[kind] = () => {
        let _ : @js.Value = cb.apply_with_string("call", [el.to_value()])
      }
    })
    el["remove"] = @js.Value::cast_from(() => {
      for i = 0; i < links.length(); i = i + 1 {
        if physical_equal(links[i].0.to_value(), el.to_value()) {
          ignore(links.remove(i))
          break
        }
      }
    })
    links.push((el, listeners))
    el.to_value()
  })
  @js.globalThis.set_with_string("document", doc.to_value())
  defer @js.globalThis.set_with_string("document", prev_doc)

  let path = "/assets/test-dedup.css"
  let p1 = @js.Promise::from_async(() => {
    try {
      @assets.load_stylesheet(path)
      true
    } catch {
      _ => false
    }
  })
  let p2 = @js.Promise::from_async(() => {
    try {
      @assets.load_stylesheet(path)
      true
    } catch {
      _ => false
    }
  })
  @async.sleep(0)
  assert_eq(links.length(), 1)
  assert_false(@assets.is_stylesheet_loaded(path))

  // Failing the single in-flight <link> fails both waiters and does not cache.
  guard links[0].1.get("error") is Some(fire_error) else {
    fail("expected error listener")
  }
  fire_error()
  assert_false(p1.wait())
  assert_false(p2.wait())
  assert_eq(links.length(), 0)
  assert_false(@assets.is_stylesheet_loaded(path))

  // Retrying creates a fresh <link> and marks the stylesheet loaded on load.
  let p3 = @js.Promise::from_async(() => {
    @assets.load_stylesheet(path)
    true
  })
  @async.sleep(0)
  assert_eq(links.length(), 1)
  guard links[0].1.get("load") is Some(fire_load) else {
    fail("expected load listener")
  }
  fire_load()
  assert_true(p3.wait())
  assert_true(@assets.is_stylesheet_loaded(path))

  // A pre-existing <link> in the DOM without a populated `.sheet` is awaited
  // rather than treated as already loaded.
  let static_path = "/assets/static-pending.css"
  let static_el = @js.Object::new()
  let static_listeners : Map[String, () -> Unit] = Map([])
  static_el["href"] = static_path
  static_el["addEventListener"] = @js.Value::cast_from((
    event_type : @js.Value,
    cb : @js.Value,
    _opts : @js.Value,
  ) => {
    let kind : String = event_type.cast()
    static_listeners[kind] = () => {
      let _ : @js.Value = cb.apply_with_string("call", [static_el.to_value()])
    }
  })
  links.push((static_el, static_listeners))
  let p4 = @js.Promise::from_async(() => {
    @assets.load_stylesheet(static_path)
    true
  })
  @async.sleep(0)
  assert_false(@assets.is_stylesheet_loaded(static_path))
  guard static_listeners.get("load") is Some(fire_static_load) else {
    fail("expected load listener on pre-existing link")
  }
  fire_static_load()
  assert_true(p4.wait())
  assert_true(@assets.is_stylesheet_loaded(static_path))
}

///|
async test "assets loaders handle missing document, deduplication, errors, and pre-existing links" {
  test_fail_without_document()
  test_stylesheet_dedup_and_retry()
}
