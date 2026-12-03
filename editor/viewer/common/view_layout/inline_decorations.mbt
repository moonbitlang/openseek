///|
/// Inline decoration over a line-local offset range.
#derive(Eq, Debug)
pub struct InlineDecoration {
  range : @base_common.OffsetRange
  class_name : String
  decoration_type : InlineDecorationType
}

///|
/// Builds an inline decoration.
pub fn InlineDecoration::InlineDecoration(
  range : @base_common.OffsetRange,
  class_name : String,
  decoration_type~ : InlineDecorationType = Regular,
) -> InlineDecoration {
  { range, class_name, decoration_type, }
}
