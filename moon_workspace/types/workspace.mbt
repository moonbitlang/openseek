///|
/// `fs.watch` points this client connection's watcher at the absolute root in
/// `path`. Other desktop or remote connections keep their own watchers.
/// Stopping is its own method, `fs.unwatch`.
#derive(Debug, Eq)
pub(all) struct WatchWorkspacePayload {
  path : String
  files : Array[String]
  directories : Array[String]
  // Keep every non-ignored descendant observable while a workspace-wide file
  // index is live. Shallow mode remains sufficient for open files and the
  // explorer's explicitly listed directories.
  recursive : Bool?
  // Concrete watcher/failure identity. Clients change it for every desired
  // configuration so a replaced watcher's delayed failure is stale.
  generation : String
}

///|
/// Request the package dependency graph for one concrete `moon.mod` shown by
/// the file editor. `root` is the owning conversation checkout and `path` is
/// relative to it; the Host revalidates both before invoking Moon.
#derive(Debug, Eq)
pub(all) struct MoonPackageGraphPayload {
  session : String
  root : String
  path : String
}

///|
pub impl FromJson for MoonPackageGraphPayload with fn from_json(json, path) {
  guard json is Object(fields) else {
    raise JsonDecodeError((path, "expected Moon package-graph payload"))
  }
  let object = JsonObject::of(fields, path)
  {
    session: object.required_string("session"),
    root: object.required_string("root"),
    path: object.required_string("path"),
  }
}

///|
pub impl ToJson for MoonPackageGraphPayload with fn to_json(self) {
  { "session": self.session, "root": self.root, "path": self.path }
}

///|
/// `lsp_open` checks a source in the project named by the explicit `root`.
/// `path` is workspace-relative or an absolute standard-library resource path.
/// Workspace files check their module; standard-library files keep project cwd.
/// The reply carries the file's diagnostics from that run; other files'
/// changes from the same run — and later runs — arrive as `diagnostics`
/// events.
#derive(Debug, Eq)
pub(all) struct LspOpenPayload {
  session : String
  root : String
  path : String
}

///|
pub impl FromJson for LspOpenPayload with fn from_json(json, path) {
  guard json is Object(fields) else {
    raise JsonDecodeError((path, "expected LSP open payload"))
  }
  let object = JsonObject::of(fields, path)
  let session = object.required_string("session")
  let root = object.required_string("root")
  let file_path = object.required_string("path")
  { session, root, path: file_path, }
}

///|
pub impl ToJson for LspOpenPayload with fn to_json(self) {
  { "session": self.session, "root": self.root, "path": self.path }
}

///|
/// `hover` asks for hover at a zero-based `line`/`character` in `path`, which
/// is workspace-relative or an absolute standard-library resource path. The
/// explicit `root` remains the owning project context.
#derive(Debug, Eq)
pub(all) struct LspHoverPayload {
  session : String
  root : String
  path : String
  line : Int32
  character : Int32
}

///|
pub impl FromJson for LspHoverPayload with fn from_json(json, path) {
  guard json is Object(fields) else {
    raise JsonDecodeError((path, "expected LSP hover payload"))
  }
  let object = JsonObject::of(fields, path)
  let session = object.required_string("session")
  let root = object.required_string("root")
  let file_path = object.required_string("path")
  let line = object.required_int("line")
  let character = object.required_int("character")
  // Hover converts these zero-based coordinates to one-based CLI arguments.
  guard line >= 0 &&
    character >= 0 &&
    line < 2147483647 &&
    character < 2147483647 else {
    raise JsonDecodeError(
      (path, "line and character must be nonnegative zero-based integers"),
    )
  }
  { session, root, path: file_path, line, character, }
}

///|
pub impl ToJson for LspHoverPayload with fn to_json(self) {
  {
    "session": self.session,
    "root": self.root,
    "path": self.path,
    "line": self.line,
    "character": self.character,
  }
}

///|
/// `workspace_symbols` searches the explicit absolute `root` for `query`
/// (fuzzy-matched by `moon ide workspace-symbols`).
#derive(Debug, Eq)
pub(all) struct WorkspaceSymbolsPayload {
  session : String
  root : String
  query : String
}

///|
pub impl FromJson for WorkspaceSymbolsPayload with fn from_json(json, path) {
  guard json is Object(fields) else {
    raise JsonDecodeError((path, "expected workspace-symbol payload"))
  }
  let object = JsonObject::of(fields, path)
  let session = object.required_string("session")
  let root = object.required_string("root")
  let query = object.required_string("query")
  { session, root, query, }
}

///|
pub impl ToJson for WorkspaceSymbolsPayload with fn to_json(self) {
  { "session": self.session, "root": self.root, "query": self.query }
}

///|
/// A source position for Moon IDE navigation. `line` and `column` are positive,
/// one-based numbers which the host passes to `moon ide --loc` unchanged.
/// `path` is workspace-relative, or an absolute standard-library resource path.
#derive(Debug, Eq)
pub(all) struct MoonIdeNavigationPayload {
  session : String
  root : String
  path : String
  line : Int32
  column : Int32
}

///|
pub impl FromJson for MoonIdeNavigationPayload with fn from_json(json, path) {
  guard json is Object(fields) else {
    raise JsonDecodeError((path, "expected Moon IDE navigation payload"))
  }
  let object = JsonObject::of(fields, path)
  let session = object.required_string("session")
  let root = object.required_string("root")
  let file_path = object.required_string("path")
  let line = object.required_int("line")
  let column = object.required_int("column")
  guard line > 0 && column > 0 else {
    raise JsonDecodeError(
      (path, "line and column must be positive one-based integers"),
    )
  }
  { session, root, path: file_path, line, column, }
}

///|
pub impl ToJson for MoonIdeNavigationPayload with fn to_json(self) {
  {
    "session": self.session,
    "root": self.root,
    "path": self.path,
    "line": self.line,
    "column": self.column,
  }
}

///|
/// Request reference CodeLens rows for a workspace or standard-library source.
/// Unlike navigation, no cursor position is needed: Moon IDE scans the whole
/// authorized file and returns zero-based LSP ranges for every lens.
#derive(Debug, Eq)
pub(all) struct MoonIdeCodeLensPayload {
  session : String
  root : String
  path : String
}

///|
pub impl FromJson for MoonIdeCodeLensPayload with fn from_json(json, path) {
  guard json is Object(fields) else {
    raise JsonDecodeError((path, "expected Moon IDE CodeLens payload"))
  }
  let object = JsonObject::of(fields, path)
  {
    session: object.required_string("session"),
    root: object.required_string("root"),
    path: object.required_string("path"),
  }
}

///|
pub impl ToJson for MoonIdeCodeLensPayload with fn to_json(self) {
  { "session": self.session, "root": self.root, "path": self.path }
}

///|
#derive(Debug, Eq, FromJson(fields(kind_(rename="kind"))), ToJson(fields(kind_(rename="kind"))))
pub(all) struct FsEventPayload {
  kind_ : String
  path : String
  old_path : String?
}

///|
pub extend FsEventPayload with Debug::{to_repr}

///|
pub extend FsEventPayload with FromJson::{from_json}

///|
pub extend FsEventPayload with Eq::{equal, not_equal}

///|
pub extend FsEventPayload with ToJson::{to_json}

///|
pub extend LspHoverPayload with Debug::{to_repr}

///|
pub extend LspHoverPayload with FromJson::{from_json}

///|
pub extend LspHoverPayload with Eq::{equal, not_equal}

///|
pub extend LspHoverPayload with ToJson::{to_json}

///|
pub extend LspOpenPayload with Debug::{to_repr}

///|
pub extend LspOpenPayload with FromJson::{from_json}

///|
pub extend LspOpenPayload with Eq::{equal, not_equal}

///|
pub extend LspOpenPayload with ToJson::{to_json}

///|
pub extend MoonIdeNavigationPayload with Debug::{to_repr}

///|
pub extend MoonIdeNavigationPayload with FromJson::{from_json}

///|
pub extend MoonIdeNavigationPayload with Eq::{equal, not_equal}

///|
pub extend MoonIdeNavigationPayload with ToJson::{to_json}

///|
pub extend MoonPackageGraphPayload with Debug::{to_repr}

///|
pub extend MoonPackageGraphPayload with FromJson::{from_json}

///|
pub extend MoonPackageGraphPayload with Eq::{equal, not_equal}

///|
pub extend MoonPackageGraphPayload with ToJson::{to_json}

///|
pub extend MoonIdeCodeLensPayload with Debug::{to_repr}

///|
pub extend MoonIdeCodeLensPayload with FromJson::{from_json}

///|
pub extend MoonIdeCodeLensPayload with Eq::{equal, not_equal}

///|
pub extend MoonIdeCodeLensPayload with ToJson::{to_json}

///|
pub extend WatchWorkspacePayload with Debug::{to_repr}

///|
pub extend WatchWorkspacePayload with FromJson::{from_json}

///|
pub extend WatchWorkspacePayload with Eq::{equal, not_equal}

///|
pub extend WatchWorkspacePayload with ToJson::{to_json}

///|
pub extend WorkspaceSymbolsPayload with Debug::{to_repr}

///|
pub extend WorkspaceSymbolsPayload with FromJson::{from_json}

///|
pub extend WorkspaceSymbolsPayload with Eq::{equal, not_equal}

///|
pub extend WorkspaceSymbolsPayload with ToJson::{to_json}

///|
pub impl FromJson for WatchWorkspacePayload with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "WatchWorkspacePayload")
  {
    path: @json.from_json(
      object.required_json("path"),
      path=path.add_key("path"),
    ),
    files: @json.from_json(
      object.required_json("files"),
      path=path.add_key("files"),
    ),
    directories: @json.from_json(
      object.required_json("directories"),
      path=path.add_key("directories"),
    ),
    recursive: match object.optional_json("recursive") {
      None => None
      Some(value) =>
        Some(@json.from_json(value, path=path.add_key("recursive")))
    },
    generation: @json.from_json(
      object.required_json("generation"),
      path=path.add_key("generation"),
    ),
  }
}

///|
pub impl ToJson for WatchWorkspacePayload with fn to_json(self) {
  let fields : Map[String, Json] = Map([])
  fields["path"] = Json(self.path)
  fields["files"] = Json(self.files)
  fields["directories"] = Json(self.directories)
  if self.recursive is Some(value) {
    fields["recursive"] = Json(value)
  }
  fields["generation"] = Json(self.generation)
  Json(fields)
}

///|
/// One Moon IDE navigation result. The host validates the CLI path against the
/// physical root, then maps it back under the supplied root's lexical
/// spelling. Its compact range becomes explicit numeric fields while
/// line and column values retain the coordinates emitted by Moon IDE.
#derive(Debug, Eq)
pub(all) struct MoonIdeLocation {
  path : String
  start_line : Int32
  start_column : Int32
  end_line : Int32
  end_column : Int32
  // Definition results and unclassified providers omit this annotation.
  is_test : Bool?
}

///|
// Required coordinates reject missing/null/malformed values; unknown fields
// are ignored. Classification may be absent, but a present value must be bool.
pub impl FromJson for MoonIdeLocation with fn from_json(json, path) {
  guard json is Object(fields) else {
    raise JsonDecodeError((path, "expected Moon IDE location"))
  }
  let is_test = match fields.get("is_test") {
    None => None
    Some(True) => Some(true)
    Some(False) => Some(false)
    _ => raise JsonDecodeError((path.add_key("is_test"), "expected boolean"))
  }
  {
    path: @json.from_json(
      fields.get("path").unwrap_or(null),
      path=path.add_key("path"),
    ),
    start_line: @json.from_json(
      fields.get("start_line").unwrap_or(null),
      path=path.add_key("start_line"),
    ),
    start_column: @json.from_json(
      fields.get("start_column").unwrap_or(null),
      path=path.add_key("start_column"),
    ),
    end_line: @json.from_json(
      fields.get("end_line").unwrap_or(null),
      path=path.add_key("end_line"),
    ),
    end_column: @json.from_json(
      fields.get("end_column").unwrap_or(null),
      path=path.add_key("end_column"),
    ),
    is_test,
  }
}

///|
pub impl ToJson for MoonIdeLocation with fn to_json(self) {
  let fields : Map[String, Json] = {
    "path": Json(self.path),
    "start_line": Json(self.start_line),
    "start_column": Json(self.start_column),
    "end_line": Json(self.end_line),
    "end_column": Json(self.end_column),
  }
  if self.is_test is Some(value) {
    fields["is_test"] = Json(value)
  }
  Json(fields)
}

///|
/// Shared reply shape for `moonide.definition` and `moonide.references`.
#derive(Debug, Eq)
pub(all) struct MoonIdeLocationsReply {
  locations : Array[MoonIdeLocation]
}

///|
/// The result of asking the Host to run `moon tree --package --json` for an
/// opened module manifest. Operational failures stay in-band so the local
/// Proton bridge cannot replace the useful Moon error with a generic rejected
/// command message, and the already-loaded manifest source remains usable.
#derive(Debug, Eq)
pub(all) enum MoonPackageGraphReply {
  PackageGraphSource(source~ : String)
  PackageGraphError(message~ : String)
}

///|
pub impl ToJson for MoonPackageGraphReply with fn to_json(self) {
  match self {
    PackageGraphSource(source~) => { "kind": "source", "source": source }
    PackageGraphError(message~) => { "kind": "error", "message": message }
  }
}

///|
pub impl FromJson for MoonPackageGraphReply with fn from_json(json, path) {
  guard json is Object(fields) && fields.get("kind") is Some(String(kind_)) else {
    raise JsonDecodeError((path, "expected Moon package-graph reply"))
  }
  match kind_ {
    "source" => {
      guard fields.get("source") is Some(String(source)) else {
        raise JsonDecodeError(
          (path.add_key("source"), "package-graph source must be a string"),
        )
      }
      PackageGraphSource(source~)
    }
    "error" => {
      guard fields.get("message") is Some(String(message)) else {
        raise JsonDecodeError(
          (path.add_key("message"), "package-graph error must be a string"),
        )
      }
      PackageGraphError(message~)
    }
    _ =>
      raise JsonDecodeError(
        (path.add_key("kind"), "unknown Moon package-graph reply kind"),
      )
  }
}

///|
#derive(Debug, Eq)
pub(all) struct LspPosition {
  line : Int32
  character : Int32
}

///|
#derive(Debug, Eq)
pub(all) struct LspRange {
  start : LspPosition
  end : LspPosition
}

///|
/// The two reference actions emitted by the supported Moon IDE CodeLens
/// command. The host converts `position` to zero-based LSP coordinates. Local locations
/// have already been canonicalized by the host and carry the navigation
/// protocol's one-based numeric ranges.
#derive(Debug, Eq)
pub(all) enum MoonIdeCodeLensAction {
  Local(position~ : LspPosition, locations~ : Array[MoonIdeLocation])
  Outside(position~ : LspPosition)
}

///|
pub impl ToJson for MoonIdeCodeLensAction with fn to_json(self) {
  match self {
    Local(position~, locations~) =>
      { "kind": "local", "position": position, "locations": locations }
    Outside(position~) => { "kind": "outside", "position": position }
  }
}

///|
pub impl FromJson for MoonIdeCodeLensAction with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "Moon IDE CodeLens action")
  let position : LspPosition = @json.from_json(
    object.required_json("position"),
    path=path.add_key("position"),
  )
  match object.required_string("kind") {
    "local" => {
      let locations : Array[MoonIdeLocation] = @json.from_json(
        object.required_json("locations"),
        path=path.add_key("locations"),
      )
      Local(position~, locations~)
    }
    "outside" => Outside(position~)
    _ =>
      raise JsonDecodeError(
        (path.add_key("kind"), "unknown Moon IDE CodeLens action kind"),
      )
  }
}

///|
/// One source CodeLens. Its anchor range and action position retain Moon
/// IDE's ranges converted to zero-based LSP coordinates by the host.
#derive(Debug, Eq)
pub(all) struct MoonIdeCodeLens {
  range : LspRange
  title : String
  action : MoonIdeCodeLensAction
}

///|
pub impl FromJson for MoonIdeCodeLens with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "Moon IDE CodeLens")
  {
    range: @json.from_json(
      object.required_json("range"),
      path=path.add_key("range"),
    ),
    title: object.required_string("title"),
    action: @json.from_json(
      object.required_json("action"),
      path=path.add_key("action"),
    ),
  }
}

///|
pub impl ToJson for MoonIdeCodeLens with fn to_json(self) {
  { "range": self.range, "title": self.title, "action": self.action }
}

///|
/// Host-normalized Moon IDE reference CodeLens rows.
#derive(Debug, Eq)
pub(all) struct MoonIdeCodeLensReply {
  lenses : Array[MoonIdeCodeLens]
}

///|
pub impl FromJson for MoonIdeCodeLensReply with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "Moon IDE CodeLens reply")
  {
    lenses: @json.from_json(
      object.required_json("lenses"),
      path=path.add_key("lenses"),
    ),
  }
}

///|
pub impl ToJson for MoonIdeCodeLensReply with fn to_json(self) {
  { "lenses": self.lenses }
}

///|
#derive(Debug, Eq)
pub(all) struct LspDiagnostic {
  range : LspRange
  message : String
  severity : Int32?
  tags : Array[Int32]?
}

///|
/// Reply to `lsp_open`: the file's current diagnostics (an LSP-shaped
/// `diagnostics` array, 0-based ranges), empty when the check reported none.
/// The field is absent when the check itself could not run — "no data", which
/// the client answers by keeping the markers it has, distinct from the empty
/// array's "no problems", which clears them.
#derive(Debug, Eq)
pub(all) struct LspDiagnosticsReply {
  diagnostics : Array[LspDiagnostic]?
}

///|
/// Reply to `hover`. An empty `value` means "no hover here". `range` (the four
/// position fields) marks the symbol the tooltip describes, valid only when
/// `has_range` is set; the front-end maps it back to a document offset.
#derive(Debug, Eq)
pub(all) struct LspHoverReply {
  value : String
  markdown : Bool
  has_range : Bool
  start_line : Int32
  start_character : Int32
  end_line : Int32
  end_character : Int32
}

///|
#derive(Debug, Eq)
pub(all) struct SymbolPosition {
  line : Int32
  col : Int32
}

///|
/// A symbol's location range on the wire, mirroring the LSP shape with
/// zero-based positions.
#derive(Debug, Eq)
pub(all) struct SymbolRange {
  start : SymbolPosition
  end : SymbolPosition
}

///|
/// One row of a `workspace_symbols` reply. `path` is root-relative and
/// `range` is the symbol's zero-based range (the front-end shows it
/// one-based) — all zeros when the row carried none; `kind` is the raw LSP
/// `SymbolKind` number, forwarded for the front-end to label or icon as it
/// likes, and omitted when unknown. `container` is the enclosing symbol's
/// name, omitted when the symbol has none.
#derive(Debug, Eq)
pub(all) struct SymbolItem {
  name : String
  kind : Int32?
  container : String?
  path : String
  range : SymbolRange
}

///|
/// Reply to `workspace_symbols`: the matching symbols, capped host-side.
#derive(Debug, Eq)
pub(all) struct WorkspaceSymbolsReply {
  symbols : Array[SymbolItem]
}

///|
pub extend LspDiagnostic with Debug::{to_repr}

///|
pub extend LspDiagnostic with FromJson::{from_json}

///|
pub extend LspDiagnostic with Eq::{equal, not_equal}

///|
pub extend LspDiagnostic with ToJson::{to_json}

///|
pub extend LspDiagnosticsReply with Debug::{to_repr}

///|
pub extend LspDiagnosticsReply with FromJson::{from_json}

///|
pub extend LspDiagnosticsReply with Eq::{equal, not_equal}

///|
pub extend LspDiagnosticsReply with ToJson::{to_json}

///|
pub extend LspHoverReply with Debug::{to_repr}

///|
pub extend LspHoverReply with FromJson::{from_json}

///|
pub extend LspHoverReply with Eq::{equal, not_equal}

///|
pub extend LspHoverReply with ToJson::{to_json}

///|
pub extend LspPosition with Debug::{to_repr}

///|
pub extend LspPosition with FromJson::{from_json}

///|
pub extend LspPosition with Eq::{equal, not_equal}

///|
pub extend LspPosition with ToJson::{to_json}

///|
pub extend LspRange with Debug::{to_repr}

///|
pub extend LspRange with FromJson::{from_json}

///|
pub extend LspRange with Eq::{equal, not_equal}

///|
pub extend LspRange with ToJson::{to_json}

///|
pub extend MoonIdeLocation with Debug::{to_repr}

///|
pub extend MoonIdeLocation with FromJson::{from_json}

///|
pub extend MoonIdeLocation with Eq::{equal, not_equal}

///|
pub extend MoonIdeLocation with ToJson::{to_json}

///|
pub extend MoonIdeLocationsReply with Debug::{to_repr}

///|
pub extend MoonIdeLocationsReply with FromJson::{from_json}

///|
pub extend MoonIdeLocationsReply with Eq::{equal, not_equal}

///|
pub extend MoonIdeLocationsReply with ToJson::{to_json}

///|
pub extend MoonPackageGraphReply with Debug::{to_repr}

///|
pub extend MoonPackageGraphReply with FromJson::{from_json}

///|
pub extend MoonPackageGraphReply with Eq::{equal, not_equal}

///|
pub extend MoonPackageGraphReply with ToJson::{to_json}

///|
pub extend MoonIdeCodeLensAction with Debug::{to_repr}

///|
pub extend MoonIdeCodeLensAction with FromJson::{from_json}

///|
pub extend MoonIdeCodeLensAction with Eq::{equal, not_equal}

///|
pub extend MoonIdeCodeLensAction with ToJson::{to_json}

///|
pub extend MoonIdeCodeLens with Debug::{to_repr}

///|
pub extend MoonIdeCodeLens with FromJson::{from_json}

///|
pub extend MoonIdeCodeLens with Eq::{equal, not_equal}

///|
pub extend MoonIdeCodeLens with ToJson::{to_json}

///|
pub extend MoonIdeCodeLensReply with Debug::{to_repr}

///|
pub extend MoonIdeCodeLensReply with FromJson::{from_json}

///|
pub extend MoonIdeCodeLensReply with Eq::{equal, not_equal}

///|
pub extend MoonIdeCodeLensReply with ToJson::{to_json}

///|
pub extend SymbolItem with Debug::{to_repr}

///|
pub extend SymbolItem with FromJson::{from_json}

///|
pub extend SymbolItem with Eq::{equal, not_equal}

///|
pub extend SymbolItem with ToJson::{to_json}

///|
pub extend SymbolPosition with Debug::{to_repr}

///|
pub extend SymbolPosition with FromJson::{from_json}

///|
pub extend SymbolPosition with Eq::{equal, not_equal}

///|
pub extend SymbolPosition with ToJson::{to_json}

///|
pub extend SymbolRange with Debug::{to_repr}

///|
pub extend SymbolRange with FromJson::{from_json}

///|
pub extend SymbolRange with Eq::{equal, not_equal}

///|
pub extend SymbolRange with ToJson::{to_json}

///|
pub extend WorkspaceSymbolsReply with Debug::{to_repr}

///|
pub extend WorkspaceSymbolsReply with FromJson::{from_json}

///|
pub extend WorkspaceSymbolsReply with Eq::{equal, not_equal}

///|
pub extend WorkspaceSymbolsReply with ToJson::{to_json}

///|
pub impl FromJson for MoonIdeLocationsReply with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "MoonIdeLocationsReply")
  {
    locations: @json.from_json(
      object.required_json("locations"),
      path=path.add_key("locations"),
    ),
  }
}

///|
pub impl ToJson for MoonIdeLocationsReply with fn to_json(self) {
  { "locations": Json(self.locations) }
}

///|
pub impl FromJson for LspPosition with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "LspPosition")
  {
    line: @json.from_json(
      object.required_json("line"),
      path=path.add_key("line"),
    ),
    character: @json.from_json(
      object.required_json("character"),
      path=path.add_key("character"),
    ),
  }
}

///|
pub impl ToJson for LspPosition with fn to_json(self) {
  { "line": Json(self.line), "character": Json(self.character) }
}

///|
pub impl FromJson for LspRange with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "LspRange")
  {
    start: @json.from_json(
      object.required_json("start"),
      path=path.add_key("start"),
    ),
    end: @json.from_json(object.required_json("end"), path=path.add_key("end")),
  }
}

///|
pub impl ToJson for LspRange with fn to_json(self) {
  { "start": self.start.to_json(), "end": self.end.to_json() }
}

///|
pub impl FromJson for LspDiagnostic with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "LspDiagnostic")
  {
    range: @json.from_json(
      object.required_json("range"),
      path=path.add_key("range"),
    ),
    message: @json.from_json(
      object.required_json("message"),
      path=path.add_key("message"),
    ),
    severity: match object.optional_json("severity") {
      None => None
      Some(value) => Some(@json.from_json(value, path=path.add_key("severity")))
    },
    tags: match object.optional_json("tags") {
      None => None
      Some(value) => Some(@json.from_json(value, path=path.add_key("tags")))
    },
  }
}

///|
pub impl ToJson for LspDiagnostic with fn to_json(self) {
  let fields : Map[String, Json] = Map([])
  fields["range"] = self.range.to_json()
  fields["message"] = Json(self.message)
  if self.severity is Some(value) {
    fields["severity"] = Json(value)
  }
  if self.tags is Some(value) {
    fields["tags"] = Json(value)
  }
  Json(fields)
}

///|
pub impl FromJson for LspDiagnosticsReply with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "LspDiagnosticsReply")
  {
    diagnostics: match object.optional_json("diagnostics") {
      None => None
      Some(value) =>
        Some(@json.from_json(value, path=path.add_key("diagnostics")))
    },
  }
}

///|
pub impl ToJson for LspDiagnosticsReply with fn to_json(self) {
  let fields : Map[String, Json] = Map([])
  if self.diagnostics is Some(value) {
    fields["diagnostics"] = Json(value)
  }
  Json(fields)
}

///|
pub impl FromJson for LspHoverReply with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "LspHoverReply")
  {
    value: @json.from_json(
      object.required_json("value"),
      path=path.add_key("value"),
    ),
    markdown: @json.from_json(
      object.required_json("markdown"),
      path=path.add_key("markdown"),
    ),
    has_range: @json.from_json(
      object.required_json("has_range"),
      path=path.add_key("has_range"),
    ),
    start_line: @json.from_json(
      object.required_json("start_line"),
      path=path.add_key("start_line"),
    ),
    start_character: @json.from_json(
      object.required_json("start_character"),
      path=path.add_key("start_character"),
    ),
    end_line: @json.from_json(
      object.required_json("end_line"),
      path=path.add_key("end_line"),
    ),
    end_character: @json.from_json(
      object.required_json("end_character"),
      path=path.add_key("end_character"),
    ),
  }
}

///|
pub impl ToJson for LspHoverReply with fn to_json(self) {
  {
    "value": Json(self.value),
    "markdown": Json(self.markdown),
    "has_range": Json(self.has_range),
    "start_line": Json(self.start_line),
    "start_character": Json(self.start_character),
    "end_line": Json(self.end_line),
    "end_character": Json(self.end_character),
  }
}

///|
pub impl FromJson for SymbolPosition with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "SymbolPosition")
  {
    line: @json.from_json(
      object.required_json("line"),
      path=path.add_key("line"),
    ),
    col: @json.from_json(object.required_json("col"), path=path.add_key("col")),
  }
}

///|
pub impl ToJson for SymbolPosition with fn to_json(self) {
  { "line": Json(self.line), "col": Json(self.col) }
}

///|
pub impl FromJson for SymbolRange with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "SymbolRange")
  {
    start: @json.from_json(
      object.required_json("start"),
      path=path.add_key("start"),
    ),
    end: @json.from_json(object.required_json("end"), path=path.add_key("end")),
  }
}

///|
pub impl ToJson for SymbolRange with fn to_json(self) {
  { "start": self.start.to_json(), "end": self.end.to_json() }
}

///|
pub impl FromJson for SymbolItem with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "SymbolItem")
  {
    name: @json.from_json(
      object.required_json("name"),
      path=path.add_key("name"),
    ),
    kind: match object.optional_json("kind") {
      None => None
      Some(value) => Some(@json.from_json(value, path=path.add_key("kind")))
    },
    container: match object.optional_json("container") {
      None => None
      Some(value) =>
        Some(@json.from_json(value, path=path.add_key("container")))
    },
    path: @json.from_json(
      object.required_json("path"),
      path=path.add_key("path"),
    ),
    range: @json.from_json(
      object.required_json("range"),
      path=path.add_key("range"),
    ),
  }
}

///|
pub impl ToJson for SymbolItem with fn to_json(self) {
  let fields : Map[String, Json] = Map([])
  fields["name"] = Json(self.name)
  if self.kind is Some(value) {
    fields["kind"] = Json(value)
  }
  if self.container is Some(value) {
    fields["container"] = Json(value)
  }
  fields["path"] = Json(self.path)
  fields["range"] = self.range.to_json()
  Json(fields)
}

///|
pub impl FromJson for WorkspaceSymbolsReply with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "WorkspaceSymbolsReply")
  {
    symbols: @json.from_json(
      object.required_json("symbols"),
      path=path.add_key("symbols"),
    ),
  }
}

///|
pub impl ToJson for WorkspaceSymbolsReply with fn to_json(self) {
  { "symbols": Json(self.symbols) }
}

///|
#derive(Debug, Eq)
pub(all) enum MoonIdeNavigationReply {
  NavigationLocations(MoonIdeLocationsReply)
  NavigationError(String)
}

///|
pub impl ToJson for MoonIdeNavigationReply with fn to_json(self) {
  match self {
    NavigationLocations(reply) =>
      { "kind": "locations", "locations": Json(reply.locations) }
    NavigationError(message) => { "kind": "error", "message": message }
  }
}

///|
pub impl FromJson for MoonIdeNavigationReply with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "Moon IDE navigation reply")
  match object.required_string("kind") {
    "locations" => NavigationLocations(FromJson::from_json(json, path))
    "error" => NavigationError(object.required_string("message"))
    _ =>
      raise JsonDecodeError(
        (path.add_key("kind"), "unknown navigation reply kind"),
      )
  }
}

///|
pub extend MoonIdeNavigationReply with Debug::{to_repr}

///|
pub extend MoonIdeNavigationReply with Eq::{equal, not_equal}

///|
pub extend MoonIdeNavigationReply with ToJson::{to_json}

///|
pub extend MoonIdeNavigationReply with FromJson::{from_json}
