///|
/// Map compact UUID handles to lowercase filenames on case-insensitive filesystems.
/// Historical job IDs retain their original filenames.
pub fn job_storage_name(id : String) -> String {
  guard id.length() == 22 else { return id }
  let bytes = @base64.decode(id, url_safe=true) catch { _ => return id }
  guard bytes.length() == 16 else { return id }
  "uuid-\{@hex.encode(bytes)}"
}

///|
/// Recover a compact job handle from its reversible on-disk name.
pub fn job_id_from_storage(name : String) -> String {
  guard name.strip_prefix("uuid-") is Some(hex) && hex.length() == 32 else {
    return name
  }
  let bytes = @hex.decode(hex) catch { _ => return name }
  @base64.encode(bytes, padding=false, url_safe=true)
}
