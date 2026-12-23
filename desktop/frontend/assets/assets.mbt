// On-demand DOM loaders for frontend stylesheets and classic scripts (xterm,
// snapdom, PDF viewer CSS). URL resolution delegates to `@interop.resolve_asset_url`;
// caching, in-flight deduplication, and retry-on-failure are owned by
// `@base_browser.LazyModule`.

///|
fn asset_head() -> (@js.Value, @js.Value)? {
  guard @interop.js_prop(@js.globalThis, "document") is Some(doc) &&
    @interop.js_prop(doc, "head") is Some(head) else {
    return None
  }
  Some((doc, head))
}

///|
fn is_cross_origin_url(url : String) -> Bool {
  url.has_prefix("http://") || url.has_prefix("https://")
}

///|
fn find_stylesheet_element(doc : @js.Value, href : String) -> @js.Value? {
  guard @interop.js_prop(doc, "querySelector") is Some(_) else { return None }
  let selector = "link[rel=\"stylesheet\"][href=\"\{href}\"]"
  let found : @js.Value = doc.apply_with_string("querySelector", [
    @js.Value::cast_from(selector),
  ])
  if found.is_null() || found.is_undefined() {
    None
  } else {
    Some(found)
  }
}

///|
fn add_once_listener(
  target : @js.Value,
  event_type : String,
  handler : () -> Unit,
) -> Unit {
  let options = @js.Object::new()
  options["once"] = true
  let callback = (_event : @js.Value) => handler()
  let _ : @js.Value = target.apply_with_string("addEventListener", [
    @js.Value::cast_from(event_type),
    @js.Value::cast_from(callback),
    options.to_value(),
  ])
}

///|
fn remove_element(node : @js.Value) -> Unit {
  if @interop.js_prop(node, "remove") is Some(_) {
    let _ : @js.Value = node.apply_with_string(
      "remove",
      ([] : FixedArray[@js.Value]),
    )
  }
}

///|
async fn fetch_stylesheet(path : String) -> Unit {
  guard asset_head() is Some((doc, head)) else {
    fail("document.head is unavailable")
  }
  let url = @interop.resolve_asset_url(path)
  let existing = match find_stylesheet_element(doc, url) {
    Some(link) => Some(link)
    None if url != path => find_stylesheet_element(doc, path)
    None => None
  }
  if existing is Some(link) {
    if @interop.js_prop(link, "sheet") is Some(_) {
      return
    }
    let ok = @base_browser.wait_callback(resolve => {
      add_once_listener(link, "load", () => resolve(true))
      add_once_listener(link, "error", () => resolve(false))
    })
    if !ok {
      fail("failed to load stylesheet: \{url}")
    }
    return
  }
  let ok = @base_browser.wait_callback(resolve => {
    let link : @js.Value = doc.apply_with_string("createElement", [
      @js.Value::cast_from("link"),
    ])
    let _ : @js.Value = link.apply_with_string("setAttribute", [
      @js.Value::cast_from("rel"),
      @js.Value::cast_from("stylesheet"),
    ])
    if is_cross_origin_url(url) {
      let _ : @js.Value = link.apply_with_string("setAttribute", [
        @js.Value::cast_from("crossorigin"),
        @js.Value::cast_from("anonymous"),
      ])
    }
    add_once_listener(link, "load", () => resolve(true))
    add_once_listener(link, "error", () => {
      remove_element(link)
      resolve(false)
    })
    let _ : @js.Value = link.apply_with_string("setAttribute", [
      @js.Value::cast_from("href"),
      @js.Value::cast_from(url),
    ])
    let _ : @js.Value = head.apply_with_string("appendChild", [link])
  })
  if !ok {
    fail("failed to load stylesheet: \{url}")
  }
}

///|
/// Load a stylesheet on demand, sharing one cached `@base_browser.LazyModule`
/// per resolved URL across `load_stylesheet` and `with_stylesheet`. Failed
/// attempts detach automatically so subsequent callers can retry.
pub async fn load_stylesheet(path : String) -> Unit {
  stylesheet_module(path).get()
}

///|
/// One-shot classic script loader. Wrap in `@base_browser.LazyModule` for
/// caching and concurrent deduplication.
pub async fn load_script(path : String) -> Unit {
  guard asset_head() is Some((doc, head)) else {
    fail("document.head is unavailable")
  }
  let url = @interop.resolve_asset_url(path)
  let ok = @base_browser.wait_callback(resolve => {
    let script : @js.Value = doc.apply_with_string("createElement", [
      @js.Value::cast_from("script"),
    ])
    if is_cross_origin_url(url) {
      let _ : @js.Value = script.apply_with_string("setAttribute", [
        @js.Value::cast_from("crossorigin"),
        @js.Value::cast_from("anonymous"),
      ])
    }
    add_once_listener(script, "load", () => resolve(true))
    add_once_listener(script, "error", () => {
      remove_element(script)
      resolve(false)
    })
    let _ : @js.Value = script.apply_with_string("setAttribute", [
      @js.Value::cast_from("src"),
      @js.Value::cast_from(url),
    ])
    let _ : @js.Value = head.apply_with_string("appendChild", [script])
  })
  if !ok {
    fail("failed to load script: \{url}")
  }
}

///|
let stylesheet_modules : Map[String, @base_browser.LazyModule[Unit]] = Map([])

///|
fn stylesheet_module(path : String) -> @base_browser.LazyModule[Unit] {
  let key = @interop.resolve_asset_url(path)
  match stylesheet_modules.get(key) {
    Some(existing) => existing
    None => {
      let created = @base_browser.LazyModule(() => fetch_stylesheet(path))
      stylesheet_modules[key] = created
      created
    }
  }
}

///|
/// Whether `path` has already finished loading through `load_stylesheet` or
/// `with_stylesheet`.
pub fn is_stylesheet_loaded(path : String) -> Bool {
  let key = @interop.resolve_asset_url(path)
  stylesheet_modules.get(key).bind(mod => mod.try_get()) is Some(_)
}

///|
/// Ensure a stylesheet is loaded (cached and deduplicated per path via
/// `LazyModule`), then schedule `on_ready`; on failure schedule `on_error`.
pub fn with_stylesheet(
  path : String,
  on_ready~ : @cmd.Cmd,
  on_error~ : (String) -> @cmd.Cmd,
) -> @cmd.Cmd {
  let mod = stylesheet_module(path)
  @cmd.custom_cmd(scheduler => {
    if mod.try_get() is Some(_) {
      scheduler.add(on_ready)
      return
    }
    @js.Promise::from_async(() => {
      try {
        mod.get()
        scheduler.add(on_ready)
      } catch {
        error => scheduler.add(on_error(error.to_string()))
      }
    })
    |> ignore
  })
}
