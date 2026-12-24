///|
test "session file paths follow their workspace, archive and fork while workspace files follow their checkout" {
  let project = @resource.of_path(@interop.Local, "/project").unwrap()
  let checkout = @resource.of_path(@interop.Local, "/project/.worktrees/topic").unwrap()
  let path = "scratch/artifact/page.html"
  assert_eq(
    @transcript.file_target(Some(project), Some(checkout), "one", false, path),
    Some((project, ".openseek/sessions/one/scratch/artifact/page.html")),
  )
  assert_eq(
    @transcript.file_target(Some(project), Some(checkout), "one", true, path),
    Some(
      (project, ".openseek/archived/sessions/one/scratch/artifact/page.html"),
    ),
  )
  assert_eq(
    @transcript.file_target(Some(project), Some(checkout), "fork", false, path),
    Some((project, ".openseek/sessions/fork/scratch/artifact/page.html")),
  )
  assert_eq(
    @transcript.file_target(
      Some(project),
      Some(checkout),
      "one",
      false,
      "reports/page.html",
    ),
    Some((checkout, "reports/page.html")),
  )
  assert_eq(
    @transcript.file_target(None, Some(checkout), "one", false, path),
    None,
  )
  assert_eq(
    @transcript.file_target(Some(project), None, "../other", false, path),
    None,
  )
  // Canonical flat session artifacts resolve to sessions/<id>/artifacts/<name>.
  let canonical = "artifact/dashboard-v1.html"
  assert_eq(
    @transcript.file_target(
      Some(project),
      Some(checkout),
      "one",
      false,
      canonical,
    ),
    Some((project, ".openseek/sessions/one/artifacts/dashboard-v1.html")),
  )
  assert_eq(
    @transcript.file_target(
      Some(project),
      Some(checkout),
      "one",
      true,
      canonical,
    ),
    Some(
      (project, ".openseek/archived/sessions/one/artifacts/dashboard-v1.html"),
    ),
  )
  // Non-flat paths under `artifact/` remain workspace checkout paths.
  assert_eq(
    @transcript.file_target(
      Some(project),
      Some(checkout),
      "one",
      false,
      "artifact/nested/page.html",
    ),
    Some((checkout, "artifact/nested/page.html")),
  )
  // Standalone (No Project) conversations store live and archived session
  // artifacts directly under their global conversation store root.
  guard @resource.of_path(@interop.Local, "/home/user/.openseek/conversation")
    is Some(standalone_store) else {
    fail("expected an absolute standalone store root")
  }
  guard @resource.of_path(
      @interop.Local,
      "/home/user/.openseek/conversation/workspaces/chat-1",
    )
    is Some(standalone_checkout) else {
    fail("expected an absolute standalone checkout root")
  }
  assert_eq(
    @transcript.file_target(
      None,
      Some(standalone_checkout),
      "chat-1",
      false,
      canonical,
      standalone_store~,
    ),
    Some((standalone_store, "sessions/chat-1/artifacts/dashboard-v1.html")),
  )
  assert_eq(
    @transcript.file_target(
      None,
      Some(standalone_checkout),
      "chat-1",
      true,
      canonical,
      standalone_store~,
    ),
    Some(
      (standalone_store, "archived/sessions/chat-1/artifacts/dashboard-v1.html"),
    ),
  )
  assert_eq(
    @transcript.file_target(
      None,
      Some(standalone_checkout),
      "chat-1",
      false,
      path,
      standalone_store~,
    ),
    Some((standalone_store, "sessions/chat-1/scratch/artifact/page.html")),
  )
  assert_eq(
    @transcript.file_target(
      None,
      Some(standalone_checkout),
      "chat-1",
      false,
      "artifact/nested/page.html",
      standalone_store~,
    ),
    Some((standalone_checkout, "artifact/nested/page.html")),
  )
}
