///|
/// Durable tool-result content on the desktop wire. Inline `Image` parts stay
/// valid for full snapshots, live commits, and older hosts; `ImageRef` lets a
/// deferred `session.load` replace image payloads with metadata that the UI
/// resolves on demand through `session.read_image`.
#derive(Debug, Eq)
pub(all) enum SessionContentPart {
  Text(String)
  Image(@wire.Image)
  ImageRef(media_type~ : String, byte_length~ : Int32)
}

///|
#derive(Debug, Eq)
pub(all) struct SessionContent(Array[SessionContentPart])

///|
pub fn SessionContent::text(self : SessionContent) -> String {
  self.0
  .iter()
  .filter_map(part => {
    match part {
      Text(text) => Some(text)
      Image(_) | ImageRef(..) => None
    }
  })
  .join("")
}

///|
/// Replace every inline image in `self` with its lightweight `ImageRef`
/// metadata while preserving part ordering and indices.
pub fn SessionContent::defer_images(self : SessionContent) -> SessionContent {
  SessionContent(
    self.0.map(part => {
      match part {
        Image(image) =>
          ImageRef(
            media_type=image.media_type,
            byte_length=image.bytes.length(),
          )
        Text(_) | ImageRef(..) => part
      }
    }),
  )
}

///|
pub impl ToJson for SessionContentPart with fn to_json(self) {
  match self {
    Text(text) => { "type": "text", "text": text }
    Image(image) =>
      match @wire.Content([Image(image)]).to_json() {
        [encoded] => encoded
        other => other
      }
    ImageRef(media_type~, byte_length~) =>
      {
        "type": "image_ref",
        "media_type": media_type,
        "byte_length": byte_length,
      }
  }
}

///|
fn supported_deferred_image_media_type(media_type : String) -> Bool {
  media_type is ("image/png" | "image/jpeg" | "image/gif" | "image/webp")
}

///|
pub impl FromJson for SessionContentPart with fn from_json(json, path) {
  guard json is Object(fields) else {
    raise JsonDecodeError((path, "expected content part object"))
  }
  match fields.get("type") {
    Some(String("text")) =>
      Text(
        @json.from_json(
          fields.get("text").unwrap_or(null),
          path=path.add_key("text"),
        ),
      )
    Some(String("image")) => {
      let part : @wire.ContentPart = @json.from_json(json, path~)
      match part {
        Image(image) => Image(image)
        _ => raise JsonDecodeError((path, "expected image content part"))
      }
    }
    Some(String("image_ref")) => {
      let obj = JsonObject::of(fields, path)
      let media_type = obj.required_string("media_type")
      guard supported_deferred_image_media_type(media_type) else {
        raise JsonDecodeError(
          (path.add_key("media_type"), "unsupported image media_type"),
        )
      }
      let byte_length = obj.required_int("byte_length")
      guard byte_length >= 0 && byte_length <= @wire.MaxImageBytes else {
        raise JsonDecodeError(
          (path.add_key("byte_length"), "invalid image byte_length"),
        )
      }
      ImageRef(media_type~, byte_length~)
    }
    _ =>
      raise JsonDecodeError((path.add_key("type"), "unknown content part type"))
  }
}

///|
pub impl ToJson for SessionContent with fn to_json(self) {
  match self.0 {
    [Text(text)] => Json(text)
    parts => Json(parts)
  }
}

///|
pub impl FromJson for SessionContent with fn from_json(json, path) {
  match json {
    String(text) => SessionContent([Text(text)])
    Array(_) => SessionContent(@json.from_json(json, path~))
    _ => raise JsonDecodeError((path, "expected content string or array"))
  }
}

///|
pub extend SessionContentPart with Debug::{to_repr}

///|
pub extend SessionContentPart with Eq::{equal, not_equal}

///|
pub extend SessionContentPart with FromJson::{from_json}

///|
pub extend SessionContentPart with ToJson::{to_json}

///|
pub extend SessionContent with Debug::{to_repr}

///|
pub extend SessionContent with Eq::{equal, not_equal}

///|
pub extend SessionContent with FromJson::{from_json}

///|
pub extend SessionContent with ToJson::{to_json}

///|
/// Request one deferred image part from a durable session record by its exact
/// event sequence and part index inside that event's content array.
#derive(Debug, Eq)
pub(all) struct ReadSessionImagePayload {
  session : String
  workspace : String?
  archived : Bool
  sequence : Int32
  part_index : Int32
}

///|
pub impl FromJson for ReadSessionImagePayload with fn from_json(json, path) {
  let obj = JsonObject::decode(json, path, "ReadSessionImagePayload")
  let session = obj.required_string("session")
  let workspace = obj.optional_string("workspace")
  let archived = obj.optional_bool("archived").unwrap_or(false)
  let sequence = obj.required_int("sequence")
  let part_index = obj.required_int("part_index")
  guard sequence > 0 else {
    raise JsonDecodeError((path.add_key("sequence"), "expected positive int"))
  }
  guard part_index >= 0 else {
    raise JsonDecodeError(
      (path.add_key("part_index"), "expected non-negative int"),
    )
  }
  { session, workspace, archived, sequence, part_index, }
}

///|
pub impl ToJson for ReadSessionImagePayload with fn to_json(self) {
  let fields : Map[String, Json] = Map([])
  fields["session"] = Json(self.session)
  if self.workspace is Some(workspace) {
    fields["workspace"] = Json(workspace)
  }
  if self.archived {
    fields["archived"] = Json(true)
  }
  fields["sequence"] = Json(self.sequence)
  fields["part_index"] = Json(self.part_index)
  Json(fields)
}

///|
pub extend ReadSessionImagePayload with Debug::{to_repr}

///|
pub extend ReadSessionImagePayload with Eq::{equal, not_equal}

///|
pub extend ReadSessionImagePayload with FromJson::{from_json}

///|
pub extend ReadSessionImagePayload with ToJson::{to_json}

///|
/// One resolved image part from a durable session record. Carries canonical
/// base64 directly so the frontend can build a `data:` URL without decoding and
/// re-encoding image bytes on the JS main thread.
#derive(Debug, Eq)
pub(all) struct ReadSessionImageReply {
  media_type : String
  data_base64 : String
}

///|
pub impl FromJson for ReadSessionImageReply with fn from_json(json, path) {
  let obj = JsonObject::decode(json, path, "ReadSessionImageReply")
  let media_type = obj.required_string("media_type")
  guard supported_deferred_image_media_type(media_type) else {
    raise JsonDecodeError(
      (path.add_key("media_type"), "unsupported image media_type"),
    )
  }
  let data_base64 = obj.required_string("data_base64")
  guard !data_base64.is_empty() else {
    raise JsonDecodeError(
      (path.add_key("data_base64"), "expected non-empty base64 data"),
    )
  }
  { media_type, data_base64, }
}

///|
pub impl ToJson for ReadSessionImageReply with fn to_json(self) {
  { "media_type": self.media_type, "data_base64": self.data_base64 }
}

///|
pub extend ReadSessionImageReply with Debug::{to_repr}

///|
pub extend ReadSessionImageReply with Eq::{equal, not_equal}

///|
pub extend ReadSessionImageReply with FromJson::{from_json}

///|
pub extend ReadSessionImageReply with ToJson::{to_json}
