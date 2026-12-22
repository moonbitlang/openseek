///|
/// Events contain plain data only. Browser File handles never enter a model.
pub(all) enum Event {
  Reading
  DocumentsReady(Array[Document])
  // Picking does not read bytes; cancellation must not settle a browser read.
  NativePicked(Result[String?, Failure])
  Failed(Failure)
}

///|
/// A browser-selected attachment is plain data. Only a local host may use its
/// native path; a remote host always receives the selected bytes.
#derive(Debug, Eq)
pub(all) struct Document {
  name : String
  data_base64 : String
  native_path : String?
}

///|
// language = javascript
extern "js" fn BrowserFile::native_path(
  self : BrowserFile,
) -> @js.Nullable[String] =
  #| file => {
  #|   if (typeof file.path !== "string" || file.path.length === 0) return null;
  #|   if (/^[a-zA-Z]:[\\/]/.test(file.path)) {
  #|     return "/" + file.path[0].toLowerCase() + file.path.slice(1).replaceAll("\\", "/");
  #|   }
  #|   return file.path;
  #| }

///|
#external
pub type BrowserFile

///|
priv struct Selection(FixedArray[BrowserFile])

///|
pub const MaxDocumentBytes : Int32 = 20 * 1024 * 1024

///|
pub fn picker_accept() -> String {
  "*/*"
}

///|
fn BrowserFile::name(self : BrowserFile) -> String {
  @js.Value::cast_from(self).get_with_string("name")
}

///|
fn BrowserFile::attachment_name(self : BrowserFile) -> String {
  let name = self.name()
  if !name.is_blank() {
    return name
  }
  match self.blob().get_type() {
    "image/png" => "image.png"
    "image/jpeg" => "image.jpg"
    "image/webp" => "image.webp"
    "image/gif" => "image.gif"
    _ => "attachment"
  }
}

///|
fn BrowserFile::blob(self : BrowserFile) -> @dom.Blob {
  @js.Value::cast_from(self).cast()
}

///|
/// Listen to ordinary Event: Rabbita's view-level on_change expects InputEvent.
fn Selection::pick(on_files : (FixedArray[BrowserFile]) -> Unit) -> Unit {
  let input = @dom.document().create_element("input")
  input.set_attribute("type", "file")
  input.set_attribute("multiple", "")
  input.set_attribute("hidden", "")
  input.add_event_listener_with_options(
    "change",
    _ => {
      let files = browser_files(@js.Value::cast_from(input))
      remove_file_input(input)
      on_files(files)
    },
    once=true,
  )
  input.add_event_listener_with_options(
    "cancel",
    _ => remove_file_input(input),
    once=true,
  )
  if @dom.document().get_body() is Some(body) {
    body.append_child(input.as_node())
  }
  if input.to_html_element() is Some(element) {
    element.click()
  }
}

///|
/// Snapshot files and prevent default synchronously, before dispatching a command.
fn Selection::pasted(event : @dom.ClipboardEvent) -> FixedArray[BrowserFile] {
  let data : @js.Nullable[@js.Value] = @js.Value::cast_from(event).get_with_string(
    "clipboardData",
  )
  let files = match data.to_option() {
    Some(data) => browser_files(data)
    None => []
  }
  if files.length() > 0 {
    event.prevent_default()
  }
  files
}

///|
/// Snapshot files and prevent default synchronously, before dispatching a command.
fn Selection::dropped(event : @dom.DragEvent) -> FixedArray[BrowserFile] {
  let data : @js.Nullable[@js.Value] = @js.Value::cast_from(event).get_with_string(
    "dataTransfer",
  )
  let files = match data.to_option() {
    Some(data) => browser_files(data)
    None => []
  }
  if files.length() > 0 {
    event.prevent_default()
  }
  files
}

///|
fn Selection::dragged(event : @dom.DragEvent) -> Unit {
  let data : @js.Nullable[@js.Value] = @js.Value::cast_from(event).get_with_string(
    "dataTransfer",
  )
  guard data.to_option() is Some(data) else { return }
  let types : @js.Nullable[@js.Value] = data.get_with_string("types")
  guard types.to_option() is Some(types) else { return }
  let array : @js.Value = @js.globalThis.get_with_string("Array")
  let types : FixedArray[String] = array.apply_with_string("from", [types])
  if types.iter().any(t => t == "Files") {
    event.prevent_default()
    data.set_with_string("dropEffect", "copy")
  }
}

///|
/// Open only when this command executes in response to the user's click.
pub fn pick(emit : @cmd.Emit[Event]) -> @cmd.Cmd {
  @cmd.custom_cmd(scheduler => {
    Selection::pick(files => scheduler.add(Selection(files).read(emit)))
  })
}

///|
/// Event adapters are called only inside DOM callbacks, never by update/view.
/// Capturing files is synchronous; byte reads and result delivery are commands.
pub fn pasted(event : @dom.ClipboardEvent, emit : @cmd.Emit[Event]) -> @cmd.Cmd {
  Selection(Selection::pasted(event)).read(emit)
}

///|
pub fn dropped(event : @dom.DragEvent, emit : @cmd.Emit[Event]) -> @cmd.Cmd {
  Selection(Selection::dropped(event)).read(emit)
}

///|
pub fn dragged(event : @dom.DragEvent) -> @cmd.Cmd {
  Selection::dragged(event)
  @cmd.none
}

///|
/// Read one selection from a native picker using the same size and
/// all-or-nothing batch validation as a browser paste or drop.
pub fn read_files(
  files : FixedArray[BrowserFile],
  emit : @cmd.Emit[Event],
) -> @cmd.Cmd {
  Selection(files).read(emit)
}

///|
/// Bound allocations before reading. A failed batch adds no partial selection;
/// previously attached files remain editable and can still be submitted.
fn Selection::read(self : Selection, emit : @cmd.Emit[Event]) -> @cmd.Cmd {
  if self.0.is_empty() {
    return @cmd.none
  }
  @cmd.custom_cmd(scheduler => {
    scheduler.add(emit(Reading))
    @js.Promise::from_async(() => {
      let result = self.load() catch {
        error => {
          scheduler.add(emit(Failed(ReadAttachmentsFailed("\{error}"))))
          return
        }
      }
      scheduler.add(emit(result))
    })
    |> ignore
  })
}

///|
async fn Selection::load(self : Selection) -> Event {
  for file in self.0 {
    let blob = file.blob()
    if blob.get_size() == 0 || blob.get_size() > MaxDocumentBytes {
      return Failed(InvalidDocumentSize(file.attachment_name()))
    }
  }
  let documents : Array[Document] = []
  for file in self.0 {
    let bytes = file.blob().bytes()
    documents.push({
      name: file.attachment_name(),
      data_base64: @base64.encode(bytes),
      native_path: file.native_path().to_option(),
    })
  }
  DocumentsReady(documents)
}

///|
fn browser_files(source : @js.Value) -> FixedArray[BrowserFile] {
  let files : @js.Nullable[@js.Value] = source.get_with_string("files")
  guard files.to_option() is Some(files) else { return [] }
  let array : @js.Value = @js.globalThis.get_with_string("Array")
  array.apply_with_string("from", [files])
}

///|
fn remove_file_input(input : @dom.Element) -> Unit {
  let _ : Unit = @js.Value::cast_from(input).apply_with_string(
    "remove",
    ([] : FixedArray[@js.Value]),
  )
}
