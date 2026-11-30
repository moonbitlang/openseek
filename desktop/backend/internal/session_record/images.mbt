///|
/// Maximum decoded image bytes supported by deferred tool-result references,
/// matching `@wire.MaxImageBytes`.
const MaxDeferredImageBytes : Int32 = 20 * 1024 * 1024

///|
fn supported_image_media_type(media_type : String) -> Bool {
  media_type is ("image/png" | "image/jpeg" | "image/gif" | "image/webp")
}

///|
/// Estimate the decoded byte length of a canonical padded base64 string without
/// decoding it. Returns `None` if the length or padding is clearly invalid so
/// the normal decoder handles and preserves the malformed record.
fn estimate_base64_byte_length(data : String) -> Int32? {
  let len = data.length()
  guard len > 0 && len % 4 == 0 else { return None }
  let pad = if data.has_suffix("==") {
    2
  } else if data.has_suffix("=") {
    1
  } else {
    0
  }
  let bytes = len / 4 * 3 - pad
  guard bytes > 0 && bytes <= MaxDeferredImageBytes else { return None }
  Some(bytes)
}

///|
/// Replace valid inline image parts inside a `tool_result` event JSON object
/// with `image_ref` metadata before `FromJson` runs, avoiding base64 decode and
/// re-encode on initial session load.
fn defer_tool_result_images_json(json : Json) -> Json {
  guard json is Object(event_fields) &&
    event_fields.get("item") is Some(Object(item_fields)) &&
    item_fields.get("kind") is Some(String("tool_result")) &&
    item_fields.get("payload") is Some(Object(payload_fields)) &&
    payload_fields.get("content") is Some(Array(parts)) else {
    return json
  }
  let mut changed = false
  let next_parts : Array[Json] = Array(capacity=parts.length())
  for part in parts {
    match part {
      Object(part_fields) if part_fields.get("type") is Some(String("image")) &&
        part_fields.get("media_type") is Some(String(media_type)) &&
        supported_image_media_type(media_type) &&
        part_fields.get("data") is Some(String(data)) &&
        estimate_base64_byte_length(data) is Some(byte_length) => {
        changed = true
        next_parts.push({
          "type": "image_ref",
          "media_type": media_type,
          "byte_length": byte_length,
        })
      }
      _ => next_parts.push(part)
    }
  }
  guard changed else { return json }
  let next_payload = payload_fields.copy()
  next_payload["content"] = Json(next_parts)
  let next_item = item_fields.copy()
  next_item["payload"] = Json(next_payload)
  let next_event = event_fields.copy()
  next_event["item"] = Json(next_item)
  Json(next_event)
}

///|
/// Replace inline tool-result images in an already-decoded document (such as a
/// live follower snapshot) with `ImageRef` metadata.
pub fn defer_document_images(
  document : @protocol.SessionDocument,
) -> @protocol.SessionDocument {
  let events = document.events.map(events => {
    events.map(event => {
      match event.item {
        ToolResult(result) =>
          {
            ..event,
            item: ToolResult({
              ..result,
              content: result.content.defer_images(),
            }),
          }
        _ => event
      }
    })
  })
  { ..document, events, }
}

///|
/// Extract one validated image part from a single parsed event JSON object.
fn extract_image_from_event_json(
  json : Json,
  target_sequence : Int32,
  part_index : Int32,
) -> @protocol.ReadSessionImageReply? raise RecordError {
  guard json is Object(event_fields) &&
    event_fields.get("sequence") is Some(Number(seq, ..)) &&
    seq.to_int().to_double() == seq &&
    seq.to_int() == target_sequence else {
    return None
  }
  guard event_fields.get("item") is Some(Object(item_fields)) &&
    item_fields.get("payload") is Some(Object(payload_fields)) &&
    payload_fields.get("content") is Some(Array(parts)) else {
    raise Unreadable(
      "session event \{target_sequence} has no multipart image content",
    )
  }
  guard parts.get(part_index) is Some(part_json) else {
    raise Unreadable(
      "session event \{target_sequence} has no content part \{part_index}",
    )
  }
  guard part_json is Object(part_fields) &&
    part_fields.get("type") is Some(String("image")) &&
    part_fields.get("media_type") is Some(String(media_type)) &&
    part_fields.get("data") is Some(String(data_base64)) else {
    raise Unreadable(
      "session event \{target_sequence} part \{part_index} is not an inline image",
    )
  }
  // Validate canonical base64 and raster magic bytes through the protocol
  // decoder while returning the original verified base64 string verbatim.
  let decoded : @protocol.SessionContentPart = @json.from_json(part_json) catch {
    error =>
      raise Unreadable(
        "session event \{target_sequence} part \{part_index} is not a valid image: \{error}",
      )
  }
  guard decoded is Image(_) else {
    raise Unreadable(
      "session event \{target_sequence} part \{part_index} is not an inline image",
    )
  }
  Some({ media_type, data_base64, })
}

///|
/// Read one exact inline image part from a durable session record under the
/// store's shared lock.
pub async fn read_image(
  root : @pathx.Absolute,
  session : String,
  sequence~ : Int32,
  part_index~ : Int32,
) -> @protocol.ReadSessionImageReply {
  guard sequence > 0 && part_index >= 0 else {
    raise Unreadable("invalid session image coordinates")
  }
  let path = record_path(root, session)
  let lock = lock_path(root, session)
  with_shared_record_lock(lock, () => {
    let file = @fs.open(path.to_string(), mode=ReadOnly) catch {
      @os_error.OsError(NotFound, ..) =>
        raise Absent("no durable record at \{path}")
      error => raise Unreadable("cannot open the session record: \{error}")
    }
    defer file.close()
    let size = file.size() catch {
      error => raise Unreadable("cannot measure the session record: \{error}")
    }
    let header_tail = Tail(root, session)
    let carry : Array[Bytes] = []
    let mut offset : Int64 = 0
    fn inspect_line(
      line : BytesView,
    ) -> @protocol.ReadSessionImageReply? raise RecordError {
      let text = @utf8.decode(line) catch {
        _ => raise Unreadable("the session record holds a non-UTF-8 line")
      }
      let text = text.trim()
      if text.is_empty() {
        return None
      }
      let json = @json.parse(text) catch {
        error =>
          raise Unreadable("the session record holds a non-JSON line: \{error}")
      }
      if header_tail.id is None {
        header_tail.adopt_header(json)
        return None
      }
      extract_image_from_event_json(json, sequence, part_index)
    }

    while offset < size {
      let remaining = size - offset
      let take = @cmp.minimum(remaining, record_chunk_bytes)
      let chunk = file.at(offset).read_exactly(take.to_int()) catch {
          error => {
            let error : Error = if error is TransportError(cause, ..) {
              cause
            } else {
              error
            }
            raise Unreadable("cannot read the session record: \{error}")
          }
        }
      offset += take
      let mut line_start = 0
      for index in 0..<chunk.length() {
        if chunk[index] != b'\n' {
          continue
        }
        let segment = chunk[line_start:index]
        let found = if carry.is_empty() {
          inspect_line(segment)
        } else {
          let joined = join_carry(carry, segment)
          carry.clear()
          inspect_line(joined)
        }
        if found is Some(reply) {
          return reply
        }
        line_start = index + 1
      }
      if line_start < chunk.length() {
        carry.push(chunk[line_start:].to_owned())
      }
    }
    if !carry.is_empty() {
      let found = inspect_line(join_carry(carry, b"")) catch { _ => None }
      if found is Some(reply) {
        return reply
      }
    }
    raise Unreadable(
      "session image not found at sequence \{sequence}, part \{part_index}",
    )
  })
}
