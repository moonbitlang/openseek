///|
/// A `read` result for one file: its heading, numbered rows and status line.
fn read_result(path : String, source : Array[String]) -> String {
  let rows = [ for index, line in source => "\{index + 1} |\{line}" ]
  let status = "<system>start_line=1 shown_lines=\{source.length()} total_lines=\{source.length()} truncated=false</system>"
  ["=== \{Json::string(path).stringify()} ===", ..rows, status].join("\n")
}

///|
/// The style of the segment in `line` whose text is `text`.
fn style_of(line : Array[@highlight.Segment], text : String) -> @style.Style? {
  for segment in line {
    if segment.text == text {
      return Some(segment.style)
    }
  }
  None
}

///|
let keyword : @style.Style = Style(foreground=Basic(Magenta))

///|
let string : @style.Style = Style(foreground=Basic(Green))

///|
let literal : @style.Style = Style(foreground=Basic(Yellow))

///|
test "a read MoonBit file previews with coloured source" {
  let preview = @preview.tool_output(
    read_result("src/main.mbt", [
      "fn main {", "  let x : Int = 42 // answer", "  println(\"hi\")", "}",
    ]),
    6,
  )
  assert_eq(preview.length(), 6)
  // The heading, line numbers and status stay dim.
  assert_eq(preview[0], [
    { text: "=== \"src/main.mbt\" ===", style: @style.dim, },
  ])
  assert_eq(preview[1][0], { text: "1 |", style: @style.dim, })
  assert_eq(preview[5].length(), 1)
  assert_eq(preview[5][0].style, @style.dim)
  // The source is coloured, and each row still reads as the file's line.
  assert_eq(style_of(preview[1], "fn"), Some(keyword))
  assert_eq(style_of(preview[2], "let"), Some(keyword))
  assert_eq(style_of(preview[2], "Int"), Some(Style(foreground=Basic(Cyan))))
  assert_eq(style_of(preview[2], "42"), Some(literal))
  assert_eq(style_of(preview[2], "// answer"), Some(@style.dim))
  assert_eq(style_of(preview[3], "\"hi\""), Some(string))
  assert_eq(
    preview[2].map(segment => segment.text).join(""),
    "2 |  let x : Int = 42 // answer",
  )
}

///|
test "a read JSON file previews with coloured values" {
  let preview = @preview.tool_output(
    read_result("moon.mod.json", [
      "{", "  \"name\": \"tui\",", "  \"n\": 3, \"ok\": true", "}",
    ]),
    6,
  )
  assert_eq(style_of(preview[2], "\"tui\""), Some(string))
  assert_eq(style_of(preview[3], "3"), Some(literal))
  assert_eq(style_of(preview[3], "true"), Some(literal))
  // Keys and punctuation keep the terminal's own colour.
  assert_eq(style_of(preview[2], "  \"name\": "), Some(@style.default))
}

///|
test "rows after the elided middle are highlighted afresh" {
  let source = ["/* opens", "a", "b", "c", "d", "still inside */"]
  let preview = @preview.tool_output(read_result("a.js", source), 6)
  // Heading, rows 1-2, the gap, row 6 and the status line.
  assert_eq(preview.length(), 6)
  assert_eq(preview[2], [
    { text: "2 |", style: @style.dim, },
    { text: "a", style: @style.dim, },
  ])
  assert_eq(preview[3], [{ text: "... +3 lines", style: @style.dim, }])
  // The comment's opening line was elided, so its end is not coloured as one.
  assert_eq(preview[4], [
    { text: "6 |", style: @style.dim, },
    { text: "still inside */", style: @style.default, },
  ])
}

///|
test "each file of a batch read is highlighted in its own language" {
  let content = read_result("a.toml", ["# config"]) +
    "\n" +
    read_result("b.mbt", ["// note", "fn f() -> Unit {}"])
  let preview = @preview.tool_output(content, 10)
  assert_eq(style_of(preview[1], "# config"), Some(@style.dim))
  assert_eq(style_of(preview[5], "fn"), Some(keyword))
}

///|
test "other tool output stays dim" {
  for
    content in [
      // Shell output, and a file of a language the TUI does not highlight.
      "$ moon test\nTotal tests: 3, passed: 3",
      read_result("Makefile", ["all:"]),
      // A section without its status line is not a complete read result.
      "=== \"main.mbt\" ===\n1 |fn main {}\nmissing footer",
      // Neither is a heading whose path is not a JSON string.
      "=== main.mbt ===\n1 |fn main {}\n<system>status</system>",
    ] {
    let preview = @preview.tool_output(content, 6)
    assert_eq(
      preview,
      [
        for line in @preview.compact_lines(content, 6) => {
          [{ text: line, style: @style.dim, }]
        }
      ],
    )
  }
}

///|
test "compact_lines keeps head and tail around a gap marker" {
  assert_eq(@preview.compact_lines("a\nb\nc", 6), ["a", "b", "c"])
  assert_eq(@preview.compact_lines("1\n2\n3\n4\n5\n6\n7\n8", 6), [
    "1", "2", "3", "... +3 lines", "7", "8",
  ])
  assert_eq(@preview.compact_lines("1\n2\n3", 1), ["... +3 lines"])
  assert_eq(@preview.compact_lines("  \n ", 6), [])
}
