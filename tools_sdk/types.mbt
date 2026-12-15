///|
/// A host tool result. Tool failures are values; transport failures raise.
pub struct CallResult {
  content : String
  is_error : Bool
  data : Json?
}

///|
/// Both PTC and MCP calls raise the same transport error.
pub using @error {type Host, type TransportError}
