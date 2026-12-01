///|
/// A GitHub workspace operation failure.
pub suberror GithubError {
  InvalidRequest(String)
  InvalidResponse(String)
  Unavailable(String)
  Stale(String)
  GitFailed(String)
}

///|
pub impl Show for GithubError with fn output(self, logger) {
  match self {
    InvalidRequest(message)
    | InvalidResponse(message)
    | Unavailable(message)
    | Stale(message)
    | GitFailed(message) => logger.write_string(message)
  }
}

///|
pub extend GithubError with Show::{output, to_string}
