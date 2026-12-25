///|
/// PDF.js reads text with `for await`. Either the viewer or a chat excerpt
/// can be the first to need it on WebKit versions that only expose getReader().
// language = javascript
pub extern "js" fn ensure_pdf_stream_iteration() -> Unit =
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
