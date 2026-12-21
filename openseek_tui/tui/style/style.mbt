///|
/// Terminal styling applied while a span is written.
///
/// A style can set foreground color, background color, bold, italic and
/// underline. Terminal styling is reset after each span is emitted.
#derive(Eq, Debug)
pub struct Style {
  foreground : @tty/color.Color
  background : @tty/color.Color
  bold : Bool
  italic : Bool
  underline : Bool
}

///|
/// The terminal's own colors with no attributes — text with no styling applied.
pub let default : Style = Style()

///|
/// Build a style; omitted fields keep the terminal default. Pass only what
/// the span should change, e.g. `Style(foreground=Basic(Yellow))`.
pub fn Style::Style(
  foreground~ : @tty/color.Color = Default,
  background~ : @tty/color.Color = Default,
  bold~ : Bool = false,
  italic~ : Bool = false,
  underline~ : Bool = false,
) -> Style {
  { foreground, background, bold, italic, underline, }
}

///|
/// De-emphasized text (bright black): labels, separators, secondary detail.
pub let dim : Style = Style(foreground=Basic(BrightBlack))

///|
/// Success accent (green): completed statuses and confirmations.
pub let ok : Style = Style(foreground=Basic(Green))

///|
/// Failure accent (red): error items and failed statuses.
pub let error : Style = Style(foreground=Basic(Red))
