///|
let document_lifetime : @js_async.AbortController = @js_async.AbortController::new()

///|
// language = javascript
extern "js" fn aborted(controller : @js_async.AbortController) -> Bool =
  #|controller => controller.signal.aborted

///|
/// Recovery owns this document until the user reloads it.
pub fn is_showing() -> Bool {
  aborted(document_lifetime)
}

///|
// language = javascript
extern "js" fn on_crash(
  controller : @js_async.AbortController,
  unload : () -> Unit,
) -> () -> Unit =
  #|(controller, unload) => {
  #|  const signal = controller.signal;
  #|  signal.addEventListener('abort', unload, {once: true});
  #|  return () => {
  #|    signal.removeEventListener('abort', unload);
  #|    if (!signal.aborted) unload();
  #|  };
  #|}

///|
/// Unload a component's native commands when either its mount or the document
/// ends. Recovery can replace the app even when Rabbita can no longer render.
pub fn until_crash(
  key : String,
  payload : Error,
  load : @sub.SubLoader,
) -> @sub.Sub {
  @sub.custom_sub(key, Local, payload, (payload, scheduler) => {
    guard !is_showing() && load(payload, scheduler) is Some(running) else {
      return None
    }
    let stop = on_crash(document_lifetime, () => (running.unload)(scheduler))
    Some({
      unload: _ => stop(),
      update_tagger: next => if !is_showing() { (running.update_tagger)(next) },
    })
  })
}
