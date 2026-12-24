///|
/// Grow only as bytes arrive, so a small operation does not allocate the full
/// image allowance. Read at most one byte beyond the limit to distinguish an
/// exact-size frame from an oversized one, regardless of fragment boundaries.
async fn Inbound::read(reader : &@io.BinaryReader) -> Inbound {
  let buffer = Buffer()
  let chunk = FixedArray::make(65536, b'\x00')
  for ;; {
    let chunk_limit = Int32::min(
      chunk.length(),
      InboundFrameMaxBytes - buffer.length() + 1,
    )
    let read = reader.read_into(chunk.mut_view(end=chunk_limit))
    guard read > 0 else { break }
    if read > InboundFrameMaxBytes - buffer.length() {
      return Oversized
    }
    buffer.write_bytesview(Bytes::from_array(chunk[:read]))
  }
  classify(@utf8.decode(buffer.to_bytes()))
}
