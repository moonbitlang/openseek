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
  line_index : Int32
  text : String
  min_y : Double
  max_y : Double
  baseline_x : Double
  baseline_y : Double
  font_size_user : Double
  font_weight : Int32
  font_family : String
  is_italic : Bool
  // Gray, RGB or CMYK components, used only to detect a change of ink.
  fill : Array[Double]?
}

///|
#derive(Debug, Eq)
pub(all) struct PdfSourceLine {
  id : String
  text : String
}

///|
/// One editable visual text block extracted in Page User Space (either a single
/// visual line or a multi-line wrapped prose paragraph), paired with its
/// trimmed hover bounding box, baseline origin, and per-run rich `spans`.
#derive(Debug, Eq)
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
  // Column width and line leading, only for a wrapped paragraph.
  wrap : (Double, Double)?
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
/// In-place text replacement fenced by `expected_sig`.
#derive(Debug, Eq)
pub(all) struct EditPdfTextPayload {
  path : String
  expected_sig : String
  page : Int32
  source : Array[PdfSourceLine]
  // One string per original span in order, including emptied spans.
  segments : Array[String]
  // Column width and line leading, only for a wrapped paragraph.
  wrap : (Double, Double)?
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
pub extend PdfEditableLine with ToJson::{to_json}

///|
pub extend InspectPdfTextReply with ToJson::{to_json}

///|
pub extend EditPdfTextPayload with ToJson::{to_json}

///|
pub extend PdfWriteRequest with ToJson::{to_json}

///|
pub extend EditPdfTextReply with ToJson::{to_json}

///|
pub impl ToJson for InspectPdfTextPayload with fn to_json(self) {
  { "path": self.path }
}

///|
pub impl FromJson for InspectPdfTextPayload with fn from_json(json, path) {
  {
    path: JsonObject::decode(json, path, "InspectPdfTextPayload").required_string(
      "path",
    ),
  }
}

///|
pub impl ToJson for PdfSourceLine with fn to_json(self) {
  { "id": self.id, "text": self.text }
}

///|
pub impl FromJson for PdfSourceLine with fn from_json(json, path) {
  let o = JsonObject::decode(json, path, "PdfSourceLine")
  { id: o.required_string("id"), text: o.required_string("text"), }
}

///|
pub fn PdfEditableLine::line_id(self : PdfEditableLine) -> String {
  self.source[0].id
}

///|
fn JsonObject::pdf_source(
  self : JsonObject,
) -> Array[PdfSourceLine] raise @json.JsonDecodeError {
  let source : Array[PdfSourceLine] = self.required_array_of("source")
  guard !source.is_empty() && source.iter().all(l => !l.id.is_empty()) else {
    raise JsonDecodeError(
      (self.path.add_key("source"), "expected source lines with IDs"),
    )
  }
  source
}

///|
fn JsonObject::pdf_number(
  self : JsonObject,
  key : String,
) -> Double raise @json.JsonDecodeError {
  guard self.required_json(key) is Number(v, ..) && v.is_finite() else {
    raise JsonDecodeError((self.path.add_key(key), "expected finite number"))
  }
  v
}

///|
fn JsonObject::pdf_wrap(
  self : JsonObject,
) -> (Double, Double)? raise @json.JsonDecodeError {
  guard self.optional_json("wrap") is Some(raw) else { return None }
  let path = self.path.add_key("wrap")
  let (width, leading) : (Double, Double) = @json.from_json(raw, path~)
  guard width.is_finite() && leading.is_finite() else {
    raise JsonDecodeError((path, "expected finite paragraph dimensions"))
  }
  Some((width, leading))
}

///|
pub impl ToJson for PdfEditableSpan with fn to_json(self) {
  {
    "carets": self.carets,
    "line_index": self.line_index,
    "text": self.text,
    "min_y": self.min_y,
    "max_y": self.max_y,
    "baseline_x": self.baseline_x,
    "baseline_y": self.baseline_y,
    "font_size_user": self.font_size_user,
    "font_weight": self.font_weight,
    "font_family": self.font_family,
    "is_italic": self.is_italic,
    "fill": self.fill.map_or(null, v => Json(v)),
  }
}

///|
pub impl FromJson for PdfEditableSpan with fn from_json(json, path) {
  let o = JsonObject::decode(json, path, "PdfEditableSpan")
  let min_y = o.pdf_number("min_y")
  let max_y = o.pdf_number("max_y")
  let font_size_user = o.pdf_number("font_size_user")
  guard min_y <= max_y && font_size_user > 0 else {
    raise JsonDecodeError((path, "invalid PDF span height or font size"))
  }
  {
    carets: o.required_array_of("carets"),
    line_index: o.required_int("line_index"),
    text: o.required_string("text"),
    min_y,
    max_y,
    baseline_x: o.pdf_number("baseline_x"),
    baseline_y: o.pdf_number("baseline_y"),
    font_size_user,
    font_weight: o.required_int("font_weight"),
    font_family: o.required_string("font_family"),
    is_italic: o.required_bool("is_italic"),
    fill: if o.optional_json("fill") is Some(_) {
      Some(o.required_array_of("fill"))
    } else {
      None
    },
  }
}

///|
pub impl ToJson for PdfEditableLine with fn to_json(self) {
  {
    "page": self.page,
    "source": self.source,
    "text": self.text,
    "spans": self.spans,
    "min_x": self.min_x,
    "min_y": self.min_y,
    "max_x": self.max_x,
    "max_y": self.max_y,
    "trimmed_min_x": self.trimmed_min_x,
    "trimmed_min_y": self.trimmed_min_y,
    "trimmed_max_x": self.trimmed_max_x,
    "trimmed_max_y": self.trimmed_max_y,
    "baseline_x": self.baseline_x,
    "baseline_y": self.baseline_y,
    "wrap": self.wrap.map_or(null, v => Json(v)),
    "editable": self.editable,
  }
}

///|
pub impl FromJson for PdfEditableLine with fn from_json(json, path) {
  let o = JsonObject::decode(json, path, "PdfEditableLine")
  let line : PdfEditableLine = {
    page: o.required_int("page"),
    source: o.pdf_source(),
    text: o.required_string("text"),
    spans: o.required_array_of("spans"),
    min_x: o.pdf_number("min_x"),
    min_y: o.pdf_number("min_y"),
    max_x: o.pdf_number("max_x"),
    max_y: o.pdf_number("max_y"),
    trimmed_min_x: o.pdf_number("trimmed_min_x"),
    trimmed_min_y: o.pdf_number("trimmed_min_y"),
    trimmed_max_x: o.pdf_number("trimmed_max_x"),
    trimmed_max_y: o.pdf_number("trimmed_max_y"),
    baseline_x: o.pdf_number("baseline_x"),
    baseline_y: o.pdf_number("baseline_y"),
    wrap: o.pdf_wrap(),
    editable: o.required_bool("editable"),
  }
  guard line.page >= 1 &&
    line.min_x <= line.max_x &&
    line.min_y <= line.max_y &&
    line.trimmed_min_x <= line.trimmed_max_x &&
    line.trimmed_min_y <= line.trimmed_max_y else {
    raise JsonDecodeError((path, "invalid PDF page or bounding box"))
  }
  line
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
  let o = JsonObject::decode(json, path, "InspectPdfTextReply")
  match o.required_string("kind") {
    "lines" =>
      PdfTextLines(
        sig=o.required_string("sig"),
        lines=o.required_array_of("lines"),
      )
    "encrypted" => PdfTextEncrypted
    "failed" => PdfTextInspectFailed(message=o.required_string("message"))
    _ =>
      raise JsonDecodeError(
        (path.add_key("kind"), "unknown PDF text inspect reply kind"),
      )
  }
}

///|
pub impl FromJson for EditPdfTextPayload with fn from_json(json, path) {
  let o = JsonObject::decode(json, path, "EditPdfTextPayload")
  let page = o.required_int("page")
  let segments = o.required_string_array("segments")
  guard page >= 1 && !segments.is_empty() else {
    raise JsonDecodeError(
      (path, "expected a PDF page and replacement segments"),
    )
  }
  {
    path: o.required_string("path"),
    expected_sig: o.required_string("expected_sig"),
    page,
    source: o.pdf_source(),
    segments,
    wrap: o.pdf_wrap(),
  }
}

///|
fn EditPdfTextPayload::fields(self : EditPdfTextPayload) -> Map[String, Json] {
  {
    "path": Json(self.path),
    "expected_sig": Json(self.expected_sig),
    "page": Json(self.page),
    "source": Json(self.source),
    "segments": Json(self.segments),
    "wrap": self.wrap.map_or(null, v => Json(v)),
  }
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
  let o = JsonObject::decode(json, path, "EditPdfTextReply")
  match o.required_string("kind") {
    "preview" =>
      PdfTextPreview(
        data_base64=o.required_string("data_base64"),
        lines=o.required_array_of("lines"),
      )
    "saved" =>
      PdfTextSaved(
        data_base64=o.required_string("data_base64"),
        sig=o.required_string("sig"),
        lines=o.required_array_of("lines"),
      )
    "conflict" => PdfTextConflict(current_sig=o.optional_string("current_sig"))
    "refused" => PdfTextRefused(message=o.required_string("message"))
    _ =>
      raise JsonDecodeError(
        (path.add_key("kind"), "unknown PDF text edit reply kind"),
      )
  }
}
