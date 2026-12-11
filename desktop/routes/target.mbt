///|
/// Addressable surfaces. `ChatDraft` names a workspace path on its device, so
/// each workspace holds one reloadable draft route; `CloudDraft` remains
/// page-local. No content lives here.
#derive(Eq)
pub(all) enum Target {
  Chat
  ChatNew
  Session(String)
  ChatDraft(String)
  Cloud
  // URL parsing leaves the account unresolved until authentication completes.
  CloudSession(account~ : String?, session~ : String)
  // A page-local composer entry; its ID is never a Cloud session ID.
  CloudDraft(account~ : String?, id~ : String)
}

///|
/// Cloud destinations belong to the signed-in account, not to a device.
pub fn Target::is_cloud(self : Target) -> Bool {
  self is (Cloud | CloudSession(..) | CloudDraft(..))
}

///|
#derive(Eq)
pub(all) struct Location {
  device : String?
  target : Target
}
