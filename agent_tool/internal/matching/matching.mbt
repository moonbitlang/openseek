///|
/// Normalize CRLF (`\r\n`) to LF (`\n`) for matching purposes. Returns
/// the normalized content and an offset map: `offset_map[i]` = position in
/// the original content corresponding to normalized position `i`. Use this
/// to map match offsets found in the normalized content back to the
/// original content for the actual replacement.
pub fn normalize_content_for_matching(
  content : String,
) -> (String, Array[Int32]) {
  let result = StringBuilder()
  let map : Array[Int32] = []
  let mut rest = content[:]
  let mut i = 0
  while rest is [ch, .. tail] {
    if ch == '\r' && tail is ['\n', .. after] {
      map.push(i)
      result.write_char('\n')
      rest = after
      i += 2
      continue
    }
    // One map entry per output code unit: a surrogate pair maps both units.
    for unit in 0..<ch.utf16_len() {
      map.push(i + unit)
    }
    result.write_char(ch)
    rest = tail
    i += ch.utf16_len()
  }
  (result.to_string(), map)
}

///|
/// Replace curly/smart quotes with straight quotes for matching.
/// Curly quotes cannot be output by language models, so this normalization
/// bridges the gap between what the model can produce and what the file
/// actually contains.
pub fn normalize_quotes(s : String) -> String {
  s
  .replace_all(old="\u{2018}", new="'")
  .replace_all(old="\u{2019}", new="'")
  .replace_all(old="\u{201C}", new="\"")
  .replace_all(old="\u{201D}", new="\"")
}

///|
/// Find a match after normalizing both `body` and `needle` with
/// `normalize_quotes`. The returned offset is in the original (un-quote-
/// normalized) body, because quote normalization does not change character
/// positions (curly and straight quotes are both single characters).
pub fn find_quote_normalized_match(body : String, needle : String) -> Int32? {
  let norm_body = normalize_quotes(body)
  let norm_needle = normalize_quotes(needle)
  norm_body.find(norm_needle)
}
