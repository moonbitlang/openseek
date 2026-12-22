///|
/// A JavaScript `string | null` value across the WasmGC boundary (with
/// `use-js-builtin-string` enabled).
#external
pub type NullableString

///|
extern "wasm" fn make_null() -> NullableString =
  #|(func (result externref) (ref.null extern))

///|
extern "wasm" fn cast_string(value : String) -> NullableString =
  #|(func (param externref) (result externref) (local.get 0))

///|
/// Returns JavaScript `null`.
///
/// Kept as a function rather than a top-level `let` because MoonBit's WasmGC
/// backend guards `#external` globals with `ref.as_non_null`, which traps on
/// `ref.null extern`.
pub fn NullableString::null() -> NullableString {
  make_null()
}

///|
/// Wraps a MoonBit `String` as a non-null JS string without host imports.
pub fn NullableString::NullableString(value : String) -> NullableString {
  cast_string(value)
}

///|
/// Converts `String?` to `string | null` for JS callers.
pub fn NullableString::from_option(value : String?) -> NullableString {
  match value {
    Some(text) => NullableString(text)
    None => NullableString::null()
  }
}
