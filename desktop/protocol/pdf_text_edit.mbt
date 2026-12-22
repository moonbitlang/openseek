///|
/// Request to inspect logical text blocks and rich spans in Page User Space for an open PDF.
#derive(Debug, Eq, ToJson, FromJson)
pub(all) struct InspectPdfTextPayload {
  path : String
}

///|
/// One styled run span within an editable PDF text block, preserving exact
/// per-run font size, weight, family, and fill color.
#derive(Debug, Eq, ToJson)
pub(all) struct PdfEditableSpan {
  // UTF-16 offset within this span and glyph origin in PDF page user space.
  carets : Array[(Int32, Double)]
  span_index : Int32
  line_index : Int32
  text : String
  min_x : Double
  min_y : Double
  max_x : Double
  max_y : Double
  baseline_x : Double
  baseline_y : Double
  font_size_user : Double
  font_weight : Int32
  font_family : String
  is_monospace : Bool
  is_italic : Bool
  text_color : String?
}

///|
#derive(Debug, Eq, ToJson, FromJson)
pub(all) struct PdfSourceLine {
  id : String
  text : String
}

///|
/// One editable visual text block extracted in Page User Space (either a single
/// visual line or a multi-line wrapped prose paragraph), paired with its
/// trimmed hover bounding box, baseline origin, and per-run rich `spans`.
#derive(Debug, Eq, ToJson)
pub(all) struct PdfEditableLine {
  page : Int32
  source : Array[PdfSourceLine]
  min_x : Double
  min_y : Double
  max_x : Double
  max_y : Double
  trimmed_min_x : Double
  trimmed_min_y : Double
  trimmed_max_x : Double
  trimmed_max_y : Double
  baseline_x : Double
  baseline_y : Double
  text : String
  spans : Array[PdfEditableSpan]
  is_multiline_paragraph : Bool
  wrap_width_user : Double
  line_leading_user : Double
  editable : Bool
}

///|
/// Reply to `fs.inspect_pdf_text`, discriminated on the wire by `kind`.
#derive(Debug, Eq)
pub(all) enum InspectPdfTextReply {
  PdfTextLines(sig~ : String, lines~ : Array[PdfEditableLine])
  PdfTextEncrypted
  PdfTextInspectFailed(message~ : String)
}

///|
/// One edited text segment tied to an optional original `span_index` so its
/// run-level font, size, weight, and color are preserved.
#derive(Debug, Eq, ToJson, FromJson)
pub(all) struct PdfEditSegment {
  span_index : Int32?
  text : String
}

///|
/// In-place text replacement
/// request fenced by `expected_sig`.
#derive(Debug, Eq)
pub(all) struct EditPdfTextPayload {
  path : String
  expected_sig : String
  page : Int32
  source : Array[PdfSourceLine]
  segments : Array[PdfEditSegment]
  wrap_width_user : Double?
  line_leading_user : Double?
}

///|
#derive(Debug, Eq)
pub(all) enum PdfWriteRequest {
  ReplaceText(EditPdfTextPayload)
  RestoreSnapshot(path~ : String, expected_sig~ : String, data_base64~ : String)
}

///|
/// Preview contains a one-page PDF. Only saved replies advance the file signature.
#derive(Debug, Eq)
pub(all) enum EditPdfTextReply {
  PdfTextPreview(data_base64~ : String, lines~ : Array[PdfEditableLine])
  PdfTextSaved(
    data_base64~ : String,
    sig~ : String,
    lines~ : Array[PdfEditableLine],
  )
  PdfTextConflict(current_sig~ : String?)
  PdfTextRefused(message~ : String)
}

///|
pub extend InspectPdfTextPayload with ToJson::{to_json}

///|
pub extend PdfEditableSpan with ToJson::{to_json}

///|
pub extend PdfEditableLine with ToJson::{to_json}

///|
pub extend InspectPdfTextReply with ToJson::{to_json}

///|
pub extend PdfEditSegment with ToJson::{to_json}

///|
pub extend EditPdfTextPayload with ToJson::{to_json}

///|
pub extend PdfWriteRequest with ToJson::{to_json}

///|
pub extend EditPdfTextReply with ToJson::{to_json}

///|
pub fn EditPdfTextPayload::replacement_text(
  self : EditPdfTextPayload,
) -> String {
  self.segments.map(seg => seg.text).join("")
}

///|
pub fn PdfEditableLine::line_id(self : PdfEditableLine) -> String {
  self.source[0].id
}

///|
fn pdf_source(
  object : JsonObject,
  path : @json.JsonPath,
) -> Array[PdfSourceLine] raise @json.JsonDecodeError {
  let source : Array[PdfSourceLine] = @json.from_json(
    object.required_json("source"),
    path=path.add_key("source"),
  )
  guard !source.is_empty() && source.iter().all(l => !l.id.is_empty()) else {
    raise JsonDecodeError(
      (path.add_key("source"), "expected source lines with IDs"),
    )
  }
  source
}

///|
fn decode_finite_double(
  object : JsonObject,
  key : String,
  path : @json.JsonPath,
) -> Double raise @json.JsonDecodeError {
  let key_path = path.add_key(key)
  let v : Double = @json.from_json(object.required_json(key), path=key_path)
  guard !v.is_nan() && !v.is_inf() else {
    raise JsonDecodeError((key_path, "expected finite number"))
  }
  v
}

///|
fn decode_nullable_finite_double(
  object : JsonObject,
  key : String,
  path : @json.JsonPath,
) -> Double? raise @json.JsonDecodeError {
  guard object.optional_json(key) is Some(raw) else { return None }
  let key_path = path.add_key(key)
  let v : Double = @json.from_json(raw, path=key_path)
  guard !v.is_nan() && !v.is_inf() else {
    raise JsonDecodeError((key_path, "expected finite number"))
  }
  Some(v)
}

///|
pub impl FromJson for PdfEditableSpan with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "PdfEditableSpan")
  let span_index = object.required_int("span_index")
  let carets : Array[(Int32, Double)] = @json.from_json(
    object.required_json("carets"),
    path=path.add_key("carets"),
  )
  let line_index = object.required_int("line_index")
  let text : String = @json.from_json(
    object.required_json("text"),
    path=path.add_key("text"),
  )
  let min_x = decode_finite_double(object, "min_x", path)
  let min_y = decode_finite_double(object, "min_y", path)
  let max_x = decode_finite_double(object, "max_x", path)
  let max_y = decode_finite_double(object, "max_y", path)
  guard min_x <= max_x && min_y <= max_y else {
    raise JsonDecodeError((path, "expected min <= max span bounding box"))
  }
  let font_size_user = decode_finite_double(object, "font_size_user", path)
  guard font_size_user > 0.0 else {
    raise JsonDecodeError(
      (path.add_key("font_size_user"), "font_size_user must be positive"),
    )
  }
  {
    carets,
    span_index,
    line_index,
    text,
    min_x,
    min_y,
    max_x,
    max_y,
    baseline_x: decode_finite_double(object, "baseline_x", path),
    baseline_y: decode_finite_double(object, "baseline_y", path),
    font_size_user,
    font_weight: object.required_int("font_weight"),
    font_family: object.required_string("font_family"),
    is_monospace: object.required_bool("is_monospace"),
    is_italic: object.required_bool("is_italic"),
    text_color: object.optional_string("text_color"),
  }
}

///|
pub impl FromJson for PdfEditableLine with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "PdfEditableLine")
  let page = object.required_int("page")
  let min_x = decode_finite_double(object, "min_x", path)
  let min_y = decode_finite_double(object, "min_y", path)
  let max_x = decode_finite_double(object, "max_x", path)
  let max_y = decode_finite_double(object, "max_y", path)
  let trimmed_min_x = decode_finite_double(object, "trimmed_min_x", path)
  let trimmed_min_y = decode_finite_double(object, "trimmed_min_y", path)
  let trimmed_max_x = decode_finite_double(object, "trimmed_max_x", path)
  let trimmed_max_y = decode_finite_double(object, "trimmed_max_y", path)
  guard page >= 1 &&
    min_x <= max_x &&
    min_y <= max_y &&
    trimmed_min_x <= trimmed_max_x &&
    trimmed_min_y <= trimmed_max_y else {
    raise JsonDecodeError((path, "invalid PDF page or bounding box"))
  }
  {
    page,
    source: pdf_source(object, path),
    min_x,
    min_y,
    max_x,
    max_y,
    trimmed_min_x,
    trimmed_min_y,
    trimmed_max_x,
    trimmed_max_y,
    baseline_x: decode_finite_double(object, "baseline_x", path),
    baseline_y: decode_finite_double(object, "baseline_y", path),
    text: object.required_string("text"),
    spans: @json.from_json(
      object.required_json("spans"),
      path=path.add_key("spans"),
    ),
    is_multiline_paragraph: object.required_bool("is_multiline_paragraph"),
    wrap_width_user: decode_finite_double(object, "wrap_width_user", path),
    line_leading_user: decode_finite_double(object, "line_leading_user", path),
    editable: object.required_bool("editable"),
  }
}

///|
pub impl ToJson for InspectPdfTextReply with fn to_json(self) {
  match self {
    PdfTextLines(sig~, lines~) =>
      { "kind": "lines", "sig": Json(sig), "lines": Json(lines) }
    PdfTextEncrypted => { "kind": "encrypted" }
    PdfTextInspectFailed(message~) =>
      { "kind": "failed", "message": Json(message) }
  }
}

///|
pub impl FromJson for InspectPdfTextReply with fn from_json(json, path) {
  guard json is Object(fields) && fields.get("kind") is Some(String(kind_)) else {
    raise JsonDecodeError((path, "expected PDF text inspect reply"))
  }
  match kind_ {
    "lines" => {
      guard fields.get("sig") is Some(String(sig)) &&
        fields.get("lines") is Some(raw_lines) else {
        raise JsonDecodeError((path, "malformed PDF text lines reply"))
      }
      let lines : Array[PdfEditableLine] = @json.from_json(
        raw_lines,
        path=path.add_key("lines"),
      )
      PdfTextLines(sig~, lines~)
    }
    "encrypted" => PdfTextEncrypted
    "failed" => {
      guard fields.get("message") is Some(String(message)) else {
        raise JsonDecodeError((path, "malformed PDF text failure reply"))
      }
      PdfTextInspectFailed(message~)
    }
    _ =>
      raise JsonDecodeError(
        (path.add_key("kind"), "unknown PDF text inspect reply kind"),
      )
  }
}

///|
pub impl FromJson for EditPdfTextPayload with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "EditPdfTextPayload")
  let page = object.required_int("page")
  let segments : Array[PdfEditSegment] = @json.from_json(
    object.required_json("segments"),
    path=path.add_key("segments"),
  )
  guard page >= 1 && !segments.is_empty() else {
    raise JsonDecodeError(
      (path, "expected a PDF page and replacement segments"),
    )
  }
  let wrap_width_user = decode_nullable_finite_double(
    object, "wrap_width_user", path,
  )
  let line_leading_user = decode_nullable_finite_double(
    object, "line_leading_user", path,
  )
  {
    path: @json.from_json(
      object.required_json("path"),
      path=path.add_key("path"),
    ),
    expected_sig: @json.from_json(
      object.required_json("expected_sig"),
      path=path.add_key("expected_sig"),
    ),
    page,
    source: pdf_source(object, path),
    segments,
    wrap_width_user,
    line_leading_user,
  }
}

///|
fn EditPdfTextPayload::fields(self : EditPdfTextPayload) -> Map[String, Json] {
  let out : Map[String, Json] = {
    "path": Json(self.path),
    "expected_sig": Json(self.expected_sig),
    "page": Json(self.page),
    "source": Json(self.source),
    "segments": Json(self.segments),
  }
  if self.wrap_width_user is Some(w) {
    out["wrap_width_user"] = Json(w)
  }
  if self.line_leading_user is Some(l) {
    out["line_leading_user"] = Json(l)
  }
  out
}

///|
pub impl ToJson for EditPdfTextPayload with fn to_json(self) {
  Json::object(self.fields())
}

///|
pub impl FromJson for PdfWriteRequest with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "PdfWriteRequest")
  match object.required_string("kind") {
    "replace" => ReplaceText(@json.from_json(json, path~))
    "restore" =>
      RestoreSnapshot(
        path=object.required_string("path"),
        expected_sig=object.required_string("expected_sig"),
        data_base64=object.required_string("restore_data_base64"),
      )
    _ => raise JsonDecodeError((path, "unknown PDF write operation"))
  }
}

///|
pub impl ToJson for PdfWriteRequest with fn to_json(self) {
  match self {
    ReplaceText(edit) => {
      let fields = edit.fields()
      fields["kind"] = "replace"
      Json::object(fields)
    }
    RestoreSnapshot(path~, expected_sig~, data_base64~) =>
      {
        "kind": "restore",
        "path": Json(path),
        "expected_sig": Json(expected_sig),
        "restore_data_base64": Json(data_base64),
      }
  }
}

///|
pub impl ToJson for EditPdfTextReply with fn to_json(self) {
  match self {
    PdfTextPreview(data_base64~, lines~) =>
      {
        "kind": "preview",
        "data_base64": Json(data_base64),
        "lines": Json(lines),
      }
    PdfTextSaved(data_base64~, sig~, lines~) =>
      {
        "kind": "saved",
        "data_base64": Json(data_base64),
        "sig": Json(sig),
        "lines": Json(lines),
      }
    PdfTextConflict(current_sig~) =>
      {
        "kind": "conflict",
        "current_sig": match current_sig {
          Some(sig) => Json(sig)
          None => null
        },
      }
    PdfTextRefused(message~) => { "kind": "refused", "message": Json(message) }
  }
}

///|
pub impl FromJson for EditPdfTextReply with fn from_json(json, path) {
  guard json is Object(fields) && fields.get("kind") is Some(String(kind_)) else {
    raise JsonDecodeError((path, "expected PDF text edit reply"))
  }
  match kind_ {
    "preview" => {
      guard fields.get("data_base64") is Some(String(data_base64)) &&
        fields.get("lines") is Some(raw_lines) else {
        raise JsonDecodeError((path, "malformed PDF text preview reply"))
      }
      PdfTextPreview(
        data_base64~,
        lines=@json.from_json(raw_lines, path=path.add_key("lines")),
      )
    }
    "saved" => {
      guard fields.get("data_base64") is Some(String(data_base64)) &&
        fields.get("sig") is Some(String(sig)) &&
        fields.get("lines") is Some(raw_lines) else {
        raise JsonDecodeError((path, "malformed PDF text saved reply"))
      }
      let lines : Array[PdfEditableLine] = @json.from_json(
        raw_lines,
        path=path.add_key("lines"),
      )
      PdfTextSaved(data_base64~, sig~, lines~)
    }
    "conflict" => {
      let current_sig = JsonObject::decode(json, path, "PdfTextConflict").optional_string(
        "current_sig",
      )
      PdfTextConflict(current_sig~)
    }
    "refused" => {
      guard fields.get("message") is Some(String(message)) else {
        raise JsonDecodeError((path, "malformed PDF text refused reply"))
      }
      PdfTextRefused(message~)
    }
    _ =>
      raise JsonDecodeError(
        (path.add_key("kind"), "unknown PDF text edit reply kind"),
      )
  }
}
