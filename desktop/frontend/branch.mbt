// The composer's git chip and the popover behind it: ask the host for the
// branch of a conversation's workspace through the `git.branch` method, and
// for that branch's GitHub pull request through `git.pull_request`. Probed
// when a run starts (the workspace is created lazily on the first one), when a
// stored session opens, and when a run finishes (the agent may have created
// the repository, switched branches, or opened a pull request mid-turn). Any
// failure just reads as "nothing to show" — the chip hides.

///|
/// This branch's whole line delta, measured locally: from where it left the
/// remote's default branch all the way to the working tree, untracked files
/// included. `base` names the ref it was measured from, absent when the
/// repository offered none — then the count is uncommitted work alone.
/// `partial` marks a count that stopped short of every untracked file, which
/// the chip says out loud rather than under-reporting quietly.
#derive(Eq, Debug)
priv struct DiffStat {
  added : Int32
  removed : Int32
  files : Int32
  base : String?
  partial : Bool
}

///|
/// Where a conversation's pull-request lookup stands. `branch` is what the
/// answer describes — the branch the host reported looking up, not the one
/// this client asked about — so a checkout that moved makes it stale without
/// needing a separate signal. `probing` stays separate from the answer on
/// purpose: a refresh for the same branch leaves the last answer on screen
/// instead of blanking the chip for the second GitHub takes to reply.
/// `stale` records a refresh that arrived while a lookup was in flight, whose
/// answer therefore predates it; that lookup is followed by another rather
/// than left standing as the last word.
///
/// Which request a probe describes is *not* here — it is the conversation's
/// `pull_request_generation`, which outlives this struct on purpose. Kept
/// here, the counter would restart from zero every time the display state is
/// cleared (a checkout that stops being a repository, a worktree removed) and
/// hand a number to a new lookup that an in-flight one still holds.
#derive(Eq, Debug)
priv struct PullRequestProbe {
  branch : String
  probing : Bool
  stale : Bool
  pull_request : PullRequest?
  compare_url : String?
}

///|
/// One pull request as GitHub reports it. `additions`/`deletions` are
/// GitHub's own totals against the pull request's base, which is a different
/// question from the locally measured `DiffStat` — and the reason only one of
/// the two is ever on screen at a time.
#derive(Eq, Debug)
priv struct PullRequest {
  number : Int32
  title : String
  state : PullRequestState
  draft : Bool
  url : String
  // The branch this merges into. Not rendered: it goes back to the host as the
  // diffstat's baseline, which is the only exact answer to "how big is this
  // branch" — and the only one that survives a stacked pull request, whose
  // base is another feature branch no local rule would ever name.
  base : String
  additions : Int32
  deletions : Int32
  changed_files : Int32
  checks : Checks?
}

///|
/// A draft is not a fourth state: it is an open pull request that refuses to
/// merge, and the chip says so separately.
#derive(Eq, Debug)
priv enum PullRequestState {
  PullRequestOpen
  PullRequestMerged
  PullRequestClosed
}

///|
/// The head commit's checks, bucketed into what a chip can show at a glance.
#derive(Eq, Debug)
priv struct Checks {
  passed : Int32
  failed : Int32
  pending : Int32
}

///|
fn DiffStat::from_reply(reply : @protocol.GitDiffStat) -> DiffStat {
  {
    added: reply.added,
    removed: reply.removed,
    files: reply.files,
    base: reply.base,
    partial: reply.partial,
  }
}

///|
/// Decode one pull request. An unrecognized state is a host speaking a
/// vocabulary this build does not know, which is worth showing nothing for
/// rather than a chip that misreports whether the work has landed.
fn PullRequest::from_reply(reply : @protocol.GitPullRequest) -> PullRequest? {
  let state = match reply.state {
    "open" => PullRequestOpen
    "merged" => PullRequestMerged
    "closed" => PullRequestClosed
    _ => return None
  }
  Some({
    number: reply.number,
    title: reply.title,
    state,
    draft: reply.draft,
    url: reply.url,
    base: reply.base,
    additions: reply.additions,
    deletions: reply.deletions,
    changed_files: reply.changed_files,
    checks: reply.checks.map(checks => {
      passed: checks.passed,
      failed: checks.failed,
      pending: checks.pending,
    }),
  })
}

///|
fn Checks::composer_checks(self : Checks) -> @composer.GitChecks {
  @composer.GitChecks(
    passed=self.passed,
    failed=self.failed,
    pending=self.pending,
  )
}

///|
fn PullRequest::composer_pull_request(
  self : PullRequest,
) -> @composer.GitPullRequest {
  @composer.GitPullRequest(
    number=self.number,
    title=self.title,
    state=match self.state {
      PullRequestOpen => "open"
      PullRequestMerged => "merged"
      PullRequestClosed => "closed"
    },
    draft=self.draft,
    url=self.url,
    checks?=self.checks.map(checks => checks.composer_checks()),
  )
}

///|
fn DiffStat::composer_changes(self : DiffStat) -> @composer.GitChanges {
  @composer.GitChanges(
    added=self.added,
    removed=self.removed,
    files=self.files,
    partial=self.partial,
    base?=self.base,
  )
}

///|
fn Conversation::git_presentation(
  self : Conversation,
) -> @composer.GitPresentation? {
  guard self.shows_git_chip() && self.branch is Some(branch) else {
    return None
  }
  let probe = self.settled_probe()
  Some(
    @composer.GitPresentation(
      branch~,
      changes?=self.diffstat.map(stat => stat.composer_changes()),
      pull_request?=probe.bind(current => {
        current.pull_request.map(pull_request => {
          pull_request.composer_pull_request()
        })
      }),
      compare_url?=probe.bind(current => current.compare_url),
    ),
  )
}

///|
/// The checkout row of the overview's changes card: the branch's pull request
/// once one is known for the branch now checked out, otherwise the branch and
/// its local diff. A workspace that is not a repository has none.
fn Conversation::overview_checkout(
  self : Conversation,
) -> @session_changes.Checkout? {
  guard self.shows_git_chip() && self.branch is Some(branch) else {
    return None
  }
  let probe = self.settled_probe()
  let pull_request = probe
    .bind(probe => probe.pull_request)
    .map(pull_request => @session_changes.PullRequest::{
      number: pull_request.number,
      title: pull_request.title,
      state: match pull_request.state {
        PullRequestOpen if pull_request.draft => Draft
        PullRequestOpen => Open
        PullRequestMerged => Merged
        PullRequestClosed => Closed
      },
      url: pull_request.url,
      additions: pull_request.additions,
      deletions: pull_request.deletions,
      checks: pull_request.checks.map(checks => {
        passed: checks.passed,
        failed: checks.failed,
        pending: checks.pending,
      }),
    })
  Some({
    branch,
    pull_request,
    compare_url: probe.bind(probe => probe.compare_url),
    diff: self.diffstat.map(stat => {
      added: stat.added,
      removed: stat.removed,
      files: stat.files,
      partial: stat.partial,
    }),
  })
}

///|
/// Whether the composer has a git chip for this conversation at all — it needs
/// a branch, and `Some("")` is how the host says the workspace is not a
/// repository. `update` fences the popover on this too: an open popover with
/// no chip to close it is unreachable.
fn Conversation::shows_git_chip(self : Conversation) -> Bool {
  self.branch is Some(branch) && !branch.is_empty()
}

///|
/// The pull request for the branch this conversation has checked out, if the
/// last answer still describes that branch. An answer about a branch the
/// workspace has left is not shown against the branch now checked out, even
/// for the moment before the refresh lands.
fn Conversation::settled_probe(self : Conversation) -> PullRequestProbe? {
  guard self.branch is Some(branch) &&
    self.pull_request is Some(probe) &&
    probe.branch == branch else {
    return None
  }
  Some(probe)
}

///|
fn fetch_branch(
  dispatch : @cmd.Emit[Msg],
  channel : @interop.ChannelId,
  session : String,
  cwd : @common.Uri?,
  generation~ : Int32,
  base_hint? : String,
) -> @cmd.Cmd {
  match cwd {
    Some(resource) if !@resource.belongs_to(resource, channel) =>
      return @cmd.none
    _ => ()
  }
  let dispatch = dispatch.map((msg : DeviceMsg) => FromDevice(channel, msg))
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let reply = @interop.bridge_request(channel, @commands.git_branch, {
        session,
        cwd: cwd.map(resource => resource.path),
        base_hint,
      }) catch {
        _ => {
          scheduler.add(
            dispatch(
              BranchLoaded(
                session~,
                branch=None,
                diffstat=None,
                generation~,
                base_hint~,
              ),
            ),
          )
          return
        }
      }
      scheduler.add(
        dispatch(
          BranchLoaded(
            session~,
            branch=reply.branch,
            diffstat=reply.diffstat.map(DiffStat::from_reply),
            generation~,
            base_hint~,
          ),
        ),
      )
    })
    |> ignore
  })
}

///|
/// Issue a branch probe, stamped with a fresh generation so an earlier one
/// still counting untracked files cannot land on top of this answer. Two are
/// ordinarily in flight — a run's start and its finish, or either of those and
/// the popover being opened — and the untracked pass is what makes the older
/// one slow.
fn probe_branch(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  channel : @interop.ChannelId,
  session : String,
  cwd : @common.Uri?,
) -> (@cmd.Cmd, Model) {
  guard model.find_conversation(channel, session) is Some(conv) else {
    return (@cmd.none, model)
  }
  let (generation, model) = model.mint_git_request()
  // The branch's pull request, once one has answered, is the only exact word
  // on what this work is measured from. The first probe has none and the host
  // guesses; every one after it does not have to.
  let base_hint = conv
    .settled_probe()
    .bind(probe => probe.pull_request)
    .map(pull_request => pull_request.base)
  (
    fetch_branch(dispatch, channel, session, cwd, generation~, base_hint?),
    model.replace_conversation({ ..conv, branch_generation: generation, }),
  )
}

///|
/// Take the next git request number. Nothing else holds it, which is what
/// makes it good for both jobs: stamping a probe whose reply will be matched
/// against it, and — spent without a probe — fencing off the replies of
/// probes whose answers are no longer wanted.
fn Model::mint_git_request(self : Model) -> (Int32, Model) {
  let generation = self.git_request_generation + 1
  (generation, { ..self, git_request_generation: generation, })
}

///|
test "a settled pull request supplies the baseline the next probe measures from" {
  // Where the branch's work starts is not recorded anywhere in Git — and for a
  // stacked pull request, whose base is another feature branch, no local rule
  // could name it. The pull request is the only exact answer, so it is what
  // later probes carry back to the host.
  let conv = empty_conversation(
    @interop.ChannelId::Local,
    "s",
    @interop.ChannelId::Local.test_project(),
  )
  fn hint_of(conv : Conversation) {
    conv.settled_probe().bind(probe => probe.pull_request).map(pr => pr.base)
  }

  // Nothing answered yet: the host is left to guess at `origin/HEAD`.
  assert_eq(hint_of(conv), None)
  let stacked : PullRequest = {
    number: 717,
    title: "Dismiss menus with a listener",
    state: PullRequestOpen,
    draft: false,
    url: "https://github.test/acme/app/pull/717",
    base: "feature/x",
    additions: 1,
    deletions: 0,
    changed_files: 1,
    checks: None,
  }
  let answered = {
    ..conv,
    branch: Some("feature/y"),
    pull_request: Some({
      branch: "feature/y",
      probing: false,
      stale: false,
      pull_request: Some(stacked),
      compare_url: None,
    }),
  }
  assert_eq(hint_of(answered), Some("feature/x"))
  // An answer describing a branch the checkout has left is not one to measure
  // from either — `settled_probe` withholds it, as it does from the chip.
  assert_eq(hint_of({ ..answered, branch: Some("feature/z"), }), None)
}

///|
test "the chip's tint follows CI, and its label follows the pull request" {
  // Failures outrank running work, which outranks a clean sweep: the chip has
  // one color and it should be the one worth acting on.
  assert_eq(
    Checks::{ passed: 4, failed: 2, pending: 1, }.composer_checks().tone(),
    "failed",
  )
  assert_eq(
    Checks::{ passed: 4, failed: 0, pending: 1, }.composer_checks().tone(),
    "pending",
  )
  assert_eq(
    Checks::{ passed: 4, failed: 0, pending: 0, }.composer_checks().tone(),
    "passed",
  )
  // No checks and no pull request are both "nothing to say", not "passed".
  assert_eq(@composer.GitPresentation(branch="feature").tone(), "none")
  assert_eq(
    Checks::{ passed: 4, failed: 2, pending: 1, }.composer_checks().summary(),
    "2 failed · 1 running · 4 passed",
  )
  assert_eq(
    Checks::{ passed: 0, failed: 0, pending: 0, }.composer_checks().summary(),
    "no checks",
  )
  let open : PullRequest = {
    number: 697,
    title: "Add a changed-files explorer",
    state: PullRequestOpen,
    draft: false,
    url: "https://github.test/acme/app/pull/697",
    base: "main",
    additions: 447,
    deletions: 397,
    changed_files: 18,
    checks: None,
  }
  // A plainly open pull request spends no width on the word; only the states
  // that need one carry it.
  assert_eq(open.composer_pull_request().label(), "#697")
  assert_eq(
    { ..open, draft: true, }.composer_pull_request().label(),
    "#697 Draft",
  )
  assert_eq(
    { ..open, state: PullRequestMerged, }.composer_pull_request().label(),
    "#697 Merged",
  )
  assert_eq(
    { ..open, state: PullRequestClosed, }.composer_pull_request().label(),
    "#697 Closed",
  )
}

///|
/// Start a pull-request lookup for `branch`, stamped with the next generation.
/// The answer already on screen is carried when it describes that branch, so
/// the chip does not blank while the lookup runs; one about any other branch
/// is dropped rather than relabelled, which is the mislabelling the reply's
/// own branch exists to prevent.
///
/// Both callers — a branch answer, and the retry a stale probe queues — go
/// through here. They drifted apart once, and the drift was that bug.
fn probe_pull_request(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  channel : @interop.ChannelId,
  conv : Conversation,
  branch : String,
) -> (@cmd.Cmd, Model) {
  // Counted across branch changes, not per branch: a checkout that moves
  // X → Y → X must not reuse a number an in-flight lookup already holds.
  let (generation, model) = model.mint_git_request()
  let fresh : PullRequestProbe = {
    branch,
    probing: true,
    stale: false,
    pull_request: None,
    compare_url: None,
  }
  let probe = match conv.pull_request {
    Some(previous) if previous.branch == branch =>
      { ..previous, probing: true, stale: false, }
    _ => fresh
  }
  (
    fetch_pull_request(
      dispatch,
      channel,
      conv.session_id,
      branch,
      model.conversation_root(conv),
      generation~,
    ),
    model.replace_conversation({
      ..conv,
      pull_request: Some(probe),
      pull_request_generation: generation,
    }),
  )
}

///|
/// Drop what GitHub said about this conversation's branch, and retire the
/// number the lookup that is still in flight carries. Without that second
/// half, clearing is only a repaint: the outstanding reply still matches, and
/// puts the pull request of a branch this conversation no longer has back on
/// the chip. `fence` is a minted request number spent on nothing, so no reply
/// in flight or yet to be issued can carry it.
fn Conversation::forget_pull_request(
  self : Conversation,
  fence~ : Int32,
) -> Conversation {
  { ..self, pull_request: None, pull_request_generation: fence, }
}

///|
/// Forget the whole git side of a conversation — the branch, its diffstat, and
/// its pull request — fencing off every probe still in flight for it. For a
/// checkout that has gone away, where anything still arriving describes a
/// directory that no longer exists. One `fence` retires both probes: it is
/// spent on neither.
fn Conversation::forget_git(
  self : Conversation,
  fence~ : Int32,
) -> Conversation {
  {
    ..self.forget_pull_request(fence~),
    branch: None,
    diffstat: None,
    diffstat_hint: None,
    branch_generation: fence,
  }
}

///|
/// Look up `branch`'s pull request. The branch travels with the request so the
/// reply can be matched against the checkout it described: a run that switches
/// branches mid-flight must not have an old answer land on the new branch.
fn fetch_pull_request(
  dispatch : @cmd.Emit[Msg],
  channel : @interop.ChannelId,
  session : String,
  branch : String,
  cwd : @common.Uri?,
  generation~ : Int32,
) -> @cmd.Cmd {
  match cwd {
    Some(resource) if !@resource.belongs_to(resource, channel) =>
      return @cmd.none
    _ => ()
  }
  let dispatch = dispatch.map((msg : DeviceMsg) => FromDevice(channel, msg))
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let empty = PullRequestLoaded(
        session~,
        branch~,
        generation~,
        queried=None,
        pull_request=None,
        compare_url=None,
      )
      let reply = @interop.bridge_request(channel, @commands.git_pull_request, {
        session,
        cwd: cwd.map(resource => resource.path),
        branch_hint: None,
      }) catch {
        _ => {
          scheduler.add(dispatch(empty))
          return
        }
      }
      scheduler.add(
        dispatch(
          PullRequestLoaded(
            session~,
            branch~,
            generation~,
            queried=reply.branch,
            pull_request=reply.pull_request.bind(PullRequest::from_reply),
            compare_url=reply.compare_url,
          ),
        ),
      )
    })
    |> ignore
  })
}

///|
fn refresh_cloud_git(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  previous : Model,
  scope : @github.CheckoutScope?,
) -> (@cmd.Cmd, Model) {
  let switched = model.cloud_identity() != previous.cloud_identity() ||
    previous.cloud.epoch != model.cloud.epoch ||
    previous.github.scope.map(s => s.host) != scope.map(s => s.host)
  guard model.screen is Chat &&
    scope is Some(checkout) &&
    checkout.host is Cloud(session~, ..) &&
    model.cloud_identity() is Some(@interop.Cloud(session=id, ..)) &&
    session == id else {
    return (
      @cmd.none,
      if model.cloud_git is Some(_) || switched {
        {
          ..model,
          cloud_git: None,
          cloud_git_generation: model.cloud_git_generation + 1,
        }
      } else {
        model
      },
    )
  }
  let changed = previous.github.scope != scope ||
    previous.screen != model.screen ||
    previous.cloud_conversation().map(c => (c.task, c.generating)) !=
    model.cloud_conversation().map(c => (c.task, c.generating))
  guard switched ||
    changed ||
    (model.git_details_open && !previous.git_details_open) else {
    return (@cmd.none, model)
  }
  let generation = model.cloud_git_generation + 1
  let cmd = @cmd.perform(
    result => dispatch(CloudGitLoaded(generation, result)),
    () => {
      try {
        let pr = checkout.host.request(@commands.git_pull_request, {
          session,
          cwd: None,
          branch_hint: checkout.branch,
        })
        let details = checkout.host.request(@commands.git_branch, {
          session,
          cwd: None,
          base_hint: pr.pull_request.map(p => p.base),
        })
        guard details.branch is Some(branch) && !branch.is_empty() else {
          return None
        }
        let same = Some(branch) == pr.branch
        Some(
          @composer.GitPresentation(
            branch~,
            changes?=details.diffstat.map(d => {
              DiffStat::from_reply(d).composer_changes()
            }),
            pull_request?=if same {
              pr.pull_request
              .bind(PullRequest::from_reply)
              .map(p => p.composer_pull_request())
            } else {
              None
            },
            compare_url?=if same { pr.compare_url } else { None },
          ),
        )
      } catch {
        _ => None
      }
    },
  )
  (
    cmd,
    {
      ..model,
      cloud_git_generation: generation,
      cloud_git: if switched {
        None
      } else {
        model.cloud_git
      },
    },
  )
}
