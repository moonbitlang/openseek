///|
/// Read a regular image without allocating beyond the image limit, even if
/// the file grows after opening. Signatures and size use the shared validator.
pub async fn read(path : String) -> @protocol.Image {
  guard @fs.kind(path) is Regular else {
    fail("image path is not a regular file: \{path}")
  }
  let file = @fs.open(path, mode=ReadOnly)
  defer file.close()
  guard file.kind() is Regular else {
    fail("image path is not a regular file: \{path}")
  }
  let cap = @protocol.MaxImageBytes
  if file.size() > cap.to_int64() {
    raise @protocol.ImageError::TooLarge
  }
  let bytes = FixedArray::make(cap + 1, b'\x00')
  let mut filled = 0
  while filled < bytes.length() {
    let count = file.read_into(bytes.mut_view(start=filled))
    if count == 0 {
      break
    }
    filled += count
  }
  let image = @protocol.Image::from_bytes(Bytes::from_array(bytes[:filled]))
  @image_validate.validate(image)
  image
}
