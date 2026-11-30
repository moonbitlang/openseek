///|
/// A local draft storage failure.
pub suberror GithubError {
  InvalidRequest(String)
  DraftsUnavailable
}

///|
pub impl Show for GithubError with fn output(self, logger) {
  match self {
    InvalidRequest(message) => logger.write_string(message)
    DraftsUnavailable =>
      logger.write_string("Local comment draft storage is unavailable.")
  }
}

///|
pub extend GithubError with Show::{output, to_string}
