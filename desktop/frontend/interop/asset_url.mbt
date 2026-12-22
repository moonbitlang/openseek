///|
fn is_safe_same_origin_asset_base(base : String) -> Bool {
  guard !base.is_empty() && base.has_prefix("/") && !base.has_prefix("//") else {
    return false
  }
  for ch in base {
    let code = ch.to_int()
    if code <= 0x20 || code == 0x7F || ch == '\\' || ch == '?' || ch == '#' {
      return false
    }
  }
  for seg in base.split("/") {
    if seg == ".." {
      return false
    }
  }
  true
}

///|
fn resolve_asset_url_with_base(
  asset_url : String,
  asset_base : String,
) -> String {
  let mut end = asset_base.length()
  while end > 0 && asset_base.code_unit_at(end - 1) == '/' {
    end -= 1
  }
  let base = asset_base[0:end].to_owned()
  if is_safe_same_origin_asset_base(base) && asset_url.has_prefix("/assets/") {
    "\{base}\{asset_url}"
  } else {
    asset_url
  }
}

///|
// language = javascript
extern "js" fn current_asset_base() -> String =
  #|() => typeof globalThis.__OPENSEEK_ASSET_BASE__ === "string" ? globalThis.__OPENSEEK_ASSET_BASE__ : ""

///|
/// Resolve a root-absolute `/assets/...` URL against the optional same-origin
/// release asset base published by Cloud Web (`__OPENSEEK_ASSET_BASE__`).
/// Desktop/Host builds leave the base unset and receive `asset_url` unchanged.
pub fn resolve_asset_url(asset_url : String) -> String {
  resolve_asset_url_with_base(asset_url, current_asset_base())
}
