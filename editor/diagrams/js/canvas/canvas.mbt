///|
/// Raw Canvas 2D `TextMetrics` values in CSS pixels for one text run.
pub(all) struct TextMetrics {
  width : Double
  font_ascent : Double
  font_descent : Double
  actual_left : Double
  actual_right : Double
  actual_ascent : Double
  actual_descent : Double
}

///|
fn host_is_available() -> Int32 = "js_canvas" "is_available"

///|
fn host_font_epoch() -> Int32 = "js_canvas" "font_epoch"

///|
fn host_document_font_stack(property : String, fallback : String) -> String = "js_canvas" "document_font_stack"

///|
fn host_measure_text(
  font : String,
  stretch : String,
  text : String,
) -> @js_number_array.NumberArray = "js_canvas" "measure_text"

///|
/// Whether the host browser environment can create a Canvas 2D context.
pub fn is_available() -> Bool {
  host_is_available() != 0
}

///|
/// Monotonic counter incremented by the host when `document.fonts` finishes
/// loading or errors, allowing Wasm-side measurement caches to invalidate.
pub fn font_epoch() -> Int32 {
  host_font_epoch()
}

///|
/// Resolves a CSS font-family custom property from `document.documentElement`,
/// falling back to `fallback` and validating usability in Canvas font shorthand.
/// Returns an empty string when no DOM is available or the stack is invalid.
pub fn document_font_stack(property~ : String, fallback~ : String) -> String {
  host_document_font_stack(property, fallback)
}

///|
/// Measures a single text run on the shared offscreen Canvas 2D context.
pub fn measure_text(
  font~ : String,
  text~ : String,
  stretch~ : String = "normal",
) -> TextMetrics {
  let raw = host_measure_text(font, stretch, text)
  {
    width: raw[0],
    font_ascent: raw[1],
    font_descent: raw[2],
    actual_left: raw[3],
    actual_right: raw[4],
    actual_ascent: raw[5],
    actual_descent: raw[6],
  }
}
