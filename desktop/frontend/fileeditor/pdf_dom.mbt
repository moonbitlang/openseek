///|
// PDF.js reads text with "for await" even on WebKit versions that only
// expose getReader(). Install the missing iterator before indexing starts.
// language = javascript
extern "js" fn ensure_pdf_stream_iteration() -> Unit =
  #|() => {
  #|  const proto = ReadableStream.prototype;
  #|  if (proto[Symbol.asyncIterator]) return;
  #|  Object.defineProperty(proto, Symbol.asyncIterator, {
  #|    configurable: true, writable: true,
  #|    value: proto.values ?? async function* () {
  #|      const reader = this.getReader();
  #|      let done = false;
  #|      try {
  #|        while (!done) {
  #|          const chunk = await reader.read();
  #|          done = chunk.done;
  #|          if (!done) yield chunk.value;
  #|        }
  #|      } finally {
  #|        const cancel = !done && reader.cancel();
  #|        reader.releaseLock();
  #|        await cancel;
  #|      }
  #|    }
  #|  });
  #|}

///|
// Browser APIs missing from the current Rabbita DOM bindings.
// language = javascript
extern "js" fn pdf_surface(id : String) -> @js.Nullable[@dom.Element] =
  #|id => typeof document === "object" ? document.getElementById(id) : null

///|
// language = javascript
extern "js" fn pdf_focus(el : @dom.Element) -> Unit =
  #|el => el.focus({preventScroll:true})

///|
// language = javascript
extern "js" fn pdf_remove(el : @dom.Element) -> Unit =
  #|el => el.remove()

///|
// language = javascript
extern "js" fn pdf_value(el : @dom.Element) -> String =
  #|el => el.value

///|
// language = javascript
extern "js" fn pdf_selection(el : @dom.Element) -> FixedArray[Int32] =
  #|el => el.selectionDirection === "backward" ?
  #|  [el.selectionEnd, el.selectionStart] : [el.selectionStart, el.selectionEnd]

///|
// language = javascript
extern "js" fn pdf_select(
  el : @dom.Element,
  start : Int32,
  end : Int32,
  direction : String,
) -> Unit =
  #|(el,start,end,direction) => el.setSelectionRange(start,end,direction)

///|
// language = javascript
extern "js" fn pdf_word(
  text : String,
  offset : Int32,
) -> @js.Nullable[FixedArray[Int32]] =
  #|(text,offset) => {
  #|  const word = new Intl.Segmenter(undefined,{granularity:"word"}).segment(text).containing(offset);
  #|  return word ? [word.index, word.index + word.segment.length] : null;
  #|}

///|
// language = javascript
extern "js" fn pdf_click_count(event : @dom.MouseEvent) -> Int32 =
  #|ev => ev.detail

///|
// language = javascript
extern "js" fn pdf_key_code(event : @dom.KeyboardEvent) -> Int32 =
  #|ev => ev.keyCode

///|
fn pdf_child(
  parent : @dom.Element,
  tag : String,
  class_name : String,
) -> @dom.Element {
  let el = @dom.document().create_element(tag)
  el.set_attribute("class", class_name)
  parent.append_child(el.as_node())
  el
}

///|
fn PdfRect::position(self : PdfRect, el : @dom.Element) -> Unit {
  el.set_attribute(
    "style",
    "left:\{self.left}px;top:\{self.top}px;width:\{self.width}px;height:\{self.height}px",
  )
}
