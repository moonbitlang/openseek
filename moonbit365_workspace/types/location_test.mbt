///|
test "project identity survives renames and distinguishes duplicate names" {
  let first : @types.Project = { id: ProjectId("a"), name: "demo", }
  let second : @types.Project = { id: ProjectId("b"), name: "demo", }
  let renamed = { ..first, name: "renamed", }
  let main = @types.Location::Project(first.id)
  assert_eq(main.project_id(), Some(renamed.id))
  assert_not_eq(main, Project(second.id))
  assert_eq(@types.Location::Standalone.project_id(), None)
}

///|
test "worktree names are scoped to the owning project" {
  let project = @types.ProjectId("/projects/a")
  let tree = @types.WorktreeId("fix")
  let checkout = @types.Location::Worktree(project, tree)
  assert_eq(checkout.project_id(), Some(project))
  assert_not_eq(checkout, Project(project))
  assert_not_eq(checkout, Worktree(ProjectId("/projects/b"), tree))
}
