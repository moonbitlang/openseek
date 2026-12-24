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
  let size = file.size()
  if size > cap.to_int64() {
    raise @protocol.ImageError::TooLarge
  }
  let buf = @buffer.Buffer(capacity=size.to_int().max(0))
  while file.peek() is Some(chunk) {
    if chunk.length() > cap - buf.length() {
      raise @protocol.ImageError::TooLarge
    }
    buf.write_bytesview(chunk)
    file.drop_exactly(chunk.length())
  }
  let image = @protocol.Image::from_bytes(buf.to_bytes())
  @image_validate.validate(image)
  image
}
