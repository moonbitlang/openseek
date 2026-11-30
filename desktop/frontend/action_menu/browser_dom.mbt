// Missing Rabbita DOM bindings only. Menu policy and listener lifetimes live
// in MoonBit; these bindings do not own application state.

///|
#external
priv type BrowserSelection

///|
#external
priv type BrowserRange

///|
extern "js" fn browser_selection() -> @js.Nullable[BrowserSelection] =
  #| () => document.getSelection()

///|
extern "js" fn BrowserSelection::collapsed(self : BrowserSelection) -> Bool =
  #| selection => selection.isCollapsed

///|
extern "js" fn BrowserSelection::count(self : BrowserSelection) -> Int32 =
  #| selection => selection.rangeCount

///|
extern "js" fn BrowserSelection::text(self : BrowserSelection) -> String =
  #| selection => {
  #|   const range = selection.getRangeAt(0)
  #|   const list = range.commonAncestorContainer
  #|   if (!list.matches?.('.msg-content.markdown :is(ul, ol)')) return selection.toString()
  #|
  #|   // Native selection text has no list markers. Read just the selected
  #|   // parts of each item, keeping the numbering of the rendered list.
  #|   function read(node) {
  #|     if (!range.intersectsNode(node)) return ''
  #|     if (node.nodeType === Node.TEXT_NODE) {
  #|       const start = node === range.startContainer ? range.startOffset : 0
  #|       const end = node === range.endContainer ? range.endOffset : node.length
  #|       return node.data.slice(start, end)
  #|     }
  #|     if (node.nodeType !== Node.ELEMENT_NODE) return ''
  #|     if (node.matches('ol, ul')) {
  #|       const lines = []
  #|       for (const [index, item] of Array.from(node.children).entries()) {
  #|         const text = read(item).trimEnd()
  #|         if (!text.trim()) continue
  #|         const marker = node.tagName === 'OL' ? (node.start + index) + '. ' : '- '
  #|         lines.push(marker + text.replaceAll('\n', '\n' + ' '.repeat(marker.length)))
  #|       }
  #|       return lines.length ? '\n' + lines.join('\n') + '\n' : ''
  #|     }
  #|     if (node.tagName === 'BR') return '\n'
  #|     if (node.matches('input.task-marker')) return '[' + node.dataset.taskMarker + ']'
  #|     const text = Array.from(node.childNodes, read).join('')
  #|     return node.tagName === 'P' && text ? text + '\n\n' : text
  #|   }
  #|   return read(list).trim()
  #| }

///|
extern "js" fn BrowserSelection::range(
  self : BrowserSelection,
  index : Int32,
) -> BrowserRange =
  #| (selection, index) => selection.getRangeAt(index)

///|
extern "js" fn BrowserRange::bounds(self : BrowserRange) -> @dom.DOMRect =
  #| range => range.getBoundingClientRect()

///|
/// The element that contains the whole range.
extern "js" fn BrowserRange::container(
  self : BrowserRange,
) -> @js.Nullable[@dom.Element] =
  #| range => {
  #|   const node = range.commonAncestorContainer
  #|   return node.nodeType === Node.ELEMENT_NODE ? node : node.parentElement
  #| }

///|
/// Paint the current selection's range as the named CSS custom highlight, so
/// it stays visible after the native selection moves elsewhere.
extern "js" fn pin_selection_highlight(name : String) -> Unit =
  #| name => {
  #|   const selection = document.getSelection()
  #|   if (!globalThis.Highlight || !selection || selection.rangeCount === 0) {
  #|     return
  #|   }
  #|   CSS.highlights.set(name, new Highlight(selection.getRangeAt(0).cloneRange()))
  #| }

///|
extern "js" fn clear_selection_highlight(name : String) -> Unit =
  #| name => {
  #|   if (globalThis.Highlight) CSS.highlights.delete(name)
  #| }

///|
extern "js" fn viewport_width() -> Double =
  #| () => window.innerWidth

///|
extern "js" fn viewport_height() -> Double =
  #| () => window.innerHeight

///|
extern "js" fn anchor_href(anchor : @dom.Element) -> String =
  #| anchor => anchor.href

///|
extern "js" fn anchor_protocol(anchor : @dom.Element) -> String =
  #| anchor => anchor.protocol
