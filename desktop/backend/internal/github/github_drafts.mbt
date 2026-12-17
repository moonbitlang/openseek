///|
fn github_drafts_path(runtime_dir : String?, url : String) -> @pathx.Path raise {
  guard runtime_dir is Some(dir) else { raise DraftsUnavailable }
  let parts = url.split("/").collect()
  guard parts is ["https:", "", host, owner, repo, "pull", number] &&
    !host.is_empty() &&
    !owner.is_empty() &&
    !repo.is_empty() else {
    raise InvalidRequest("Select a GitHub pull request.")
  }
  guard @string.parse_int(number) > 0 else {
    raise InvalidRequest("Invalid pull request number.")
  }
  // Encoding makes the complete PR URL the identity without treating URL
  // segments as filesystem paths. Bound each component for long enterprise URLs.
  let encoded = @base64.encode(@utf8.encode(url), padding=false, url_safe=true)
  let mut path : @pathx.Path = dir
  path = path.join("github-comment-drafts")
  for offset = 0; offset < encoded.length(); offset = offset + 100 {
    path = path.join(
      encoded[offset:(offset + 100).min(encoded.length())].to_owned(),
    )
  }
  path.join("drafts.json")
}

///|
pub async fn read_drafts(
  runtime_dir : String?,
  key : @protocol.GithubDraftsKey,
) -> @protocol.GithubDrafts {
  let path = github_drafts_path(runtime_dir, key.url)
  guard @fsx.read_text_if_exists(path) is Some(text) else {
    return { url: key.url, drafts: [], }
  }
  let saved : @protocol.GithubDrafts = @json.from_json(@json.parse(text))
  guard saved.url == key.url else {
    raise InvalidRequest(
      "Local comment drafts belong to a different pull request.",
    )
  }
  saved
}

///|
pub async fn write_drafts(
  runtime_dir : String?,
  drafts : @protocol.GithubDrafts,
) -> @protocol.EmptyReply {
  let path = github_drafts_path(runtime_dir, drafts.url)
  if drafts.drafts.is_empty() {
    @fsx.remove_if_exists(path)
    return Acknowledged
  }
  let parent = path.dirname()
  @fsx.ensure_dir(parent)
  let unique = @fs.tmpdir(prefix="github-drafts-")
  defer @fs.remove(unique)
  let unique_path : @pathx.Path = unique
  let temp = parent.join(unique_path.basename().to_owned())
  defer @async.protect_from_cancel(() => @fsx.remove_if_exists(temp))
  @fs.write_text(
    temp.to_string(),
    drafts.to_json().stringify(),
    create_mode=CreateOrTruncate,
  )
  @fs.rename(temp.to_string(), path.to_string(), replace=true)
  Acknowledged
}

///|
async test "native draft storage reports corruption and I/O failures instead of an empty draft" {
  let dir = @fs.tmpdir(prefix="openseek-github-drafts-")
  defer @fs.remove(dir, recursive=true)
  let url = "https://github.example/owner/repo/pull/42"
  let path = github_drafts_path(Some(dir), url)
  @fsx.ensure_dir(path.dirname())
  @fs.write_text(path.to_string(), "{broken")
  try read_drafts(Some(dir), { url, }) catch {
    _ => ()
  } noraise {
    _ => fail("corrupt drafts must not become an empty list")
  }
  @fsx.remove_if_exists(path)
  @fs.mkdir(path.to_string())
  try read_drafts(Some(dir), { url, }) catch {
    _ => ()
  } noraise {
    _ => fail("filesystem errors must reach the composer")
  }
  try write_drafts(None, { url, drafts: [], }) catch {
    _ => ()
  } noraise {
    _ => fail("unavailable storage must not acknowledge a save")
  }
}
