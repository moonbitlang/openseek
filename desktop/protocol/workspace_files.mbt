///|
/// Shared client and host limits for editable workspace files.
pub const MaxEditorFileBytes = 1048576

///|
pub const MaxOfficeFileBytes : Int32 = 20 * 1024 * 1024

///|
/// Replace the exact revision returned by the workspace content read.
#derive(ToJson, FromJson)
pub(all) struct WorkspaceChange {
  path : String
  expected_sig : String
  data_base64 : String
}
