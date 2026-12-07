///|
#derive(Eq)
pub(all) enum Failure {
  Unauthorized
  Busy
  Http(Int32)
  Unreachable
  Malformed
  ExportUnavailable
  ServiceNotConfigured
  SignInFailed(String)
  RemoteMessage(String)
  InvalidImage
}

///|
pub(all) suberror RequestError {
  RequestError(Failure)
}
