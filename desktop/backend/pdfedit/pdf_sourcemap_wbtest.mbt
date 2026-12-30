///|
test "Typst markup escapes round-trip as literal PDF text" {
  let text =
    #|价格 $100 #tag file_name [draft] *bold* `code` <id> @me ~ "x" 'y' \# 𠮷
  let source =
    #|价格 \$100 \#tag file\_name \[draft\] \*bold\* \`code\` \<id\> \@me \~ \"x\" \'y\' \\\# 𠮷
  assert_eq(escape_typst_literal(text, at_line_start=false), Some(source))
  assert_eq(unescape_typst_literal(source), Some(text))
}

///|
test "Typst preserves edge and repeated spaces without changing ordinary word gaps" {
  for
    (text, source) in [
      ("one two", "one two"),
      ("one  two", "one \\u{20}two"),
      ("  𠮷   字  ", "\\u{20}\\u{20}𠮷 \\u{20}\\u{20}字\\u{20}\\u{20}"),
      ("\\u{20} ", "\\\\u{20}\\u{20}"),
    ] {
    assert_eq(escape_typst_literal(text, at_line_start=false), Some(source))
    assert_eq(unescape_typst_literal(source), Some(text))
  }
}

///|
test "Typst source matching declines unsupported escapes and block syntax" {
  for source in ["trailing\\", "\\u{23}", "\\u{20", "\\ ", "\\x"] {
    assert_eq(unescape_typst_literal(source), None)
  }
  for text in ["= Heading", "1. Item", "a\nb", "a // b", "/* x */", "--"] {
    assert_eq(escape_typst_literal(text, at_line_start=true), None)
  }
}
