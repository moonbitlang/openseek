///|
/// A host tool result. Tool failures are values; transport failures raise.
pub struct CallResult {
  content : String
  is_error : Bool
  data : Json?
}
