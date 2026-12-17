///|
/// Request to inspect logical text lines in Page User Space for an open PDF.
#derive(Debug, Eq)
pub(all) struct InspectPdfTextPayload {
  path : String
}

///|
/// One logical text line extracted in Page User Space (`[min_x, min_y, max_x, max_y]`),
/// paired with its baseline origin and dominant font style for direct in-place editing.
#derive(Debug, Eq)
pub(all) struct PdfEditableLine {
  page : Int32
  line_id : String
  min_x : Double
  min_y : Double
  max_x : Double
  max_y : Double
  baseline_x : Double
  baseline_y : Double
  text : String
  font_size_user : Double
  font_family : String
  is_serif : Bool
  is_monospace : Bool
  is_bold : Bool
  is_italic : Bool
  text_color : String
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
/// Surgical in-place text replacement request fenced by `expected_sig`.
#derive(Debug, Eq)
pub(all) struct EditPdfTextPayload {
  path : String
  expected_sig : String
  page : Int32
  line_id : String
  expected_text : String
  replacement_text : String
}

///|
/// Reply to `fs.edit_pdf_text`, discriminated on the wire by `kind`.
#derive(Debug, Eq)
pub(all) enum EditPdfTextReply {
  PdfTextSaved(
    data_base64~ : String,
    sig~ : String,
    lines~ : Array[PdfEditableLine],
  )
  PdfTextConflict(current_sig~ : String)
  PdfTextRefused(message~ : String)
}

///|
pub extend InspectPdfTextPayload with ToJson::{to_json}

///|
pub extend PdfEditableLine with ToJson::{to_json}

///|
pub extend InspectPdfTextReply with ToJson::{to_json}

///|
pub extend EditPdfTextPayload with ToJson::{to_json}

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
  let font_family = object.optional_string("font_family").unwrap_or("")
  let is_serif = object.optional_bool("is_serif").unwrap_or(false)
  let is_monospace = object.optional_bool("is_monospace").unwrap_or(false)
  let is_bold = object.optional_bool("is_bold").unwrap_or(false)
  let is_italic = object.optional_bool("is_italic").unwrap_or(false)
  let raw_color = object.optional_string("text_color").unwrap_or("#000000")
  let text_color = if raw_color.is_empty() { "#000000" } else { raw_color }
  let editable : Bool = @json.from_json(
    object.required_json("editable"),
    path=path.add_key("editable"),
  )
  {
    page,
    line_id,
    min_x,
    min_y,
    max_x,
    max_y,
    baseline_x,
    baseline_y,
    text,
    font_size_user,
    font_family,
    is_serif,
    is_monospace,
    is_bold,
    is_italic,
    text_color,
    editable,
  }
}

///|
pub impl ToJson for PdfEditableLine with fn to_json(self) {
  {
    "page": Json(self.page),
    "line_id": Json(self.line_id),
    "min_x": Json(self.min_x),
    "min_y": Json(self.min_y),
    "max_x": Json(self.max_x),
    "max_y": Json(self.max_y),
    "baseline_x": Json(self.baseline_x),
    "baseline_y": Json(self.baseline_y),
    "text": Json(self.text),
    "font_size_user": Json(self.font_size_user),
    "font_family": Json(self.font_family),
    "is_serif": Json(self.is_serif),
    "is_monospace": Json(self.is_monospace),
    "is_bold": Json(self.is_bold),
    "is_italic": Json(self.is_italic),
    "text_color": Json(self.text_color),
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
pub impl FromJson for EditPdfTextPayload with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "EditPdfTextPayload")
  let page : Int32 = @json.from_json(
    object.required_json("page"),
    path=path.add_key("page"),
  )
  guard page >= 1 else {
    raise JsonDecodeError((path.add_key("page"), "page must be >= 1"))
  }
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
    line_id: @json.from_json(
      object.required_json("line_id"),
      path=path.add_key("line_id"),
    ),
    expected_text: @json.from_json(
      object.required_json("expected_text"),
      path=path.add_key("expected_text"),
    ),
    replacement_text: @json.from_json(
      object.required_json("replacement_text"),
      path=path.add_key("replacement_text"),
    ),
  }
}

///|
pub impl ToJson for EditPdfTextPayload with fn to_json(self) {
  {
    "path": Json(self.path),
    "expected_sig": Json(self.expected_sig),
    "page": Json(self.page),
    "line_id": Json(self.line_id),
    "expected_text": Json(self.expected_text),
    "replacement_text": Json(self.replacement_text),
  }
}

///|
pub impl ToJson for EditPdfTextReply with fn to_json(self) {
  match self {
    PdfTextSaved(data_base64~, sig~, lines~) =>
      {
        "kind": "saved",
        "data_base64": Json(data_base64),
        "sig": Json(sig),
        "lines": Json(lines),
      }
    PdfTextConflict(current_sig~) =>
      { "kind": "conflict", "current_sig": Json(current_sig) }
    PdfTextRefused(message~) => { "kind": "refused", "message": Json(message) }
  }
}

///|
pub impl FromJson for EditPdfTextReply with fn from_json(json, path) {
  guard json is Object(fields) && fields.get("kind") is Some(String(kind_)) else {
    raise JsonDecodeError((path, "expected PDF text edit reply"))
  }
  match kind_ {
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
      guard fields.get("current_sig") is Some(String(current_sig)) else {
        raise JsonDecodeError((path, "malformed PDF text conflict reply"))
      }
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
