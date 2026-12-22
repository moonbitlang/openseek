///|
// Browser APIs missing from the current Rabbita DOM bindings.
extern "js" fn pdf_surface(id : String) -> @js.Nullable[@dom.Element] =
  #|id => typeof document === "object" ? document.getElementById(id) : null

///|
extern "js" fn pdf_focus(el : @dom.Element) -> Unit =
  #|el => el.focus({preventScroll:true})

///|
extern "js" fn pdf_remove(el : @dom.Element) -> Unit =
  #|el => el.remove()

///|
extern "js" fn pdf_value(el : @dom.Element) -> String =
  #|el => el.value

///|
extern "js" fn pdf_selection(el : @dom.Element) -> FixedArray[Int32] =
  #|el => el.selectionDirection === "backward" ?
  #|  [el.selectionEnd, el.selectionStart] : [el.selectionStart, el.selectionEnd]

///|
extern "js" fn pdf_select(
  el : @dom.Element,
  start : Int32,
  end : Int32,
  direction : String,
) -> Unit =
  #|(el,start,end,direction) => el.setSelectionRange(start,end,direction)

///|
extern "js" fn pdf_insert(el : @dom.Element, text : String) -> Unit =
  #|(el,text) => el.setRangeText(text,el.selectionStart,el.selectionEnd,"end")

///|
extern "js" fn pdf_clipboard_text(event : @dom.Event) -> String =
  #|ev => ev.clipboardData.getData("text/plain").replace(/[\r\n]+/g," ")

///|
extern "js" fn pdf_word(
  text : String,
  offset : Int32,
) -> @js.Nullable[FixedArray[Int32]] =
  #|(text,offset) => {
  #|  const word = new Intl.Segmenter(undefined,{granularity:"word"}).segment(text).containing(offset);
  #|  return word ? [word.index, word.index + word.segment.length] : null;
  #|}

///|
extern "js" fn pdf_click_count(event : @dom.MouseEvent) -> Int32 =
  #|ev => ev.detail

///|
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
