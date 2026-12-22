///|
/// Request to inspect logical text blocks and rich spans in Page User Space for an open PDF.
#derive(Debug, Eq)
pub(all) struct InspectPdfTextPayload {
  path : String
}

///|
/// One styled run span within an editable PDF text block, preserving exact
/// per-run font size, weight, family, and fill color.
#derive(Debug, Eq)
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
  is_serif : Bool
  is_monospace : Bool
  is_bold : Bool
  is_italic : Bool
  text_color : String
}

///|
/// One editable visual text block extracted in Page User Space (either a single
/// visual line or a multi-line wrapped prose paragraph), paired with its
/// trimmed hover bounding box, baseline origin, and per-run rich `spans`.
#derive(Debug, Eq)
pub(all) struct PdfEditableLine {
  page : Int32
  line_id : String
  line_ids : Array[String]
  expected_line_texts : Array[String]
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
  font_size_user : Double
  font_weight : Int32
  font_family : String
  is_serif : Bool
  is_monospace : Bool
  is_bold : Bool
  is_italic : Bool
  text_color : String
  spans : Array[PdfEditableSpan]
  is_multiline_paragraph : Bool
  wrap_width_user : Double
  line_leading_user : Double
  first_line_indent_user : Double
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
#derive(Debug, Eq)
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
  line_id : String
  line_ids : Array[String]
  expected_text : String
  expected_line_texts : Array[String]
  replacement_text : String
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
pub impl FromJson for InspectPdfTextPayload with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "InspectPdfTextPayload")
  {
    path: @json.from_json(
      object.required_json("path"),
      path=path.add_key("path"),
    ),
  }
}

///|
pub impl ToJson for InspectPdfTextPayload with fn to_json(self) {
  { "path": Json(self.path) }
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
fn decode_optional_finite_double(
  object : JsonObject,
  key : String,
  path : @json.JsonPath,
  default : Double,
) -> Double raise @json.JsonDecodeError {
  guard object.optional_json(key) is Some(raw) else { return default }
  let key_path = path.add_key(key)
  let v : Double = @json.from_json(raw, path=key_path)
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
  let span_index = object.optional_int("span_index").unwrap_or(0)
  let carets : Array[(Int32, Double)] = @json.from_json(
    object.required_json("carets"),
    path=path.add_key("carets"),
  )
  let line_index = object.optional_int("line_index").unwrap_or(0)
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
  let baseline_x = decode_optional_finite_double(
    object, "baseline_x", path, min_x,
  )
  let baseline_y = decode_optional_finite_double(
    object,
    "baseline_y",
    path,
    min_y + (max_y - min_y) * 0.2,
  )
  let font_size_user = decode_finite_double(object, "font_size_user", path)
  guard font_size_user > 0.0 else {
    raise JsonDecodeError(
      (path.add_key("font_size_user"), "font_size_user must be positive"),
    )
  }
  let is_bold = object.optional_bool("is_bold").unwrap_or(false)
  let default_weight = if is_bold { 700 } else { 400 }
  let font_weight = object.optional_int("font_weight").unwrap_or(default_weight)
  let font_family = object.optional_string("font_family").unwrap_or("")
  let is_serif = object.optional_bool("is_serif").unwrap_or(false)
  let is_monospace = object.optional_bool("is_monospace").unwrap_or(false)
  let is_italic = object.optional_bool("is_italic").unwrap_or(false)
  let text_color = object.optional_string("text_color").unwrap_or("#000000")
  {
    carets,
    span_index,
    line_index,
    text,
    min_x,
    min_y,
    max_x,
    max_y,
    baseline_x,
    baseline_y,
    font_size_user,
    font_weight,
    font_family,
    is_serif,
    is_monospace,
    is_bold,
    is_italic,
    text_color,
  }
}

///|
pub impl ToJson for PdfEditableSpan with fn to_json(self) {
  {
    "carets": Json(self.carets),
    "span_index": Json(self.span_index),
    "line_index": Json(self.line_index),
    "text": Json(self.text),
    "min_x": Json(self.min_x),
    "min_y": Json(self.min_y),
    "max_x": Json(self.max_x),
    "max_y": Json(self.max_y),
    "baseline_x": Json(self.baseline_x),
    "baseline_y": Json(self.baseline_y),
    "font_size_user": Json(self.font_size_user),
    "font_weight": Json(self.font_weight),
    "font_family": Json(self.font_family),
    "is_serif": Json(self.is_serif),
    "is_monospace": Json(self.is_monospace),
    "is_bold": Json(self.is_bold),
    "is_italic": Json(self.is_italic),
    "text_color": Json(self.text_color),
  }
}

///|
pub impl FromJson for PdfEditableLine with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "PdfEditableLine")
  let page : Int32 = @json.from_json(
    object.required_json("page"),
    path=path.add_key("page"),
  )
  guard page >= 1 else {
    raise JsonDecodeError((path.add_key("page"), "page must be >= 1"))
  }
  let line_id : String = @json.from_json(
    object.required_json("line_id"),
    path=path.add_key("line_id"),
  )
  guard !line_id.is_empty() else {
    raise JsonDecodeError(
      (path.add_key("line_id"), "line_id must not be empty"),
    )
  }
  let min_x = decode_finite_double(object, "min_x", path)
  let min_y = decode_finite_double(object, "min_y", path)
  let max_x = decode_finite_double(object, "max_x", path)
  let max_y = decode_finite_double(object, "max_y", path)
  guard min_x <= max_x && min_y <= max_y else {
    raise JsonDecodeError((path, "expected min <= max bounding box"))
  }
  let trimmed_min_x = decode_optional_finite_double(
    object, "trimmed_min_x", path, min_x,
  )
  let trimmed_min_y = decode_optional_finite_double(
    object, "trimmed_min_y", path, min_y,
  )
  let trimmed_max_x = decode_optional_finite_double(
    object, "trimmed_max_x", path, max_x,
  )
  let trimmed_max_y = decode_optional_finite_double(
    object, "trimmed_max_y", path, max_y,
  )
  let baseline_x = decode_optional_finite_double(
    object, "baseline_x", path, min_x,
  )
  let baseline_y = decode_optional_finite_double(
    object,
    "baseline_y",
    path,
    min_y + (max_y - min_y) * 0.2,
  )
  let font_size_user = decode_finite_double(object, "font_size_user", path)
  guard font_size_user > 0.0 else {
    raise JsonDecodeError(
      (path.add_key("font_size_user"), "font_size_user must be positive"),
    )
  }
  let text : String = @json.from_json(
    object.required_json("text"),
    path=path.add_key("text"),
  )
  let line_ids : Array[String] = match object.optional_json("line_ids") {
    Some(raw) => @json.from_json(raw, path=path.add_key("line_ids"))
    None => [line_id]
  }
  let expected_line_texts : Array[String] = match
    object.optional_json("expected_line_texts") {
    Some(raw) => @json.from_json(raw, path=path.add_key("expected_line_texts"))
    None => [text]
  }
  let font_family = object.optional_string("font_family").unwrap_or("")
  let is_serif = object.optional_bool("is_serif").unwrap_or(false)
  let is_monospace = object.optional_bool("is_monospace").unwrap_or(false)
  let is_bold = object.optional_bool("is_bold").unwrap_or(false)
  let default_weight = if is_bold { 700 } else { 400 }
  let font_weight = object.optional_int("font_weight").unwrap_or(default_weight)
  let is_italic = object.optional_bool("is_italic").unwrap_or(false)
  let text_color = object.optional_string("text_color").unwrap_or("#000000")
  let spans : Array[PdfEditableSpan] = match object.optional_json("spans") {
    Some(raw) => @json.from_json(raw, path=path.add_key("spans"))
    None => []
  }
  let is_multiline_paragraph = object
    .optional_bool("is_multiline_paragraph")
    .unwrap_or(false)
  let wrap_width_user = decode_optional_finite_double(
    object,
    "wrap_width_user",
    path,
    (max_x - min_x).max(font_size_user),
  )
  let line_leading_user = decode_optional_finite_double(
    object,
    "line_leading_user",
    path,
    font_size_user * 1.4,
  )
  let first_line_indent_user = decode_optional_finite_double(
    object, "first_line_indent_user", path, 0.0,
  )
  let editable : Bool = @json.from_json(
    object.required_json("editable"),
    path=path.add_key("editable"),
  )
  {
    page,
    line_id,
    line_ids,
    expected_line_texts,
    min_x,
    min_y,
    max_x,
    max_y,
    trimmed_min_x,
    trimmed_min_y,
    trimmed_max_x,
    trimmed_max_y,
    baseline_x,
    baseline_y,
    text,
    font_size_user,
    font_weight,
    font_family,
    is_serif,
    is_monospace,
    is_bold,
    is_italic,
    text_color,
    spans,
    is_multiline_paragraph,
    wrap_width_user,
    line_leading_user,
    first_line_indent_user,
    editable,
  }
}

///|
pub impl ToJson for PdfEditableLine with fn to_json(self) {
  {
    "page": Json(self.page),
    "line_id": Json(self.line_id),
    "line_ids": Json(self.line_ids),
    "expected_line_texts": Json(self.expected_line_texts),
    "min_x": Json(self.min_x),
    "min_y": Json(self.min_y),
    "max_x": Json(self.max_x),
    "max_y": Json(self.max_y),
    "trimmed_min_x": Json(self.trimmed_min_x),
    "trimmed_min_y": Json(self.trimmed_min_y),
    "trimmed_max_x": Json(self.trimmed_max_x),
    "trimmed_max_y": Json(self.trimmed_max_y),
    "baseline_x": Json(self.baseline_x),
    "baseline_y": Json(self.baseline_y),
    "text": Json(self.text),
    "font_size_user": Json(self.font_size_user),
    "font_weight": Json(self.font_weight),
    "font_family": Json(self.font_family),
    "is_serif": Json(self.is_serif),
    "is_monospace": Json(self.is_monospace),
    "is_bold": Json(self.is_bold),
    "is_italic": Json(self.is_italic),
    "text_color": Json(self.text_color),
    "spans": Json(self.spans),
    "is_multiline_paragraph": Json(self.is_multiline_paragraph),
    "wrap_width_user": Json(self.wrap_width_user),
    "line_leading_user": Json(self.line_leading_user),
    "first_line_indent_user": Json(self.first_line_indent_user),
    "editable": Json(self.editable),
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
pub impl FromJson for PdfEditSegment with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "PdfEditSegment")
  {
    span_index: object.optional_int("span_index"),
    text: @json.from_json(
      object.required_json("text"),
      path=path.add_key("text"),
    ),
  }
}

///|
pub impl ToJson for PdfEditSegment with fn to_json(self) {
  let out : Map[String, Json] = { "text": Json(self.text) }
  if self.span_index is Some(idx) {
    out["span_index"] = Json(idx)
  }
  Json::object(out)
}

///|
pub impl FromJson for EditPdfTextPayload with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "EditPdfTextPayload")
  let page : Int32 = @json.from_json(
    object.required_json("page"),
    path=path.add_key("page"),
  )
  guard page >= 1 else {
    raise JsonDecodeError((path.add_key("page"), "page must be >= 1"))
  }
  let line_id = object.required_string("line_id")
  guard !line_id.is_empty() else {
    raise JsonDecodeError((path, "line_id must not be empty"))
  }
  let expected_text = object.required_string("expected_text")
  let replacement_text = object.required_string("replacement_text")
  let line_ids : Array[String] = match object.optional_json("line_ids") {
    Some(raw) => @json.from_json(raw, path=path.add_key("line_ids"))
    None => [line_id]
  }
  let expected_line_texts : Array[String] = match
    object.optional_json("expected_line_texts") {
    Some(raw) => @json.from_json(raw, path=path.add_key("expected_line_texts"))
    None => [expected_text]
  }
  let segments : Array[PdfEditSegment] = match
    object.optional_json("segments") {
    Some(raw) => @json.from_json(raw, path=path.add_key("segments"))
    None => []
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
    line_id,
    line_ids,
    expected_text,
    expected_line_texts,
    replacement_text,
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
    "line_id": Json(self.line_id),
    "line_ids": Json(self.line_ids),
    "expected_text": Json(self.expected_text),
    "expected_line_texts": Json(self.expected_line_texts),
    "replacement_text": Json(self.replacement_text),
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
