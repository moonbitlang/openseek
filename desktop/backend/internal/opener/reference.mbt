// Resolution of file references. Viewer-sized text opens in the editor;
// Office documents and PDFs open in the file panel; raster images open in the
// browser. Other existing paths go to the system application.
// A trailing `:line[:column]` or `#Lline` never overrides a real filename.

///|
/// One literal path surfaced by the agent and clicked by the user.
priv struct Reference(String)

///|
/// Where the host should send a located transcript file reference.
priv enum Resolution {
  // UTF-8 text within the viewer's size limit.
  // Position is absent for an ordinary path and a real filename with a suffix.
  EditorPath(path~ : String, line~ : Int32?, column~ : Int32?)
  // A supported raster image, identified by its header independently
  // of the text viewer size limit.
  BrowserPath(String)
  // An existing directory, other binary file, or text too large for the viewer.
  SystemPath(String)
}

///|
priv struct EditorCandidate {
  path : String
  line : Int32
  column : Int32?
}

///|
/// One existing literal or suffix-free path and its optional editor position.
priv struct ExistingPath {
  path : String
  line : Int32?
  column : Int32?
}

///|
/// Result of locating a transcript reference on disk without opening or reading
/// file contents.
priv enum LocatedReference {
  Found(ExistingPath)
  Missing(String)
}

///|
const WindowsErrorInvalidName : Int32 = 123

///|
/// Locate the referenced path on disk without reading its contents.
/// A real path (including an NTFS stream) wins before trying a position suffix.
async fn Reference::locate(self : Reference) -> LocatedReference {
  let invalid_literal = try @fs.exists(self.0) catch {
    // Windows can reject a colon position as invalid stream syntax, not missing.
    @os_error.OsError(_, raw_code=WindowsErrorInvalidName, ..) as error if @async.platform
      is Windows => Some(error)
    error => raise error
  } noraise {
    true => return Found({ path: self.0, line: None, column: None, })
    false => None
  }
  guard self.editor_candidate() is Some(candidate) else {
    if invalid_literal is Some(error) {
      raise error
    }
    return Missing(self.0)
  }
  guard @fs.exists(candidate.path) else { return Missing(candidate.path) }
  Found({
    path: candidate.path,
    line: Some(candidate.line),
    column: candidate.column,
  })
}

///|
/// Apply the built-in viewer's actual content contract. Reading is bounded by
/// the same size limit as the viewer; the shared file-kind policy keeps this
/// routing decision identical to the host's eventual file reply.
async fn ExistingPath::resolve(self : ExistingPath) -> Resolution {
  guard @fs.kind(self.path) is Regular else { return SystemPath(self.path) }
  let source = @fs.open(self.path, mode=ReadOnly)
  defer source.close()
  let office = is_office_path(self.path)
  let size = source.size()
  if !office {
    // Twelve bytes cover every supported raster signature, including WebP.
    let header_size = if size < 12 { size.to_int() } else { 12 }
    let header = source.at(0).read_exactly(header_size)
    match @filekind.classify(header) {
      Pdf => {
        guard size <= @files.MaxOfficeFileBytes.to_int64() else {
          return SystemPath(self.path)
        }
        return EditorPath(path=self.path, line=self.line, column=self.column)
      }
      Image(_) => return BrowserPath(self.path)
      _ => ()
    }
  }
  let size_limit = if office {
    @files.MaxOfficeFileBytes
  } else {
    @files.MaxEditorFileBytes
  }
  guard size <= size_limit.to_int64() else { return SystemPath(self.path) }
  if office {
    return EditorPath(path=self.path, line=self.line, column=self.column)
  }
  let data = source.read_all()
  match @filekind.classify(data) {
    Utf8Text(_) =>
      EditorPath(path=self.path, line=self.line, column=self.column)
    Pdf => EditorPath(path=self.path, line=self.line, column=self.column)
    Image(_) => BrowserPath(self.path)
    UnknownBinary => SystemPath(self.path)
  }
}

///|
/// Document extensions route to the file panel. Its Office reader or PDF.js
/// validates the original bytes before showing the document.
fn is_office_path(path : String) -> Bool {
  let lower = path.to_lower()
  lower.has_suffix(".docx") ||
  lower.has_suffix(".xlsx") ||
  lower.has_suffix(".pptx") ||
  lower.has_suffix(".pdf")
}

///|
/// Parse conventional editor-position suffixes. A Markdown destination may use
/// GitHub's `#Lline`; colon positions are parsed from right to left, and the
/// second numeric component is a column only when the preceding component is
/// also a positive integer. This keeps a Windows drive colon and ordinary
/// colons in the path.
fn Reference::editor_candidate(self : Reference) -> EditorCandidate? {
  if self.0.rev_split_once("#L") is Some((path, line_text)) {
    let line = @string.parse_int(line_text, radix=10) catch { _ => 0 }
    if line > 0 && !path.is_empty() {
      return Some({ path: path.to_owned(), line, column: None, })
    }
  }
  guard self.0.rev_split_once(":") is Some((before_last, last_text)) else {
    return None
  }
  let last = @string.parse_int(last_text, radix=10) catch { _ => 0 }
  guard last > 0 && !before_last.is_empty() else { return None }
  if before_last.rev_split_once(":") is Some((path, line_text)) {
    let line = @string.parse_int(line_text, radix=10) catch { _ => 0 }
    if line > 0 && !path.is_empty() {
      return Some({ path: path.to_owned(), line, column: Some(last), })
    }
  }
  Some({ path: before_last.to_owned(), line: last, column: None, })
}
