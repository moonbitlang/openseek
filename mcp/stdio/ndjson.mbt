// An NDJSON `@jsonrpc.Transport`: newline-delimited JSON-RPC over a byte
// reader/writer pair — an MCP server subprocess's stdout/stdin. MCP stdio frames
// each message as one line of UTF-8 JSON with no embedded newlines.

///|
/// A `@jsonrpc.Transport` that frames messages as newline-delimited JSON over a
/// reader/writer pair. Pipe ownership and shutdown belong to the caller that
/// drives `@jsonrpc.Client::run`.
priv struct NdjsonTransport {
  reader : &@io.TextReader
  writer : &@io.TextWriter
  mut modern : Bool
}

///|
/// Build an NDJSON transport over `reader`/`writer`.
fn NdjsonTransport::NdjsonTransport(
  reader : &@io.TextReader,
  writer : &@io.TextWriter,
) -> NdjsonTransport {
  { reader, writer, modern: false, }
}

///|
impl @jsonrpc.Transport for NdjsonTransport with fn send(self, message) {
  if @wire.request_version(message) is Some(_) {
    self.modern = true
  }
  if message is { "method": "initialize", .. } {
    self.modern = false
  }
  // One line per message; JSON stringify never emits a newline, so the frame is
  // unambiguous.
  self.writer.write("\{message.stringify()}\n")
}

///|
impl @jsonrpc.Transport for NdjsonTransport with fn recv(self) {
  // Read whole lines until one parses as JSON or the stream ends. A valid-UTF-8
  // line that is not JSON (e.g. a stray log line the server leaked to stdout) is
  // skipped; end of stream, a read error, or invalid UTF-8 (a server violating
  // the "stdout carries only UTF-8 MCP messages" contract) returns `None`, which
  // closes the connection.
  for ;; {
    let line = self.reader.read_until("\n") catch { _ => None }
    guard line is Some(line) else { return None }
    let trimmed = line.trim(chars="\r\n")
    if trimmed == "" {
      continue
    }
    try @json.parse(trimmed) catch {
      _ => continue
    } noraise {
      message => {
        if self.modern && message is { "method": _, "id": _, .. } {
          continue
        }
        return Some(message)
      }
    }
  }
}
