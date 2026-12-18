// A worktree several conversations are bound to. Private access is needed to
// write a multi-member registry row directly: these rules hold for any row
// the registry can carry, however its members came to be bound.

///|
/// Rebind the row `name` to exactly `sessions`.
#cfg(not(platform="windows"))
async fn bind_shared_fixture(
  repo : @pathx.Absolute,
  name : String,
  sessions : Array[String],
) -> Unit {
  let entries = fixture_rows(repo).map(entry => {
    if entry.name == name {
      { ..entry, sessions, }
    } else {
      entry
    }
  })
  write_fixture(repo, Json(entries))
}

///|
/// The live durable record a started conversation leaves in the project's
/// store, which is what the registry reads as "still working here".
#cfg(not(platform="windows"))
fn shared_fixture_record(
  repo : @pathx.Absolute,
  session : String,
) -> @pathx.Absolute {
  @workspaces.store_root(repo).join("sessions").join(session)
}

///|
#cfg(not(platform="windows"))
async test "a shared checkout goes only with the last conversation holding it" {
  with_recovery_fixture((repo, host) => {
    let first = WorktreeOwner::openseek("first")
    let second = WorktreeOwner::openseek("second")
    let created = create(host, repo, first, _ => ())
    let checkout = worktree_dir(repo, created.name)
    bind_shared_fixture(repo, created.name, ["first", "second"])
    @fsx.ensure_dir(shared_fixture_record(repo, "first").to_path())
    @fsx.ensure_dir(shared_fixture_record(repo, "second").to_path())
    @fsx.write_text(checkout.join("draft.txt").to_path(), "uncommitted")
    // The other conversation still works here, so nothing is at risk: no
    // dirty refusal, no deletion, and no broadcast of an unchanged registry.
    let published : Array[@protocol.WorktreeInfo] = []
    assert_eq(
      first.archive_checkout(host, false, on_committed=(_, infos) => {
        published.append(infos)
      }),
      None,
    )
    assert_true(@fsx.is_dir(checkout.to_path()))
    assert_eq(published.length(), 0)
    assert_eq(
      tree_dir(repo, "first").map(dir => dir.to_string()),
      Some(checkout.to_string()),
    )
    // The archived conversation's record has left the live store, which
    // makes the remaining one the last holder: its archive is the one that
    // must confirm discarding the uncommitted work.
    @fs.remove(shared_fixture_record(repo, "first").to_string(), recursive=true)
    guard second.archive_checkout(host, false) is Some(refusal) else {
      fail("the last holder must confirm discarding uncommitted changes")
    }
    assert_eq(refusal.worktree, created.name)
    assert_true(@fsx.is_dir(checkout.to_path()))
    assert_eq(second.archive_checkout(host, true), None)
    assert_false(@fsx.exists(checkout.to_path()))
    // Both placements survive, so either conversation can rebuild it later.
    guard fixture_rows(repo) is [row] else {
      fail("the shared placement must survive archive")
    }
    assert_eq(row.sessions, ["first", "second"])
  })
}

///|
#cfg(not(platform="windows"))
async test "a record with a member's id in another project holds nothing" {
  with_recovery_fixture((repo, host) => {
    let first = WorktreeOwner::openseek("first")
    let created = create(host, repo, first, _ => ())
    let checkout = worktree_dir(repo, created.name)
    bind_shared_fixture(repo, created.name, ["first", "second"])
    @fsx.ensure_dir(shared_fixture_record(repo, "first").to_path())
    // `second` was archived here. Another attached project has a live
    // conversation that happens to carry the same id.
    let elsewhere = repo.join("../elsewhere").normalize()
    @fsx.ensure_dir(shared_fixture_record(elsewhere, "second").to_path())
    ignore(host.workspaces.add(elsewhere.to_string(), _ => ()))
    assert_true(
      @session_store.workspace_of("second", workspaces=host.workspaces)
      is Some(_),
    )
    assert_eq(first.archive_checkout(host, false), None)
    assert_false(@fsx.exists(checkout.to_path()))
  })
}

///|
#cfg(not(platform="windows"))
async test "a sibling record that cannot be read refuses the archive" {
  with_recovery_fixture((repo, host) => {
    let first = WorktreeOwner::openseek("first")
    let created = create(host, repo, first, _ => ())
    let checkout = worktree_dir(repo, created.name)
    // A name too long for the filesystem fails the stat with something
    // other than "no such file": whether that conversation left is unknown.
    let unreadable = String::make(300, 'x')
    bind_shared_fixture(repo, created.name, ["first", unreadable])
    @fsx.ensure_dir(shared_fixture_record(repo, "first").to_path())
    let refused = try {
      ignore(first.archive_checkout(host, true))
      false
    } catch {
      @core.WorktreeError(_) => true
      error => raise error
    }
    assert_true(refused)
    assert_true(@fsx.is_dir(checkout.to_path()))
  })
}

///|
/// Another host adding a fork to the worktree holds the registry's file lock
/// from the member's binding until its record exists. The lock belongs to
/// the open file description, so holding it here stands in for that host.
#cfg(not(platform="windows"))
async test "an archive waits for another host's fork into the same worktree" {
  with_recovery_fixture((repo, host) => {
    let first = WorktreeOwner::openseek("first")
    let created = create(host, repo, first, _ => ())
    let checkout = worktree_dir(repo, created.name)
    @fsx.ensure_dir(shared_fixture_record(repo, "first").to_path())
    let theirs = lock_worktrees_file(repo)
    bind_shared_fixture(repo, created.name, ["first", "fork"])
    @async.with_task_group(group => {
      group.spawn_bg(() => assert_eq(first.archive_checkout(host, true), None))
      // Long enough for the archive to reach the lock and block on it.
      @async.sleep(100)
      assert_true(@fsx.is_dir(checkout.to_path()))
      // The other host's engine writes the fork's record, then it lets go.
      @fsx.ensure_dir(shared_fixture_record(repo, "fork").to_path())
      theirs.release()
    })
    // The archive decided after the fork existed, so the fork holds it.
    assert_true(@fsx.is_dir(checkout.to_path()))
  })
}

///|
#cfg(not(platform="windows"))
async test "a worktree whose checkout is gone takes no new member" {
  with_recovery_fixture((repo, host) => {
    let created = create(host, repo, WorktreeOwner::openseek("first"), _ => ())
    @fs.remove(worktree_dir(repo, created.name).to_string(), recursive=true)
    // Nothing is created for a directory that is not there, and nothing is
    // bound to it.
    let mut asked = false
    let refused = try {
      add_session_to_worktree(
        repo,
        session="fork",
        worktree_of="first",
        _ => asked = true,
        record_exists=() => false,
        _ => (),
      )
      false
    } catch {
      @core.WorktreeError(_) => true
      error => raise error
    }
    assert_true(refused)
    assert_false(asked)
    guard fixture_rows(repo) is [row] else {
      fail("the worktree row must survive a refused fork")
    }
    assert_eq(row.sessions, ["first"])
  })
}

///|
#cfg(not(platform="windows"))
async test "a bound conversation holds a checkout only once it starts" {
  with_recovery_fixture((repo, host) => {
    let first = WorktreeOwner::openseek("first")
    let created = create(host, repo, first, _ => ())
    let checkout = worktree_dir(repo, created.name)
    bind_shared_fixture(repo, created.name, ["first", "unstarted"])
    @fsx.ensure_dir(shared_fixture_record(repo, "first").to_path())
    // A slot in the running pump is a start in flight: its record is about
    // to exist, and its engine's cwd is this directory.
    let starting = test_host(host.workspaces, live=["unstarted"])
    assert_eq(first.archive_checkout(starting, false), None)
    assert_true(@fsx.is_dir(checkout.to_path()))
    // Bound but neither started nor starting, it pins nothing.
    assert_eq(first.archive_checkout(host, false), None)
    assert_false(@fsx.exists(checkout.to_path()))
  })
}

///|
#cfg(not(platform="windows"))
async test "deleting one member's placement keeps the row for the others" {
  with_recovery_fixture((repo, host) => {
    let shared = create(host, repo, WorktreeOwner::openseek("first"), _ => ())
    let sibling = create(host, repo, WorktreeOwner::openseek("other"), _ => ())
    bind_shared_fixture(repo, shared.name, ["first", "second"])
    guard drop_placements(repo, ["first"]) is Some([kept, other]) else {
      fail("a row with a remaining member must stay")
    }
    assert_eq(kept.name, shared.name)
    assert_eq(kept.sessions, ["second"])
    assert_eq(other.name, sibling.name)
    // Nothing left to drop is reported as no registry change at all.
    assert_true(drop_placements(repo, ["first"]) is None)
    // The row goes with its last member; unrelated rows are untouched.
    guard drop_placements(repo, ["second"]) is Some([remaining]) else {
      fail("the row must go with its last member")
    }
    assert_eq(remaining.name, sibling.name)
    assert_eq(remaining.sessions, ["other"])
  })
}

///|
#cfg(not(platform="windows"))
async test "removing a shared worktree drains every bound conversation" {
  with_recovery_fixture((repo, host) => {
    let created = create(host, repo, WorktreeOwner::openseek("first"), _ => ())
    bind_shared_fixture(repo, created.name, ["first", "second"])
    let drained : Array[String] = []
    ignore(
      remove(test_host(host.workspaces, drained~), repo, created.name, false, _ => {
        ()
      }),
    )
    assert_eq(drained, ["first", "second"])
    assert_false(@fsx.exists(worktree_dir(repo, created.name).to_path()))
    assert_eq(fixture_rows(repo).length(), 0)
  })
}

///|
#cfg(not(platform="windows"))
async test "forced removal preserves a checkout when another session joins during drain" {
  with_recovery_fixture((repo, host) => {
    let created = create(host, repo, WorktreeOwner::openseek("first"), _ => ())
    let checkout = run_dir(repo, "first")
    let draft = checkout.join("draft.txt").to_path()
    let removing : WorktreeHost = {
      ..host,
      drain_sessions: ids => {
        assert_eq(ids, ["first"])
        // Another host can commit a placement while the old engines close.
        add_session_to_worktree(
          repo,
          session="late",
          worktree_of="first",
          dir => {
            assert_eq(dir, checkout)
            @fsx.ensure_dir(shared_fixture_record(repo, "late").to_path())
            @fsx.write_text(draft, "keep")
          },
          record_exists=() => true,
          _ => (),
        )
      },
    }
    let mut published = false
    try {
      ignore(remove(removing, repo, created.name, true, _ => published = true))
      fail("removed the new member's checkout")
    } catch {
      @core.WorktreeError(message) => assert_true(message.contains("changed"))
      error => raise error
    }
    assert_false(published)
    assert_eq(@fsx.read_text(draft), "keep")
    assert_eq(run_dir(repo, "late"), checkout)
    let drained : Array[String] = []
    ignore(
      remove(test_host(host.workspaces, drained~), repo, created.name, true, _ => {
        ()
      }),
    )
    assert_eq(drained, ["first", "late"])
    assert_false(@fsx.exists(checkout.to_path()))
  })
}

///|
#cfg(not(platform="windows"))
async test "removal preserves a replacement with the same name and sessions" {
  with_recovery_fixture((repo, host) => {
    let owner = WorktreeOwner::openseek("first")
    let created = create(host, repo, owner, _ => ())
    let removing : WorktreeHost = {
      ..host,
      drain_sessions: _ => {
        let other = test_host(host.workspaces)
        ignore(remove(other, repo, created.name, false, _ => ()))
        ignore(create(other, repo, owner, _ => (), name=created.name))
      },
    }
    let error = remove_refusal(removing, repo, created.name, false)
    assert_true(error.contains("changed"))
    assert_eq(run_dir(repo, "first"), worktree_dir(repo, created.name))
  })
}

///|
#cfg(not(platform="windows"))
async test "a fork is bound to its original's worktree around its record's creation" {
  with_recovery_fixture((repo, host) => {
    let created = create(host, repo, WorktreeOwner::openseek("first"), _ => ())
    let published : Array[Array[@protocol.WorktreeInfo]] = []
    // The binding is already committed when the record is created, so an
    // archive of the original never sees a fork that is bound nowhere.
    let bound_at_creation : Array[String] = []
    add_session_to_worktree(
      repo,
      session="fork",
      worktree_of="first",
      dir => {
        // The record is created for the checkout the registry names now.
        assert_eq(dir.to_string(), worktree_dir(repo, created.name).to_string())
        guard fixture_rows(repo) is [row] else {
          fail("the worktree row must still be registered")
        }
        bound_at_creation.append(row.sessions)
      },
      record_exists=() => true,
      rows => published.push(rows),
    )
    assert_eq(bound_at_creation, ["first", "fork"])
    guard published is [[row]] else {
      fail("the new binding must be reported once")
    }
    assert_eq(row.name, created.name)
    assert_eq(row.sessions, ["first", "fork"])
    // A conversation in the workspace root has no worktree to join.
    let mut created_in_root = false
    add_session_to_worktree(
      repo,
      session="root-fork",
      worktree_of="root",
      dir => created_in_root = dir == repo,
      record_exists=() => true,
      rows => published.push(rows),
    )
    assert_true(created_in_root)
    assert_eq(published.length(), 1)
    assert_eq(
      tree_dir(repo, "root-fork").map(dir => dir.to_string()),
      Some(repo.to_string()),
    )
    // A record that could not be created takes its binding back out.
    let failed = try {
      add_session_to_worktree(
        repo,
        session="broken",
        worktree_of="first",
        _ => raise @core.WorktreeError("record failed"),
        record_exists=() => false,
        rows => published.push(rows),
      )
      false
    } catch {
      _ => true
    }
    assert_true(failed)
    assert_eq(published.length(), 1)
    guard fixture_rows(repo) is [after] else {
      fail("the worktree row must survive a failed fork")
    }
    assert_eq(after.sessions, ["first", "fork"])
    // A record that was written keeps its binding whatever became of the
    // call that wrote it, and the row is still reported.
    let failed_late = try {
      add_session_to_worktree(
        repo,
        session="late",
        worktree_of="first",
        _ => raise @core.WorktreeError("the writer failed after the record"),
        record_exists=() => true,
        rows => published.push(rows),
      )
      false
    } catch {
      _ => true
    }
    assert_true(failed_late)
    guard published is [_, [late]] else {
      fail("a fork that exists must be reported with its binding")
    }
    assert_eq(late.sessions, ["first", "fork", "late"])
    assert_eq(
      tree_dir(repo, "late").map(dir => dir.to_string()),
      tree_dir(repo, "first").map(dir => dir.to_string()),
    )
  })
}
