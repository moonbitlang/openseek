///|
/// Copy preserves the original frontmatter; the preview renders only the body.
#derive(Eq)
priv struct SkillDocument {
  source : String
  body : String
}

///|
fn parse_skill_document(source : String) -> SkillDocument {
  let plain = { source, body: source, }
  guard source.split_once("\n") is Some((first, rest)) else { return plain }
  let marker = first.trim()
  guard marker.strip_prefix("\u{feff}").unwrap_or(marker).trim() == "---" else {
    return plain
  }
  for remaining = rest {
    let (line, tail) = remaining.split_once("\n").unwrap_or((remaining, ""))
    let marker = line.trim()
    if marker == "---" || marker == "..." {
      break { source, body: tail.to_owned(), }
    }
    guard !tail.is_empty() else { break plain }
    continue tail
  }
}

///|
test "skill preview omits closed frontmatter but copies the complete document" {
  let source = "\u{feff}---\r\nname: widget\r\ndescription: >-\r\n  Build widgets\r\nlicense: MIT\r\n---\r\n\r\n# Instructions\r\nUse it."
  let document = parse_skill_document(source)
  assert_eq(document.source, source)
  assert_eq(document.body, "\r\n# Instructions\r\nUse it.")
  assert_eq(parse_skill_document("---\nname: widget\n...").body, "")
}

///|
test "skill documents keep ordinary markdown and unterminated headers" {
  for source in ["# Title\nbody", "---\nname: widget\n# missing close\n# body"] {
    assert_eq(parse_skill_document(source).body, source)
  }
}
