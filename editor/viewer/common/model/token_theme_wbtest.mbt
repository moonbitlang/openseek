///| Unit tests for the engine tag -> metadata word theme bridge
/// (`token_theme.mbt`): packing round-trips through the `TokenMetadata`
/// decoders, and each tag yields the expected `mtk<colorId>` class.

///|
const TEST_FONT_STYLE_ITALIC : Int32 = 1

///|
const TEST_FONT_STYLE_BOLD : Int32 = 2

///|
fn metadata_language_id(metadata : UInt32) -> Int32 {
  ((metadata >> @common_tokens.METADATA_LANGUAGEID_OFFSET) & 0xffU).reinterpret_as_int()
}

///|
fn metadata_token_type(metadata : UInt32) -> Int32 {
  ((metadata >> @common_tokens.METADATA_TOKEN_TYPE_OFFSET) & 0x3U).reinterpret_as_int()
}

///|
fn metadata_font_style(metadata : UInt32) -> Int32 {
  ((metadata >> @common_tokens.METADATA_FONT_STYLE_OFFSET) & 0xfU).reinterpret_as_int()
}

///|
fn metadata_foreground(metadata : UInt32) -> Int32 {
  ((metadata >> @common_tokens.METADATA_FOREGROUND_OFFSET) & 0x1ffU).reinterpret_as_int()
}

///|
test "tag_to_metadata round-trips through the TokenMetadata decoders" {
  // Foreground color id survives the pack/unpack.
  let keyword = tag_to_metadata(@highlight.Tag::new(Keyword))
  assert_eq(metadata_foreground(keyword), 3)
  assert_eq(metadata_font_style(keyword), @common_tokens.FONT_STYLE_NONE)
  assert_eq(
    metadata_token_type(keyword),
    @common_tokens.STANDARD_TOKEN_TYPE_OTHER,
  )
  // Strong text packs the bold bit into the font-style field.
  let strong = tag_to_metadata(@highlight.Tag::new(Strong))
  assert_eq(metadata_font_style(strong), TEST_FONT_STYLE_BOLD)
  let emphasis = tag_to_metadata(@highlight.Tag::new(Emphasis))
  assert_eq(metadata_font_style(emphasis), TEST_FONT_STYLE_ITALIC)
  // The language id is packed into the language field.
  let lang_kw = tag_to_metadata(@highlight.Tag::new(Keyword), language_id=7)
  assert_eq(metadata_language_id(lang_kw), 7)
}

///|
test "combined font styles augment the mtk class" {
  let metadata = pack_token_metadata(
    foreground=7,
    standard_token_type=@common_tokens.STANDARD_TOKEN_TYPE_COMMENT,
    font_style=TEST_FONT_STYLE_ITALIC | TEST_FONT_STYLE_BOLD,
    language_id=0,
  )
  assert_eq(
    @common_tokens.TokenMetadata(metadata).get_class_name(),
    "mtk7 mtki mtkb",
  )
}

///|
test "default color map resolves mtk classes to the workbench token vars" {
  let color_map = default_token_color_map()
  // Foreground color ids index straight into the map.
  assert_eq(color_map[1], "var(--vscode-editor-foreground)")
  assert_eq(color_map[3], "var(--vscode-token-keyword)")
  assert_eq(color_map[7], "var(--vscode-token-comment)")
  // Inline style for a keyword token resolves through the map.
  let keyword = tag_to_metadata(@highlight.Tag::new(Keyword))
  assert_eq(
    @common_tokens.LineTokens([1U, keyword], "x", @services.language_id_codec)
    .inflate()
    .get_inline_style(0, color_map),
    "color: var(--vscode-token-keyword);",
  )
}

///|
test "tags map onto the mtk palette" {
  let cases : Array[(@highlight.TokenType, String)] = [
    (Keyword, "mtk3"),
    (Variable, "mtk4"),
    (Function, "mtk10"),
    (Type, "mtk9"),
    (Property, "mtk4"),
    (String, "mtk5"),
    (Number, "mtk6"),
    (Comment, "mtk7"),
    (Operator, "mtk8"),
    (Punctuation, "mtk8"),
    (Tag, "mtk3"),
    (Attribute, "mtk4"),
    (Regexp, "mtk12"),
    (Escape, "mtk11"),
    (Meta, "mtk9"),
    (Heading, "mtk3"),
    (Link, "mtk10"),
    (Emphasis, "mtk1 mtki"),
    (Strong, "mtk1 mtkb"),
    (Quote, "mtk7"),
    (Inserted, "mtk1"),
    (Deleted, "mtk1"),
    (Invalid, "mtk13"),
  ]
  // The cases cover every engine token type exactly once.
  assert_eq(cases.length(), @highlight.token_types.length())
  for token_type in @highlight.token_types {
    let count = cases.filter(case => case.0 == token_type).length()
    assert_eq(count, 1, msg=token_type.name())
  }
  for (token_type, expected) in cases {
    let metadata = tag_to_metadata(@highlight.Tag::new(token_type))
    assert_eq(
      @common_tokens.TokenMetadata(metadata).get_class_name(),
      expected,
      msg="\{token_type.name()}",
    )
  }
}

///|
test "modifiers keep their token type's color except readonly variables" {
  let class_of = (tag : @highlight.Tag) => {
    @common_tokens.TokenMetadata(tag_to_metadata(tag)).get_class_name()
  }
  let variable = @highlight.Tag::new(Variable)
  // A readonly variable (constant, JS atom) keeps the legacy constant color.
  assert_eq(class_of(variable.add(Readonly)), "mtk3")
  assert_eq(class_of(variable.add(Builtin).add(Readonly)), "mtk3")
  // Other modifiers leave the color alone.
  assert_eq(class_of(variable.add(Declaration)), "mtk4")
  assert_eq(class_of(@highlight.Tag::new(Type).add(Builtin)), "mtk9")
  assert_eq(class_of(@highlight.Tag::new(Comment).add(Doc)), "mtk7")
  assert_eq(class_of(@highlight.Tag::new(Property).add(Readonly)), "mtk4")
}

///|
test "tags carry standard token types and the language id" {
  let comment = tag_to_metadata(
    @highlight.Tag::new(Comment).add(Doc),
    language_id=5,
  )
  assert_eq(
    metadata_token_type(comment),
    @common_tokens.STANDARD_TOKEN_TYPE_COMMENT,
  )
  assert_eq(metadata_language_id(comment), 5)
  assert_eq(
    metadata_token_type(tag_to_metadata(@highlight.Tag::new(String))),
    @common_tokens.STANDARD_TOKEN_TYPE_STRING,
  )
  assert_eq(
    metadata_token_type(tag_to_metadata(@highlight.Tag::new(Escape))),
    @common_tokens.STANDARD_TOKEN_TYPE_STRING,
  )
  assert_eq(
    metadata_token_type(tag_to_metadata(@highlight.Tag::new(Regexp))),
    @common_tokens.STANDARD_TOKEN_TYPE_REGEX,
  )
  // A quote shares the comment color but is not a comment for Monaco.
  assert_eq(
    metadata_token_type(tag_to_metadata(@highlight.Tag::new(Quote))),
    @common_tokens.STANDARD_TOKEN_TYPE_OTHER,
  )
  // A JSON key is a Property: unlike the legacy String tag, it carries no
  // string token type.
  assert_eq(
    metadata_token_type(tag_to_metadata(@highlight.Tag::new(Property))),
    @common_tokens.STANDARD_TOKEN_TYPE_OTHER,
  )
}
