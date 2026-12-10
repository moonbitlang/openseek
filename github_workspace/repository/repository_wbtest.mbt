///|
async test "unconnected browsing, invalid names and organization authorization" {
  let page = list(page=1, client_id="test-app")
  assert_false(page.connected)
  assert_eq(
    page.authorize_url,
    "https://github.com/settings/connections/applications/test-app",
  )
  assert_true(page.repos.is_empty() && !page.has_more)
  assert_eq(repository_path("octo/hello.world"), "octo/hello.world")
  assert_eq(repository_path("octo/demo#1"), "octo/demo%231")
  assert_true(
    (Some(repository_path("octo/..")) catch {
      InvalidSelection => None
      error => raise error
    })
    is None,
  )
  assert_eq(
    sso_link("required; url=https://github.com/orgs/octo/sso"),
    Some("https://github.com/orgs/octo/sso"),
  )
  assert_eq(sso_link("required; url=https://other.example"), None)
}

///|
async test "clone preserves branch history and rejects a tag-only selection" {
  let source = @fs.tmpdir(prefix="openseek-import-source-")
  defer @fs.remove(source, recursive=true)
  async fn git(args : Array[String]) -> Unit {
    @process.run(
      "git",
      [
        "-c", "user.name=Fixture", "-c", "user.email=fixture@example.org", "-c",
        "commit.gpgsign=false",
      ] +
      args,
      cwd=source,
      stdin=Empty,
      stdout=Discard,
      stderr=Collect,
    )
    |> ignore
  }
  git(["init", "-b", "main"])
  @fs.write_text(source + "/file", "old", create_mode=CreateOrTruncate)
  git(["add", "file"])
  git(["commit", "-m", "first"])
  git(["checkout", "-b", "feature/topic"])
  @fs.write_text(source + "/file", "new", create_mode=CreateOrTruncate)
  git(["commit", "-am", "second"])
  git(["tag", "v1"])
  let dir = @fs.tmpdir(prefix="openseek-import-destination-")
  defer @fs.remove(dir, recursive=true)
  for invalid in ["topic@{1}", "-main", "topic\u0000suffix"] {
    try checkout(dir, source, invalid, None) catch {
      InvalidSelection => ()
      error => raise error
    } noraise {
      _ => fail("expected an invalid branch selection")
    }
  }
  assert_true(checkout(dir, source, "feature/topic", None))
  let previous = @process.run(
    "git",
    ["show", "HEAD^:file"],
    cwd=dir,
    stdin=Empty,
    stdout=Collect,
  )
  assert_eq(previous.stdout_text(), "old")
  assert_eq(@fs.read_text(dir + "/file"), "new")
  let tagged = @fs.tmpdir(prefix="openseek-import-tag-")
  defer @fs.remove(tagged, recursive=true)
  try checkout(tagged, source, "v1", None) catch {
    NotFound => ()
    error => raise error
  } noraise {
    _ => fail("a tag cannot be imported as a branch")
  }
}

///|
test "branch selection offers SSO while clone errors keep their text body" {
  let url = "https://github.com/orgs/octo/sso"
  let error = AccessDenied(Some(url))
  assert_eq(http_error(error, sso_link=true), (403, { "sso_url": Json(url) }))
  assert_eq(
    http_error(error),
    (403, "GitHub authorization or API access is required"),
  )
}

///|
async test "a rejected GitHub credential returns the disconnected picker on either page" {
  for page in [1, 2] {
    let result = repository_page(page, "test-app", _ => raise RejectedCredential)
    assert_false(result.connected)
    assert_eq(result.repos.length(), 0)
    assert_eq(
      result.authorize_url,
      "https://github.com/settings/connections/applications/test-app",
    )
  }
}
