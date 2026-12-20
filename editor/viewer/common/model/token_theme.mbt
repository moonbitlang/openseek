///| Maps the highlighting engine's token tags (`bobzhang/codemirror-lang`)
/// onto Monaco's packed token metadata word and the matching `mtk<colorId>`
/// theme color map.
///
/// Monaco decouples *what* a token is (an engine `Tag`, Monarch/TextMate
/// scope, …) from *how* it is encoded for rendering: the renderer only ever
/// sees a 32-bit metadata word (`encoded_token_attributes.mbt`) and resolves
/// its class (`mtk<foregroundColorId>`) against a theme color map. This module
/// is that bridge. It assigns each tag a stable foreground `ColorId` (and, for
/// comments / strings / regexps, a `StandardTokenType`; for emphasis and
/// strong text, a font style), then packs it via the `MetadataConsts` offsets.
/// The mapping is lossy: several tags share a color, so the word records how
/// a token renders, not which tag produced it.

///|
/// Theme foreground `ColorId`s. `1`/`2` are Monaco's reserved default
/// foreground/background (`encoded_token_attributes.mbt`); token colors start at
/// `3`. Indices are the positions into `default_token_color_map`.
const COLOR_ID_KEYWORD : Int32 = 3

///|
const COLOR_ID_VARIABLE : Int32 = 4

///|
const COLOR_ID_STRING : Int32 = 5

///|
const COLOR_ID_NUMBER : Int32 = 6

///|
const COLOR_ID_COMMENT : Int32 = 7

///|
const COLOR_ID_PUNCTUATION : Int32 = 8

///|
const COLOR_ID_TYPE : Int32 = 9

///|
const COLOR_ID_FUNCTION : Int32 = 10

///|
const COLOR_ID_STRING_ESCAPE : Int32 = 11

///|
const COLOR_ID_REGEXP : Int32 = 12

///|
const COLOR_ID_INVALID : Int32 = 13

///|
/// The production color map: `colorId -> CSS color`, indexed by foreground
/// `ColorId`. Reuses the workbench `--vscode-token-*` custom properties so the
/// `mtk<n>` classes follow the workbench theme.
/// Mirrors Monaco's `TokenizationRegistry.getColorMap()` result.
pub fn default_token_color_map() -> Array[String] {
  [
    "", // 0  ColorId.None
     "var(--vscode-editor-foreground)", // 1  default foreground
     "var(--vscode-editor-background)", // 2  default background
     "var(--vscode-token-keyword)", // 3  COLOR_ID_KEYWORD
     "var(--vscode-token-variable)", // 4  COLOR_ID_VARIABLE
     "var(--vscode-token-string)", // 5  COLOR_ID_STRING
     "var(--vscode-token-number)", // 6  COLOR_ID_NUMBER
     "var(--vscode-token-comment)", // 7  COLOR_ID_COMMENT
     "var(--vscode-token-punctuation)", // 8  COLOR_ID_PUNCTUATION
     "var(--vscode-token-type)", // 9  COLOR_ID_TYPE
     "var(--vscode-token-function)", // 10 COLOR_ID_FUNCTION
     "var(--vscode-token-string-escape)", // 11 COLOR_ID_STRING_ESCAPE
     "var(--vscode-token-regexp)", // 12 COLOR_ID_REGEXP
     "var(--vscode-token-invalid)", // 13 COLOR_ID_INVALID
  ]
}

///|
/// Monaco font-style bits. They match the private `FONT_STYLE_*` values in
/// `viewer/common/tokens`.
const FONT_STYLE_ITALIC : Int32 = 1

///|
const FONT_STYLE_BOLD : Int32 = 2

///|
/// The foreground `ColorId` for a tag. Groupings follow the
/// `--vscode-token-*` palette: punctuation and operators share one color,
/// tags and headings take the keyword color, and a `Readonly` variable keeps the constant color; the other modifiers keep
/// their token type's color.
fn tag_foreground_color_id(tag : @highlight.Tag) -> Int32 {
  match tag.token_type() {
    Keyword | Tag | Heading => COLOR_ID_KEYWORD
    Variable if tag.has(Readonly) => COLOR_ID_KEYWORD
    Variable | Property | Attribute => COLOR_ID_VARIABLE
    String => COLOR_ID_STRING
    Number => COLOR_ID_NUMBER
    Comment | Quote => COLOR_ID_COMMENT
    Operator | Punctuation => COLOR_ID_PUNCTUATION
    Type | Meta => COLOR_ID_TYPE
    Function | Link => COLOR_ID_FUNCTION
    Escape => COLOR_ID_STRING_ESCAPE
    Regexp => COLOR_ID_REGEXP
    Invalid => COLOR_ID_INVALID
    Emphasis | Strong | Inserted | Deleted =>
      @common_tokens.COLOR_ID_DEFAULT_FOREGROUND
  }
}

///|
/// The 2-bit `StandardTokenType` for a tag. Only comments, strings
/// (including escapes) and regexps carry a non-`Other` type (Monaco uses these
/// for bracket matching, electric characters, autoclosing, …).
fn tag_standard_token_type(tag : @highlight.Tag) -> Int32 {
  match tag.token_type() {
    Comment => @common_tokens.STANDARD_TOKEN_TYPE_COMMENT
    String | Escape => @common_tokens.STANDARD_TOKEN_TYPE_STRING
    Regexp => @common_tokens.STANDARD_TOKEN_TYPE_REGEX
    _ => @common_tokens.STANDARD_TOKEN_TYPE_OTHER
  }
}

///|
/// Font style implied by a tag: Markdown emphasis is italic and
/// strong text is bold.
fn tag_font_style(tag : @highlight.Tag) -> Int32 {
  match tag.token_type() {
    Emphasis => FONT_STYLE_ITALIC
    Strong => FONT_STYLE_BOLD
    _ => @common_tokens.FONT_STYLE_NONE
  }
}

///|
/// Packs token fields into a Monaco token metadata word.
///
/// The language field is 8 bits wide. A `language_id` outside
/// `0..=@services.MAX_LANGUAGE_ID` packs as `0` (the null language, the
/// codec's own overflow fallback) so it cannot alter the other fields.
fn pack_token_metadata(
  foreground~ : Int32,
  standard_token_type~ : Int32,
  font_style~ : Int32,
  language_id~ : Int32,
) -> UInt32 {
  let language_id = if language_id >= 0 &&
    language_id <= @services.MAX_LANGUAGE_ID {
    language_id
  } else {
    0
  }
  ((language_id << @common_tokens.METADATA_LANGUAGEID_OFFSET) |
  (standard_token_type << @common_tokens.METADATA_TOKEN_TYPE_OFFSET) |
  (font_style << @common_tokens.METADATA_FONT_STYLE_OFFSET) |
  (foreground << @common_tokens.METADATA_FOREGROUND_OFFSET) |
  (
    @common_tokens.COLOR_ID_DEFAULT_BACKGROUND <<
    @common_tokens.METADATA_BACKGROUND_OFFSET
  )).reinterpret_as_uint()
}

///|
/// Packs a tag into a Monaco token metadata word: foreground color id, font
/// style, standard token type and language id, with the default background.
fn tag_to_metadata(tag : @highlight.Tag, language_id~ : Int32 = 0) -> UInt32 {
  pack_token_metadata(
    foreground=tag_foreground_color_id(tag),
    standard_token_type=tag_standard_token_type(tag),
    font_style=tag_font_style(tag),
    language_id~,
  )
}
