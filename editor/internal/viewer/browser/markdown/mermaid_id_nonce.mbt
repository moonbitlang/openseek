///|
fn new_mermaid_id_nonce() -> String {
  let crypto : @js.Nullable[@js.Value] = @js.globalThis.get_with_string(
    "crypto",
  )
  if crypto.to_option() is Some(crypto) {
    if is_js_function(crypto.get_with_string("randomUUID")) {
      return crypto.apply_with_string(
        "randomUUID",
        ([] : FixedArray[@js.Value]),
      )
    }
    if is_js_function(crypto.get_with_string("getRandomValues")) {
      let words : @js.Value = @js.globalThis.new_with_string("Uint32Array", [4])
      let words : @js.Value = crypto.apply_with_string("getRandomValues", [
        words,
      ])
      let array : @js.Value = @js.globalThis.get_with_string("Array")
      let words : FixedArray[@js.Value] = array.apply_with_string("from", [
        words,
      ])
      words
      .map(word => (word.apply_with_string("toString", [36]) : String))
      .join("-")
    } else {
      fallback_mermaid_nonce()
    }
  } else {
    fallback_mermaid_nonce()
  }
}

///|
fn fallback_mermaid_nonce() -> String {
  let date : @js.Value = @js.globalThis.get_with_string("Date")
  let now : @js.Value = date.apply_with_string(
    "now",
    ([] : FixedArray[@js.Value]),
  )
  let now : String = now.apply_with_string("toString", [36])
  let math : @js.Value = @js.globalThis.get_with_string("Math")
  let random : @js.Value = math.apply_with_string(
    "random",
    ([] : FixedArray[@js.Value]),
  )
  let random : @js.Value = random.apply_with_string("toString", [36])
  let suffix : String = random.apply_with_string("slice", [2])
  "\{now}-\{suffix}"
}
