///|
fn quiet() -> @cmd.Emit[@session_changes.Msg] {
  Emit(_ => @cmd.none)
}

///|
fn conversation(session : String) -> @interop.ConversationIdentity {
  Host({ channel: Local, session, })
}

///|
fn pull(number : Int32) -> @protocol.SessionArtifact {
  @json.from_json({
    "type": "pull_request",
    "url": "https://github.com/moonbitlang/openseek/pull/\{number}",
  }) catch {
    error => abort(error.to_string())
  }
}

///|
fn branch(name : String) -> @protocol.SessionArtifact {
  @json.from_json({
    "type": "branch",
    "url": "https://github.com/moonbitlang/openseek/tree/\{name}",
  }) catch {
    error => abort(error.to_string())
  }
}

///|
fn listed(
  artifacts : Array[@protocol.SessionArtifact],
) -> Result[@protocol.SessionArtifacts, String] {
  Ok(
    artifacts.fold(init=@protocol.SessionArtifacts::empty(), (list, artifact) => {
      list.attach(artifact)
    }),
  )
}

///|
/// Open the overview on `key` and answer with `artifacts`.
fn loaded(
  key : @interop.ConversationIdentity,
  artifacts : Array[@protocol.SessionArtifact],
) -> @session_changes.State {
  let (_, checking) = @session_changes.update(
    quiet(),
    Opened(key),
    @session_changes.State::initial(),
  )
  let (_, loaded) = @session_changes.update(
    quiet(),
    Listed(serial=checking.serial, listed(artifacts)),
    checking,
  )
  loaded
}

///|
test "opening the overview asks for the list, every time" {
  let one = conversation("s-1")
  let (_, checking) = @session_changes.update(
    quiet(),
    Opened(one),
    @session_changes.State::initial(),
  )
  assert_true(checking.phase is Checking)
  assert_true(checking.conversation == Some(one))
  let (_, answered) = @session_changes.update(
    quiet(),
    Listed(serial=checking.serial, listed([pull(1)])),
    checking,
  )
  assert_true(answered.phase is Loaded([item]) && item == pull(1))
  // Another client may have attached something meanwhile, so coming back
  // asks again with the last answer on show.
  let (_, reopened) = @session_changes.update(quiet(), Opened(one), answered)
  assert_true(reopened.phase is Reloading([item]) && item == pull(1))
  assert_true(reopened.serial != answered.serial)
  // A question already out is not asked twice.
  let (_, again) = @session_changes.update(quiet(), Opened(one), reopened)
  assert_true(again == reopened)
}

///|
test "the answer to a superseded question is dropped" {
  let (_, first) = @session_changes.update(
    quiet(),
    Opened(conversation("s-1")),
    @session_changes.State::initial(),
  )
  let (_, second) = @session_changes.update(
    quiet(),
    Opened(conversation("s-2")),
    first,
  )
  let (_, stale) = @session_changes.update(
    quiet(),
    Listed(serial=first.serial, listed([pull(1)])),
    second,
  )
  assert_true(stale == second)
  let (_, failed) = @session_changes.update(
    quiet(),
    Listed(serial=second.serial, Err("device offline")),
    second,
  )
  assert_true(failed.phase is CheckFailed("device offline"))
  // An answer cannot arrive twice.
  let (_, again) = @session_changes.update(
    quiet(),
    Listed(serial=second.serial, listed([])),
    failed,
  )
  assert_true(again == failed)
}

///|
test "a saved change asks again only for the conversation on show" {
  let one = conversation("s-1")
  let state = loaded(one, [pull(1)])
  let (_, other) = @session_changes.update(
    quiet(),
    Changed(conversation("s-2")),
    state,
  )
  assert_true(other == state)
  let (_, changed) = @session_changes.update(quiet(), Changed(one), state)
  assert_true(changed.phase is Reloading([item]) && item == pull(1))
  // A question already out may predate the change, so it is superseded.
  let (_, superseded) = @session_changes.update(quiet(), Changed(one), changed)
  assert_true(superseded.serial != changed.serial)
  let (_, stale) = @session_changes.update(
    quiet(),
    Listed(serial=changed.serial, listed([pull(1)])),
    superseded,
  )
  assert_true(stale == superseded)
  let (_, settled) = @session_changes.update(
    quiet(),
    Listed(serial=superseded.serial, listed([pull(1), branch("feature")])),
    superseded,
  )
  assert_true(settled.phase is Loaded([_, _]))
}

///|
test "removing an item waits for the host, then reads the list again" {
  let one = conversation("s-1")
  let state = loaded(one, [pull(1), branch("feature")])
  let (_, removing) = @session_changes.update(
    quiet(),
    Remove(one, pull(1)),
    state,
  )
  assert_true(removing.removing == [pull(1)])
  // The row stays until the host answers, and is not removed twice.
  assert_true(removing.phase == state.phase)
  let (_, twice) = @session_changes.update(
    quiet(),
    Remove(one, pull(1)),
    removing,
  )
  assert_true(twice == removing)
  // Another client attaches a pull request while the removal is out; the
  // list question that announcement starts may still predate the removal.
  let (_, asked) = @session_changes.update(quiet(), Changed(one), removing)
  let (_, removed) = @session_changes.update(
    quiet(),
    Removed(one, pull(1), listed([branch("feature")])),
    asked,
  )
  // What the removal left shows at once, and the list is asked for again:
  // the removal's reply is not the last word on it.
  assert_true(removed.phase is Reloading([item]) && item == branch("feature"))
  assert_true(removed.removing.is_empty())
  assert_true(removed.serial != asked.serial)
  let (_, stale) = @session_changes.update(
    quiet(),
    Listed(serial=asked.serial, listed([pull(1), branch("feature")])),
    removed,
  )
  assert_true(stale == removed)
  // The fresh answer keeps the other client's attachment.
  let (_, settled) = @session_changes.update(
    quiet(),
    Listed(serial=removed.serial, listed([pull(3)])),
    removed,
  )
  assert_true(settled.phase is Loaded([item]) && item == pull(3))
}

///|
test "a failed removal keeps the item and says why until one succeeds" {
  let one = conversation("s-1")
  let state = loaded(one, [pull(1), pull(2)])
  let (_, removing) = @session_changes.update(
    quiet(),
    Remove(one, pull(1)),
    state,
  )
  let (_, failed) = @session_changes.update(
    quiet(),
    Removed(one, pull(1), Err("the session is archived")),
    removing,
  )
  assert_true(failed.phase == state.phase)
  assert_true(failed.removing.is_empty())
  assert_true(failed.remove_error == Some("the session is archived"))
  let (_, retried) = @session_changes.update(
    quiet(),
    Remove(one, pull(2)),
    failed,
  )
  let (_, removed) = @session_changes.update(
    quiet(),
    Removed(one, pull(2), listed([pull(1)])),
    retried,
  )
  assert_true(removed.remove_error is None)
  // Another conversation starts without the first one's error.
  let (_, other) = @session_changes.update(
    quiet(),
    Opened(conversation("s-2")),
    failed,
  )
  assert_true(other.remove_error is None)
}

///|
test "the folded summary counts the checkout and what is attached" {
  let one = conversation("s-1")
  let current : @session_changes.PullRequest = {
    number: 1,
    title: "Add the changes card",
    state: Open,
    url: pull(1).url,
    additions: 3,
    deletions: 1,
    checks: None,
  }
  let on_branch : @session_changes.Checkout = {
    branch: "feature",
    pull_request: None,
    diff: Some({ added: 3, removed: 1, files: 2, partial: false, }),
    compare_url: None,
  }
  let on_pull_request = { ..on_branch, pull_request: Some(current), }
  // Nothing to describe: the card stays away, even while the list is read.
  let initial = @session_changes.State::initial()
  assert_true(@session_changes.summary(one, None, initial) is None)
  assert_true(@session_changes.summary(one, None, loaded(one, [])) is None)
  assert_true(
    @session_changes.summary(one, Some(on_branch), initial) == Some("1 branch"),
  )
  // The checkout's pull request attached as well is one row, not two.
  let state = loaded(one, [pull(1), pull(2), branch("other")])
  assert_true(
    @session_changes.summary(one, Some(on_pull_request), state) ==
    Some("2 PRs · 1 branch"),
  )
  assert_true(
    @session_changes.rows(one, Some(on_pull_request), state, quiet()).length() ==
    3,
  )
  assert_true(
    @session_changes.summary(
      locale=SimplifiedChinese,
      one,
      Some(on_branch),
      state,
    ) ==
    Some("2 个 PR · 2 个分支"),
  )
  // Another conversation's answer is not this one's.
  assert_true(
    @session_changes.summary(conversation("s-2"), None, state) is None,
  )
  // A list that could not be read is still worth a card.
  let (_, checking) = @session_changes.update(quiet(), Opened(one), initial)
  let (_, failed) = @session_changes.update(
    quiet(),
    Listed(serial=checking.serial, Err("device offline")),
    checking,
  )
  assert_true(
    @session_changes.summary(one, None, failed) ==
    Some("The attached changes could not be read"),
  )
  assert_true(@session_changes.rows(one, None, failed, quiet()).length() == 1)
}

///|
/// What GitHub says about pull request `number`.
fn described(
  number : Int32,
  state : String,
  draft~ : Bool = false,
) -> Result[@protocol.GitPullRequest?, String] {
  let pull_request : @protocol.GitPullRequest = @json.from_json({
    "number": Json(number),
    "title": "Pull request \{number}",
    "state": Json(state),
    "draft": Json(draft),
    "url": Json(pull(number).url),
    "base": "main",
    "additions": 1,
    "deletions": 0,
    "changed_files": 1,
  }) catch {
    error => abort(error.to_string())
  }
  Ok(Some(pull_request))
}

///|
test "each attached pull request is looked up once per generation" {
  let one = conversation("s-1")
  let state = loaded(one, [pull(1), branch("feature")])
  let url = pull(1).url
  // Branches have nothing to look up.
  assert_true(
    state.lookups.get(url).map(lookup => lookup.generation) ==
    Some(state.generation),
  )
  assert_true(state.lookups.get(branch("feature").url) is None)
  let (_, described) = @session_changes.update(
    quiet(),
    Summarized(
      key=url,
      generation=state.generation,
      described(1, "open", draft=true),
    ),
    state,
  )
  assert_true(
    described.summary(url)
    is Some({ number: 1, title: "Pull request 1", state: Draft, .. }),
  )
  // A removal reads the list again within the same generation: what is
  // already looked up is not asked for again, a new pull request is.
  let (_, removing) = @session_changes.update(
    quiet(),
    Remove(one, branch("feature")),
    described,
  )
  let (_, removed) = @session_changes.update(
    quiet(),
    Removed(one, branch("feature"), listed([pull(1)])),
    removing,
  )
  let (_, relisted) = @session_changes.update(
    quiet(),
    Listed(serial=removed.serial, listed([pull(1), pull(2)])),
    removed,
  )
  assert_true(relisted.generation == state.generation)
  assert_true(
    relisted.lookups.get(pull(2).url).map(lookup => lookup.generation) ==
    Some(state.generation),
  )
  // A change to the list looks every pull request up again, keeping what
  // the last lookup said until the new one answers.
  let (_, changed) = @session_changes.update(quiet(), Changed(one), relisted)
  let (_, refreshed) = @session_changes.update(
    quiet(),
    Listed(serial=changed.serial, listed([pull(1), pull(2)])),
    changed,
  )
  assert_true(refreshed.generation != state.generation)
  assert_true(
    refreshed.lookups.get(url).map(lookup => lookup.generation) ==
    Some(refreshed.generation),
  )
  assert_true(refreshed.summary(url) == described.summary(url))
  // So does the overview coming back.
  let (_, reopened) = @session_changes.update(quiet(), Opened(one), refreshed)
  assert_true(reopened.generation != refreshed.generation)
}

///|
test "a superseded lookup is dropped, and a failed one keeps the last answer" {
  let one = conversation("s-1")
  let state = loaded(one, [pull(1)])
  let url = pull(1).url
  let first = state.generation
  let (_, open) = @session_changes.update(
    quiet(),
    Summarized(key=url, generation=first, described(1, "open")),
    state,
  )
  let (_, changed) = @session_changes.update(quiet(), Changed(one), open)
  let (_, asked) = @session_changes.update(
    quiet(),
    Listed(serial=changed.serial, listed([pull(1)])),
    changed,
  )
  let second = asked.generation
  // The earlier lookup answering late is not the latest word.
  let (_, stale) = @session_changes.update(
    quiet(),
    Summarized(key=url, generation=first, described(1, "closed")),
    asked,
  )
  assert_true(stale == asked)
  let (_, failed) = @session_changes.update(
    quiet(),
    Summarized(key=url, generation=second, Err("gh is not signed in")),
    asked,
  )
  assert_true(failed.summary(url) is Some({ state: Open, .. }))
  let (_, merged) = @session_changes.update(
    quiet(),
    Summarized(key=url, generation=second, described(1, "merged")),
    asked,
  )
  assert_true(merged.summary(url) is Some({ state: Merged, .. }))
  // GitHub having nothing to say, or saying it in words this build does not
  // know, takes the row back to its bare address.
  let (_, nothing) = @session_changes.update(
    quiet(),
    Summarized(key=url, generation=second, Ok(None)),
    merged,
  )
  assert_true(nothing.summary(url) is None)
  let (_, unknown) = @session_changes.update(
    quiet(),
    Summarized(key=url, generation=second, described(1, "queued")),
    merged,
  )
  assert_true(unknown.summary(url) is None)
  // The summary counts the same rows either way.
  assert_true(
    @session_changes.summary(one, None, merged) ==
    @session_changes.summary(one, None, asked),
  )
}

///|
test "merged pull requests fold into one row the user can unfold" {
  let one = conversation("s-1")
  let state = loaded(one, [pull(1), pull(2), pull(3), branch("feature")])
  let summarize = (state : @session_changes.State, number, reply) => {
    @session_changes.update(
      quiet(),
      Summarized(key=pull(number).url, generation=state.generation, reply),
      state,
    ).1
  }
  let state = summarize(state, 1, described(1, "open"))
  let state = summarize(state, 2, described(2, "merged"))
  let state = summarize(state, 3, described(3, "merged"))
  // Pull request 1 and the branch keep their rows; 2 and 3 are one row.
  assert_false(state.merged_open)
  assert_true(@session_changes.rows(one, None, state, quiet()).length() == 3)
  // The folded card's summary still counts every attached pull request.
  assert_true(
    @session_changes.summary(one, None, state) == Some("3 PRs · 1 branch"),
  )
  let (_, unfolded) = @session_changes.update(
    quiet(),
    MergedToggled(one),
    state,
  )
  assert_true(unfolded.merged_open)
  assert_true(@session_changes.rows(one, None, unfolded, quiet()).length() == 5)
  // Another conversation's toggle is not this one's.
  let (_, ignored) = @session_changes.update(
    quiet(),
    MergedToggled(conversation("s-2")),
    unfolded,
  )
  assert_true(ignored == unfolded)
  // The list read again keeps the fold as the user left it.
  let (_, changed) = @session_changes.update(quiet(), Changed(one), unfolded)
  assert_true(changed.merged_open)
  // Another conversation starts folded.
  let (_, other) = @session_changes.update(
    quiet(),
    Opened(conversation("s-2")),
    unfolded,
  )
  assert_false(other.merged_open)
  // With nothing merged, there is no fold row.
  let open = loaded(one, [pull(1)])
  let open = summarize(open, 1, described(1, "open"))
  assert_true(@session_changes.rows(one, None, open, quiet()).length() == 1)
}

///|
test "removing every merged pull request removes each one once" {
  let one = conversation("s-1")
  let state = loaded(one, [pull(1), pull(2), pull(3)])
  // Pull request 2 is already being removed on its own.
  let (_, removing) = @session_changes.update(
    quiet(),
    Remove(one, pull(2)),
    state,
  )
  let (_, all) = @session_changes.update(
    quiet(),
    RemoveAll(one, [pull(2), pull(3)]),
    removing,
  )
  assert_true(all.removing == [pull(2), pull(3)])
  // Asking again while they are out changes nothing; so does asking for
  // another conversation.
  let (_, again) = @session_changes.update(
    quiet(),
    RemoveAll(one, [pull(2), pull(3)]),
    all,
  )
  assert_true(again == all)
  let (_, other) = @session_changes.update(
    quiet(),
    RemoveAll(conversation("s-2"), [pull(1)]),
    all,
  )
  assert_true(other == all)
  // Each answers on its own, and the last one leaves nothing being removed.
  let (_, first) = @session_changes.update(
    quiet(),
    Removed(one, pull(2), listed([pull(1), pull(3)])),
    all,
  )
  assert_true(first.removing == [pull(3)])
  let (_, second) = @session_changes.update(
    quiet(),
    Removed(one, pull(3), listed([pull(1)])),
    first,
  )
  assert_true(second.removing.is_empty())
  assert_true(second.phase is Reloading([item]) && item == pull(1))
}

///|
fn labels(definition : @action_menu.Definition?) -> Array[(String, Bool)] {
  guard definition is Some(definition) else { return [] }
  definition.entries.filter_map(entry => {
    guard entry is Action(item) else { return None }
    Some((item.label, item.enabled))
  })
}

///|
test "a row's menu opens it, copies its address, and removes an attached item" {
  let one = conversation("s-1")
  let current : @session_changes.PullRequest = {
    number: 1,
    title: "Add the changes card",
    state: Open,
    url: pull(1).url,
    additions: 3,
    deletions: 1,
    checks: Some({ passed: 8, failed: 1, pending: 0, }),
  }
  let checkout : @session_changes.Checkout = {
    branch: "feature",
    pull_request: Some(current),
    diff: None,
    compare_url: None,
  }
  let state = loaded(one, [pull(1), pull(2), branch("feature")])
  fn menu(
    checkout : @session_changes.Checkout?,
    state : @session_changes.State,
    target : String,
  ) -> @action_menu.Definition? {
    @session_changes.menu(
      one,
      checkout,
      state,
      quiet(),
      open_link=_ => @cmd.none,
      target,
    )
  }

  // The checkout's pull request can be opened and copied, never removed.
  assert_eq(labels(menu(Some(checkout), state, "conv-changes:checkout")), [
    ("Open on GitHub", true),
    ("Copy link", true),
  ])
  // A checkout with no pull request has no page, so no menu.
  assert_true(
    menu(
      Some({ ..checkout, pull_request: None, }),
      state,
      "conv-changes:checkout",
    )
    is None,
  )
  let target = "conv-changes:pull_request:" + pull(2).url
  assert_eq(labels(menu(Some(checkout), state, target)), [
    ("Open on GitHub", true),
    ("Copy link", true),
    ("Remove from this conversation", true),
  ])
  // While its removal is out, the item cannot be removed again.
  let (_, removing) = @session_changes.update(
    quiet(),
    Remove(one, pull(2)),
    state,
  )
  assert_true(
    labels(menu(Some(checkout), removing, target)).contains(
      ("Remove from this conversation", false),
    ),
  )
  // The checkout's own pull request is its row, not an attached one; and an
  // item that is gone has no menu.
  assert_true(
    menu(Some(checkout), state, "conv-changes:pull_request:" + pull(1).url)
    is None,
  )
  assert_true(
    menu(Some(checkout), state, "conv-changes:pull_request:" + pull(9).url)
    is None,
  )
}

///|
test "past five rows the rest wait behind show more, until another conversation" {
  let one = conversation("s-1")
  let state = loaded(one, [
    pull(1),
    pull(2),
    pull(3),
    pull(4),
    pull(5),
    pull(6),
    branch("feature"),
  ])
  // Five rows and the toggle.
  assert_eq(@session_changes.rows(one, None, state, quiet()).length(), 6)
  let (_, expanded) = @session_changes.update(quiet(), ShowAll(true), state)
  // Every row and the toggle back.
  assert_eq(@session_changes.rows(one, None, expanded, quiet()).length(), 8)
  let (_, folded) = @session_changes.update(quiet(), ShowAll(false), expanded)
  assert_eq(@session_changes.rows(one, None, folded, quiet()).length(), 6)
  // A handful of rows needs no toggle.
  assert_eq(
    @session_changes.rows(one, None, loaded(one, [pull(1)]), quiet()).length(),
    1,
  )
  let (_, other) = @session_changes.update(
    quiet(),
    Opened(conversation("s-2")),
    expanded,
  )
  assert_true(!other.expanded)
}

///|
test "a summary carries GitHub's line totals" {
  let one = conversation("s-1")
  let state = loaded(one, [pull(1)])
  let (_, summarized) = @session_changes.update(
    quiet(),
    Summarized(
      key=pull(1).url,
      generation=state.generation,
      described(1, "open"),
    ),
    state,
  )
  assert_true(
    summarized.summary(pull(1).url)
    is Some({ additions: 1, deletions: 0, checks: None, .. }),
  )
}

///|
test "a pull request and a branch at one address each have their own menu" {
  let one = conversation("s-1")
  let url = pull(1).url
  let as_branch : @protocol.SessionArtifact = @json.from_json({
    "type": "branch",
    "url": Json(url),
  }) catch {
    error => abort(error.to_string())
  }
  let state = loaded(one, [pull(1), as_branch])
  let mut removed : @session_changes.Msg? = None
  let emit : @cmd.Emit[@session_changes.Msg] = Emit(msg => {
    removed = Some(msg)
    @cmd.none
  })
  guard @session_changes.menu(
      one,
      None,
      state,
      emit,
      open_link=_ => @cmd.none,
      "conv-changes:branch:" + url,
    )
    is Some(definition) else {
    fail("the branch's row has no menu")
  }
  guard definition.entries is [.., Action(remove)] else {
    fail("the menu ends without Remove")
  }
  ignore(remove.command)
  // Building the command names the artifact it removes.
  assert_true(removed is Some(Remove(_, artifact)) && artifact == as_branch)
}

///|
test "the merged row's menu removes every merged pull request" {
  let one = conversation("s-1")
  let state = loaded(one, [pull(1), pull(2), pull(3)])
  let summarize = (state : @session_changes.State, number, reply) => {
    @session_changes.update(
      quiet(),
      Summarized(key=pull(number).url, generation=state.generation, reply),
      state,
    ).1
  }
  let mut asked : @session_changes.Msg? = None
  let emit : @cmd.Emit[@session_changes.Msg] = Emit(msg => {
    asked = Some(msg)
    @cmd.none
  })
  let menu = (state : @session_changes.State) => {
    @session_changes.menu(
      one,
      None,
      state,
      emit,
      open_link=_ => @cmd.none,
      "conv-changes:merged:" + pull(2).url + " " + pull(3).url,
    )
  }
  // With nothing merged there is no merged row, so no menu.
  assert_true(menu(state) is None)
  let state = summarize(state, 1, described(1, "open"))
  let state = summarize(state, 2, described(2, "merged"))
  // A menu opened over one set of merged pull requests does not remove
  // another.
  assert_true(menu(state) is None)
  let state = summarize(state, 3, described(3, "merged"))
  guard menu(state) is Some({ entries: [Action(remove)], .. }) else {
    fail("the merged row's menu is not one Remove")
  }
  assert_true(remove.enabled)
  ignore(remove.command)
  assert_true(
    asked is Some(RemoveAll(_, artifacts)) && artifacts == [pull(2), pull(3)],
  )
  // Once every one is being removed, the action waits for the answers.
  let (_, removing) = @session_changes.update(
    quiet(),
    RemoveAll(one, [pull(2), pull(3)]),
    state,
  )
  assert_eq(labels(menu(removing)), [
    ("Remove merged pull requests from this conversation", false),
  ])
}
