///|
/// Request to inspect logical text blocks and rich spans in Page User Space for an open PDF.
#derive(Debug, Eq)
pub(all) struct InspectPdfTextPayload {
  path : String
}

///|
/// The viewer needs the original run boundaries and UTF-16 insertion points.
/// The host retains fonts, ink, source operators and paragraph layout.
#derive(Debug, Eq)
pub(all) struct PdfEditableSpan {
  text : String
  line_index : Int32
  carets : Array[(Int32, Double)]
  min_y : Double
  max_y : Double
}

///|
/// Bounds and repaint rectangles are (min x, min y, max x, max y) in PDF user space.
#derive(Debug, Eq)
pub(all) struct PdfEditableLine {
  page : Int32
  block_id : String
  bounds : (Double, Double, Double, Double)
  text : String
  spans : Array[PdfEditableSpan]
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
  block_id : String
  // One string per original span in order, including emptied spans.
  segments : Array[String]
}

///|
/// One UTF-8 byte-range replacement applied to a workspace `.typ` file.
#derive(Debug, Eq)
pub(all) struct PdfTypstHunk {
  before_start : Int32
  after_start : Int32
  before : String
  after : String
}

///|
/// Verified patch record for a workspace `.typ` file updated alongside a PDF edit.
#derive(Debug, Eq)
pub(all) struct PdfTypstFilePatch {
  path : String
  source_file : String
  before_sha256 : String
  after_sha256 : String
  hunks : Array[PdfTypstHunk]
}

///|
#derive(Debug, Eq)
pub(all) enum PdfTypstRestoreDirection {
  TypstUndo
  TypstRedo
}

///|
/// Optional `.typ` patch replay attached to a PDF history snapshot restore.
#derive(Debug, Eq)
pub(all) struct PdfTypstRestore {
  direction : PdfTypstRestoreDirection
  patches : Array[PdfTypstFilePatch]
}

///|
/// Outcome of attempting to mirror a PDF edit back into its workspace Typst source.
#derive(Debug, Eq)
pub(all) enum PdfTypstSync {
  NoTypstSource
  TypstSynced(patches~ : Array[PdfTypstFilePatch])
  TypstFallback(source_files~ : Array[String])
}

///|
/// The text transition applied by a history restore, in write order.
#derive(Debug, Eq)
pub(all) struct PdfTextChange {
  page : Int32
  block_id : String
  original : String
  updated : String
  typst_sources : Array[String]
}

///|
#derive(Debug, Eq)
pub(all) enum PdfWriteRequest {
  ReplaceText(EditPdfTextPayload, workspace~ : String?)
  RestoreSnapshot(
    path~ : String,
    workspace~ : String?,
    expected_sig~ : String,
    data_base64~ : String,
    typst_restore~ : PdfTypstRestore?,
    change~ : PdfTextChange?,
  )
}

///|
/// Preview contains a one-page PDF. Only saved replies advance the file signature.
#derive(Debug, Eq)
pub(all) enum EditPdfTextReply {
  PdfTextPreview(
    data_base64~ : String,
    block~ : PdfEditableLine?,
    dirty_rect~ : (Double, Double, Double, Double),
  )
  PdfTextSaved(
    data_base64~ : String,
    sig~ : String,
    lines~ : Array[PdfEditableLine],
    typst_sync~ : PdfTypstSync,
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
pub extend PdfTypstHunk with ToJson::{to_json}

///|
pub extend PdfTypstFilePatch with ToJson::{to_json}

///|
pub extend PdfTypstRestoreDirection with ToJson::{to_json}

///|
pub extend PdfTypstRestore with ToJson::{to_json}

///|
pub extend PdfTypstSync with ToJson::{to_json}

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
fn JsonObject::pdf_rect(
  self : JsonObject,
  key : String,
) -> (Double, Double, Double, Double) raise @json.JsonDecodeError {
  let path = self.path.add_key(key)
  let (l, b, r, t) : (Double, Double, Double, Double) = @json.from_json(
    self.required_json(key),
    path~,
  )
  guard l.is_finite() &&
    b.is_finite() &&
    r.is_finite() &&
    t.is_finite() &&
    l <= r &&
    b <= t else {
    raise JsonDecodeError((path, "invalid PDF rectangle"))
  }
  (l, b, r, t)
}

///|
fn JsonObject::exact_int(
  self : JsonObject,
  key : String,
) -> Int32 raise @json.JsonDecodeError {
  let raw = self.required_json(key)
  let path = self.path.add_key(key)
  let decoded : Int32 = @json.from_json(raw, path~)
  guard raw is Number(number, ..) &&
    number.is_finite() &&
    number == decoded.to_double() else {
    raise JsonDecodeError((path, "expected an integer"))
  }
  decoded
}

///|
fn JsonObject::pdf_target(
  self : JsonObject,
) -> (Int32, String) raise @json.JsonDecodeError {
  let page = self.exact_int("page")
  let id = self.required_string("block_id")
  guard page >= 1 && !id.is_empty() else {
    raise JsonDecodeError((self.path, "expected a PDF page and block ID"))
  }
  (page, id)
}

///|
pub impl ToJson for PdfEditableSpan with fn to_json(self) {
  {
    "text": self.text,
    "line_index": self.line_index,
    "carets": self.carets,
    "min_y": self.min_y,
    "max_y": self.max_y,
  }
}

///|
pub impl FromJson for PdfEditableSpan with fn from_json(json, path) {
  let o = JsonObject::decode(json, path, "PdfEditableSpan")
  guard o.required_json("min_y") is Number(min_y, ..) &&
    o.required_json("max_y") is Number(max_y, ..) &&
    min_y.is_finite() &&
    max_y.is_finite() &&
    min_y <= max_y else {
    raise JsonDecodeError((path, "invalid PDF span height"))
  }
  {
    text: o.required_string("text"),
    line_index: o.exact_int("line_index"),
    carets: o.required_array_of("carets"),
    min_y,
    max_y,
  }
}

///|
pub impl ToJson for PdfEditableLine with fn to_json(self) {
  {
    "page": self.page,
    "block_id": self.block_id,
    "bounds": self.bounds,
    "text": self.text,
    "spans": self.spans,
    "editable": self.editable,
  }
}

///|
pub impl FromJson for PdfEditableLine with fn from_json(json, path) {
  let o = JsonObject::decode(json, path, "PdfEditableLine")
  let (page, block_id) = o.pdf_target()
  {
    page,
    block_id,
    bounds: o.pdf_rect("bounds"),
    text: o.required_string("text"),
    spans: o.required_array_of("spans"),
    editable: o.required_bool("editable"),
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
  let (page, block_id) = o.pdf_target()
  let segments = o.required_string_array("segments")
  guard !segments.is_empty() else {
    raise JsonDecodeError((path, "expected replacement segments"))
  }
  {
    path: o.required_string("path"),
    expected_sig: o.required_string("expected_sig"),
    page,
    block_id,
    segments,
  }
}

///|
fn EditPdfTextPayload::fields(self : EditPdfTextPayload) -> Map[String, Json] {
  {
    "path": Json(self.path),
    "expected_sig": Json(self.expected_sig),
    "page": Json(self.page),
    "block_id": Json(self.block_id),
    "segments": Json(self.segments),
  }
}

///|
pub impl ToJson for EditPdfTextPayload with fn to_json(self) {
  Json::object(self.fields())
}

///|
pub impl ToJson for PdfTypstHunk with fn to_json(self) {
  {
    "before_start": Json(self.before_start),
    "after_start": Json(self.after_start),
    "before": Json(self.before),
    "after": Json(self.after),
  }
}

///|
pub impl FromJson for PdfTypstHunk with fn from_json(json, path) {
  let o = JsonObject::decode(json, path, "PdfTypstHunk")
  let before_start = o.exact_int("before_start")
  let after_start = o.exact_int("after_start")
  guard before_start >= 0 && after_start >= 0 else {
    raise JsonDecodeError((path, "invalid Typst byte offset"))
  }
  {
    before_start,
    after_start,
    before: o.required_string("before"),
    after: o.required_string("after"),
  }
}

///|
pub impl ToJson for PdfTypstFilePatch with fn to_json(self) {
  {
    "path": Json(self.path),
    "source_file": Json(self.source_file),
    "before_sha256": Json(self.before_sha256),
    "after_sha256": Json(self.after_sha256),
    "hunks": Json(self.hunks),
  }
}

///|
pub impl FromJson for PdfTypstFilePatch with fn from_json(json, path) {
  let o = JsonObject::decode(json, path, "PdfTypstFilePatch")
  let file_path = o.required_string("path")
  let source_file = o.required_string("source_file")
  let before_sha256 = o.required_string("before_sha256")
  let after_sha256 = o.required_string("after_sha256")
  let hunks : Array[PdfTypstHunk] = o.required_array_of("hunks")
  guard !file_path.is_empty() &&
    !source_file.is_empty() &&
    !before_sha256.is_empty() &&
    !after_sha256.is_empty() &&
    !hunks.is_empty() else {
    raise JsonDecodeError((path, "invalid Typst file patch"))
  }
  { path: file_path, source_file, before_sha256, after_sha256, hunks, }
}

///|
pub impl ToJson for PdfTypstRestoreDirection with fn to_json(self) {
  match self {
    TypstUndo => "undo"
    TypstRedo => "redo"
  }
}

///|
pub impl FromJson for PdfTypstRestoreDirection with fn from_json(json, path) {
  match json {
    String("undo") => TypstUndo
    String("redo") => TypstRedo
    _ =>
      raise JsonDecodeError(
        (path, "expected Typst restore direction \"undo\" or \"redo\""),
      )
  }
}

///|
pub impl ToJson for PdfTypstRestore with fn to_json(self) {
  { "direction": Json(self.direction), "patches": Json(self.patches) }
}

///|
pub impl FromJson for PdfTypstRestore with fn from_json(json, path) {
  let o = JsonObject::decode(json, path, "PdfTypstRestore")
  let direction : PdfTypstRestoreDirection = @json.from_json(
    o.required_json("direction"),
    path=path.add_key("direction"),
  )
  let patches : Array[PdfTypstFilePatch] = o.required_array_of("patches")
  guard !patches.is_empty() else {
    raise JsonDecodeError((path, "expected Typst restore patches"))
  }
  { direction, patches, }
}

///|
pub impl ToJson for PdfTypstSync with fn to_json(self) {
  match self {
    NoTypstSource => { "kind": "none" }
    TypstSynced(patches~) => { "kind": "synced", "patches": Json(patches) }
    TypstFallback(source_files~) =>
      { "kind": "fallback", "source_files": Json(source_files) }
  }
}

///|
pub impl FromJson for PdfTypstSync with fn from_json(json, path) {
  let o = JsonObject::decode(json, path, "PdfTypstSync")
  match o.required_string("kind") {
    "none" => NoTypstSource
    "synced" => {
      let patches : Array[PdfTypstFilePatch] = o.required_array_of("patches")
      guard !patches.is_empty() else {
        raise JsonDecodeError((path, "expected synced Typst patches"))
      }
      TypstSynced(patches~)
    }
    "fallback" => {
      let source_files = o.required_string_array("source_files")
      guard !source_files.is_empty() else {
        raise JsonDecodeError((path, "expected fallback Typst source files"))
      }
      TypstFallback(source_files~)
    }
    _ =>
      raise JsonDecodeError(
        (path.add_key("kind"), "unknown Typst sync outcome"),
      )
  }
}

///|
pub impl ToJson for PdfTextChange with fn to_json(self) {
  {
    "page": self.page,
    "block_id": self.block_id,
    "original": self.original,
    "updated": self.updated,
    "typst_sources": self.typst_sources,
  }
}

///|
pub impl FromJson for PdfTextChange with fn from_json(json, path) {
  let o = JsonObject::decode(json, path, "PdfTextChange")
  let (page, block_id) = o.pdf_target()
  {
    page,
    block_id,
    original: o.required_string("original"),
    updated: o.required_string("updated"),
    typst_sources: o.required_string_array("typst_sources"),
  }
}

///|
pub impl FromJson for PdfWriteRequest with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "PdfWriteRequest")
  let workspace = object.optional_string("workspace")
  match object.required_string("kind") {
    "replace" => ReplaceText(@json.from_json(json, path~), workspace~)
    "restore" => {
      let typst_restore = match object.optional_json("typst_restore") {
        None | Some(Null) => None
        Some(value) =>
          Some(@json.from_json(value, path=path.add_key("typst_restore")))
      }
      RestoreSnapshot(
        path=object.required_string("path"),
        workspace~,
        expected_sig=object.required_string("expected_sig"),
        data_base64=object.required_string("restore_data_base64"),
        typst_restore~,
        change=match object.optional_json("change") {
          None | Some(Null) => None
          Some(value) =>
            Some(@json.from_json(value, path=path.add_key("change")))
        },
      )
    }
    _ => raise JsonDecodeError((path, "unknown PDF write operation"))
  }
}

///|
pub impl ToJson for PdfWriteRequest with fn to_json(self) {
  match self {
    ReplaceText(edit, workspace~) => {
      let fields = edit.fields()
      fields["kind"] = "replace"
      if workspace is Some(root) {
        fields["workspace"] = Json(root)
      }
      Json::object(fields)
    }
    RestoreSnapshot(
      path~,
      workspace~,
      expected_sig~,
      data_base64~,
      typst_restore~,
      change~,
    ) => {
      let fields : Map[String, Json] = {
        "kind": "restore",
        "path": Json(path),
        "expected_sig": Json(expected_sig),
        "restore_data_base64": Json(data_base64),
      }
      if workspace is Some(root) {
        fields["workspace"] = Json(root)
      }
      if change is Some(edit) {
        fields["change"] = Json(edit)
      }
      if typst_restore is Some(restore) {
        fields["typst_restore"] = Json(restore)
      }
      Json::object(fields)
    }
  }
}

///|
pub impl ToJson for EditPdfTextReply with fn to_json(self) {
  match self {
    PdfTextPreview(data_base64~, block~, dirty_rect~) =>
      {
        "kind": "preview",
        "data_base64": Json(data_base64),
        "block": block.map_or(null, b => Json(b)),
        "dirty_rect": Json(dirty_rect),
      }
    PdfTextSaved(data_base64~, sig~, lines~, typst_sync~) => {
      let fields : Map[String, Json] = {
        "kind": "saved",
        "data_base64": Json(data_base64),
        "sig": Json(sig),
        "lines": Json(lines),
      }
      if !(typst_sync is NoTypstSource) {
        fields["typst_sync"] = Json(typst_sync)
      }
      Json::object(fields)
    }
    PdfTextConflict(current_sig~) =>
      {
        "kind": "conflict",
        "current_sig": current_sig.map_or(null, sig => Json(sig)),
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
        block=match o.required_json("block") {
          Null => None
          value => Some(@json.from_json(value, path=path.add_key("block")))
        },
        dirty_rect=o.pdf_rect("dirty_rect"),
      )
    "saved" => {
      let typst_sync = match o.optional_json("typst_sync") {
        None | Some(Null) => NoTypstSource
        Some(value) => @json.from_json(value, path=path.add_key("typst_sync"))
      }
      PdfTextSaved(
        data_base64=o.required_string("data_base64"),
        sig=o.required_string("sig"),
        lines=o.required_array_of("lines"),
        typst_sync~,
      )
    }
    "conflict" => PdfTextConflict(current_sig=o.optional_string("current_sig"))
    "refused" => PdfTextRefused(message=o.required_string("message"))
    _ =>
      raise JsonDecodeError(
        (path.add_key("kind"), "unknown PDF text edit reply kind"),
      )
  }
}

///|
/// Client-side layout operations. Document bytes travel separately via structured clone.
#derive(ToJson, FromJson)
pub(all) enum PdfLayoutRequest {
  Inspect
  Preview(EditPdfTextPayload)
  Save(PdfWriteRequest)
}

///|
#derive(ToJson, FromJson)
pub(all) enum PdfLayoutReply {
  Lines(Array[PdfEditableLine])
  Prepared(Array[PdfEditableLine], PdfTypstSync, Array[WorkspaceChange])
  Encrypted
  Failed(String)
  Edit(EditPdfTextReply)
}
