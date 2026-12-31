///|
#derive(Eq)
pub(all) enum Failure {
  Unauthorized
  Busy
  WorktreeCreationFailed
  WorktreeUnavailable
  Http(Int32)
  Unreachable
  Malformed
  ExportUnavailable
  SignInFailed(String)
  RemoteMessage(String)
  InvalidImage
}

///|
pub(all) suberror RequestError {
  RequestError(Failure)
}
