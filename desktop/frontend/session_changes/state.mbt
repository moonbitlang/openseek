// A conversation's changes: the pull requests and branches its agent
// attached to it, shown in the conversation overview's changes card beside
// the checkout the conversation works in. The host keeps the attached list
// beside the transcript and says only that it changed, never what it now
// holds, so the overview asks for the list whenever it comes on screen for a
// conversation, again each time the host says that conversation's list
// changed, and again when that device reconnects, since a change announced
// while the connection was down is not replayed. The user can take an
// attached item off the list; that removes the association only — it closes
// no pull request and deletes no branch.
//
// The list holds only addresses, so the title and state of each attached pull
// request are looked up on GitHub when a list answer names it. What a lookup
// found is kept by address, across conversations, and replaced only by a later
// lookup; one that fails leaves it standing. Each arrival of the overview and
// each change to the list starts a new generation, in which every pull request
// the next answer names is looked up once more.

///|
pub(all) enum Msg {
  /// The overview came on screen for this conversation.
  Opened(@interop.ConversationIdentity)
  /// The host saved a new list for this conversation, or may have while it
  /// was unreachable: whatever the overview holds for it is out of date.
  Changed(@interop.ConversationIdentity)
  /// The host answered list question number `serial`.
  Listed(serial~ : Int32, Result[@protocol.SessionArtifacts, String])
  /// The user folded or unfolded the conversation's merged pull requests.
  MergedToggled(@interop.ConversationIdentity)
  /// The user asked to take `artifact` off the conversation's list.
  Remove(@interop.ConversationIdentity, @protocol.SessionArtifact)
  /// The user asked to take every one of `artifacts` off the conversation's
  /// list at once: each is removed as if asked for on its own.
  RemoveAll(@interop.ConversationIdentity, Array[@protocol.SessionArtifact])
  /// The host answered the removal of `artifact` with the list that remains.
  Removed(
    @interop.ConversationIdentity,
    @protocol.SessionArtifact,
    Result[@protocol.SessionArtifacts, String],
  )
  /// The user unfolded every row (`true`) or went back to the first few.
  ShowAll(Bool)
  /// GitHub answered the lookup of the pull request at `url`, asked in
  /// generation `generation`. `Ok(None)` means the address is not a pull
  /// request GitHub knows how to describe.
  Summarized(
    key~ : String,
    generation~ : Int32,
    Result[@protocol.GitPullRequest?, String],
  )
  /// Resolve pull request summaries in bulk (for sidebar badges) on `channel`.
  /// When `force` is false, pull requests already known to be `Merged` are
  /// skipped since merged pull requests do not change state.
  BatchLookup(host~ : @github.GithubHost, urls~ : Array[String], force~ : Bool)
  /// GitHub answered a batch summary request. Failed lookups leave cached
  /// summaries standing.
  BatchSummarized(
    @interop.ConversationIdentity?,
    Result[@protocol.GithubPullRequestSummariesReply, String],
  )
  /// Seed the shared summary cache from another lookup (e.g. checkout PR probe).
  RecordSummary(PullRequest)
}

///|
/// What the overview has of its conversation's attached list.
#derive(Eq)
pub enum Phase {
  /// Nothing has been asked yet.
  Unchecked
  /// A question is out; its answer is `Listed` with the state's serial.
  Checking
  /// The host answered.
  Loaded(Array[@protocol.SessionArtifact])
  /// The host answered, and the question is out again. The last answer stays
  /// up until its replacement arrives, so the overview coming back or another
  /// client's change does not blank the list.
  Reloading(Array[@protocol.SessionArtifact])
  /// The question itself failed: the host could not be reached or could not
  /// read the saved list.
  CheckFailed(String)
}

///|
#derive(Eq)
pub struct State {
  /// The conversation the phase describes; `None` before the overview first
  /// shows.
  conversation : @interop.ConversationIdentity?
  phase : Phase
  /// Counts list questions, so the answer to a superseded one is recognized
  /// and dropped instead of overwriting its successor's.
  serial : Int32
  /// Removals of the conversation's items the host has not answered yet;
  /// their rows stay on show without a second remove button.
  removing : Array[@protocol.SessionArtifact]
  /// Why the last removal for the conversation failed, until the next one
  /// succeeds or the overview moves to another conversation.
  remove_error : String?
  /// Whether the conversation's merged pull requests show their own rows.
  merged_open : Bool
  /// Each attached pull request's lookups, by address.
  lookups : Map[String, Lookup]
  /// Counts the overview's arrivals and the list's changes, the moments every
  /// attached pull request is looked up again.
  generation : Int32
  /// Whether the conversation's card shows every row rather than the first
  /// few; another conversation starts folded back.
  expanded : Bool
}

///|
/// One address's lookups. An address is looked up at most once per
/// generation, and a lookup is answered only while it is still its address's
/// latest.
#derive(Eq)
pub struct Lookup {
  /// The generation the address was last looked up in, answered or not.
  generation : Int32
  /// What GitHub last said about it: absent until a lookup finds a pull
  /// request, cleared when one finds none, and kept when one fails.
  summary : PullRequest?
}

///|
/// What GitHub last said about the pull request at `url`.
fn lookup_key(url : String, owner : @interop.ConversationIdentity?) -> String {
  match owner {
    Some(Cloud(..) as conversation) => conversation.key() + "\n" + url
    _ => url
  }
}

///|
pub fn State::summary(
  self : State,
  url : String,
  owner? : @interop.ConversationIdentity,
) -> PullRequest? {
  self.lookups.get(lookup_key(url, owner)).bind(lookup => lookup.summary)
}

///|
pub fn State::initial() -> State {
  {
    conversation: None,
    phase: Unchecked,
    serial: 0,
    removing: [],
    remove_error: None,
    merged_open: false,
    lookups: {},
    generation: 0,
    expanded: false,
  }
}

///|
/// What there is to show for `conversation`. An answer belongs to the
/// conversation it was asked about: for any other, nothing has been asked.
pub fn State::phase_for(
  self : State,
  conversation : @interop.ConversationIdentity,
) -> Phase {
  if self.conversation == Some(conversation) {
    self.phase
  } else {
    Unchecked
  }
}

///|
pub fn update(
  emit : @cmd.Emit[Msg],
  msg : Msg,
  state : State,
  account? : @protocol.AccountSession,
) -> (@cmd.Cmd, State) {
  match msg {
    // One question at a time per conversation; another conversation's
    // supersedes it. Another client may have changed the list while the
    // overview was away, so every arrival asks, with the last answer on show.
    Opened(conversation) =>
      match state.phase_for(conversation) {
        Checking | Reloading(_) => (@cmd.none, state)
        Loaded(artifacts) =>
          ask(
            emit,
            conversation,
            state.next_generation(),
            waiting=Reloading(artifacts),
            account?,
          )
        Unchecked | CheckFailed(_) =>
          ask(
            emit,
            conversation,
            state.next_generation(),
            waiting=Checking,
            account?,
          )
      }
    // A change to a list the overview is not showing changes nothing here:
    // that conversation is asked about when the overview shows it. For the
    // one it is showing, a question already out may have been answered
    // before the change, so it is superseded rather than awaited.
    Changed(conversation) => {
      guard state.conversation == Some(conversation) else {
        return (@cmd.none, state)
      }
      let waiting = match state.phase {
        Loaded(artifacts) | Reloading(artifacts) => Reloading(artifacts)
        Unchecked | Checking | CheckFailed(_) => Checking
      }
      ask(emit, conversation, state.next_generation(), waiting~, account?)
    }
    Listed(serial~, result) => {
      guard serial == state.serial &&
        state.phase is (Checking | Reloading(_)) &&
        state.conversation is Some(conversation) else {
        return (@cmd.none, state)
      }
      match result {
        Ok(list) =>
          look_up(
            emit,
            conversation,
            list.artifacts,
            { ..state, phase: Loaded(list.artifacts), },
            account?,
          )
        Err(message) => (@cmd.none, { ..state, phase: CheckFailed(message), })
      }
    }
    MergedToggled(conversation) => {
      guard state.conversation == Some(conversation) else {
        return (@cmd.none, state)
      }
      (@cmd.none, { ..state, merged_open: !state.merged_open, })
    }
    Remove(conversation, artifact) =>
      remove(emit, conversation, [artifact], state, account?)
    RemoveAll(conversation, artifacts) =>
      remove(emit, conversation, artifacts, state, account?)
    // The reply is the list as the removal left it, which another client may
    // already have changed again, and an answer still out may predate the
    // removal. Neither is the last word: the list is asked for again, showing
    // what the removal left until the answer arrives.
    Removed(conversation, artifact, result) => {
      guard state.conversation == Some(conversation) else {
        return (@cmd.none, state)
      }
      let removing = state.removing.filter(item => item != artifact)
      match result {
        Ok(list) =>
          ask(
            emit,
            conversation,
            { ..state, removing, remove_error: None, },
            waiting=Reloading(list.artifacts),
            account?,
          )
        Err(message) =>
          (@cmd.none, { ..state, removing, remove_error: Some(message), })
      }
    }
    ShowAll(expanded) => (@cmd.none, { ..state, expanded, })
    // An answer a later lookup of the same address superseded is dropped. A
    // failed lookup keeps what an earlier one found.
    Summarized(key~, generation~, result) => {
      guard state.lookups.get(key) is Some(lookup) &&
        lookup.generation == generation else {
        return (@cmd.none, state)
      }
      match result {
        Ok(found) => {
          let lookups = state.lookups.copy()
          lookups[key] = {
            ..lookup,
            summary: found.bind(PullRequest::from_reply),
          }
          (@cmd.none, { ..state, lookups, })
        }
        Err(_) => (@cmd.none, state)
      }
    }
    BatchLookup(host~, urls~, force~) => {
      let owner = match host {
        Desktop(_) => None
        Cloud(account~, session~, ..) =>
          Some(@interop.Cloud(account~, session~))
      }
      let to_fetch : Array[String] = []
      for url in urls {
        guard !url.is_blank() && !to_fetch.contains(url) else { continue }
        if !force && state.summary(url, owner?) is Some({ state: Merged, .. }) {
          continue
        }
        to_fetch.push(url)
      }
      guard !to_fetch.is_empty() else { return (@cmd.none, state) }
      let cmd = @cmd.attempt(
        result => {
          emit(
            BatchSummarized(owner, result.map_err(@interop.bridge_error_text)),
          )
        },
        () => {
          host.request(@commands.github_pull_request_summaries, {
            urls: to_fetch,
          })
        },
      )
      (cmd, state)
    }
    BatchSummarized(owner, result) =>
      match result {
        Ok(reply) => {
          let lookups = state.lookups.copy()
          let mut changed = false
          for url, pr in reply.pull_requests {
            let key = lookup_key(url, owner)
            guard PullRequest::from_reply(pr) is Some(summary) else { continue }
            let generation = lookups
              .get(key)
              .map(lookup => lookup.generation)
              .unwrap_or(0)
            let next : Lookup = { generation, summary: Some(summary), }
            if lookups.get(key) != Some(next) {
              lookups[key] = next
              changed = true
            }
          }
          if changed {
            (@cmd.none, { ..state, lookups, })
          } else {
            (@cmd.none, state)
          }
        }
        Err(_) => (@cmd.none, state)
      }
    RecordSummary(summary) => {
      let lookups = state.lookups.copy()
      let generation = lookups
        .get(summary.url)
        .map(lookup => lookup.generation)
        .unwrap_or(0)
      let next : Lookup = { generation, summary: Some(summary), }
      if lookups.get(summary.url) == Some(next) {
        return (@cmd.none, state)
      }
      lookups[summary.url] = next
      (@cmd.none, { ..state, lookups, })
    }
  }
}

///|
/// Ask the host to remove each of `artifacts` not already being removed. The
/// host applies each removal to the latest saved list under its own lock, so
/// removals in flight together never undo one another.
fn remove(
  emit : @cmd.Emit[Msg],
  conversation : @interop.ConversationIdentity,
  artifacts : Array[@protocol.SessionArtifact],
  state : State,
  account? : @protocol.AccountSession,
) -> (@cmd.Cmd, State) {
  guard state.conversation == Some(conversation) else {
    return (@cmd.none, state)
  }
  let removing = state.removing.copy()
  let commands : Array[@cmd.Cmd] = []
  for artifact in artifacts {
    guard !removing.contains(artifact) else { continue }
    removing.push(artifact)
    commands.push(
      @cmd.attempt(
        result => {
          emit(
            Removed(
              conversation,
              artifact,
              result.map_err(@interop.bridge_error_text),
            ),
          )
        },
        () => {
          match conversation {
            Host(key) =>
              @interop.bridge_request(
                key.channel,
                @commands.session_artifacts_remove,
                { session: key.session, artifact, },
              )
            Cloud(..) =>
              @json.from_json(
                cloud_request(
                  conversation,
                  account,
                  "artifacts",
                  Delete,
                  body=artifact.to_json(),
                ),
              )
          }
        },
      ),
    )
  }
  guard !commands.is_empty() else { return (@cmd.none, state) }
  (@cmd.batch(commands), { ..state, removing, })
}

///|
fn State::next_generation(self : State) -> State {
  { ..self, generation: self.generation + 1, }
}

///|
/// Look up each attached pull request in `artifacts` that this generation has
/// not looked up yet, through the host on `channel`.
fn look_up(
  emit : @cmd.Emit[Msg],
  conversation : @interop.ConversationIdentity,
  artifacts : Array[@protocol.SessionArtifact],
  state : State,
  account? : @protocol.AccountSession,
) -> (@cmd.Cmd, State) {
  let generation = state.generation
  let lookups = state.lookups.copy()
  let commands : Array[@cmd.Cmd] = []
  for artifact in artifacts {
    guard artifact.type_ is PullRequest else { continue }
    let url = artifact.url
    let key = lookup_key(url, Some(conversation))
    // A new lookup keeps what the last one found until it answers.
    let summary = match lookups.get(key) {
      Some(lookup) if lookup.generation == generation => continue
      Some(lookup) => lookup.summary
      None => None
    }
    lookups[key] = { generation, summary, }
    commands.push(
      @cmd.attempt(
        result => {
          emit(
            Summarized(
              key~,
              generation~,
              result
              .map((reply : @protocol.GithubPullRequestSummaryReply) => {
                reply.pull_request
              })
              .map_err(@interop.bridge_error_text),
            ),
          )
        },
        () => {
          match conversation {
            Host(key) =>
              @interop.bridge_request(
                key.channel,
                @commands.github_pull_request_summary,
                { url, },
              )
            Cloud(..) =>
              @json.from_json(
                cloud_request(
                  conversation,
                  account,
                  "github/github.pull_request_summary",
                  Post,
                  body={ "url": url },
                ),
              )
          }
        },
      ),
    )
  }
  (@cmd.batch(commands), { ..state, lookups, })
}

///|
/// Ask the host for `conversation`'s list, showing `waiting` until it answers.
/// A conversation the state did not describe starts with no removals of its
/// own and its merged pull requests folded.
fn ask(
  emit : @cmd.Emit[Msg],
  conversation : @interop.ConversationIdentity,
  state : State,
  waiting~ : Phase,
  account? : @protocol.AccountSession,
) -> (@cmd.Cmd, State) {
  let serial = state.serial + 1
  let cmd = @cmd.attempt(
    result => emit(Listed(serial~, result.map_err(@interop.bridge_error_text))),
    () => {
      match conversation {
        Host(key) =>
          @interop.bridge_request(
            key.channel,
            @commands.session_artifacts_list,
            { session: key.session, },
          )
        Cloud(..) =>
          @json.from_json(
            cloud_request(conversation, account, "artifacts", Get),
          )
      }
    },
  )
  let state = if state.conversation == Some(conversation) {
    state
  } else {
    {
      ..state,
      removing: [],
      remove_error: None,
      merged_open: false,
      expanded: false,
    }
  }
  (cmd, { ..state, conversation: Some(conversation), phase: waiting, serial, })
}

///|
/// An unrecognized state is a host speaking a vocabulary this build does not
/// know; the row then reads as the bare address rather than misreporting
/// whether the work has landed.
fn PullRequest::from_reply(reply : @protocol.GitPullRequest) -> PullRequest? {
  let state : PullRequestState = match reply.state {
    "open" if reply.draft => Draft
    "open" => Open
    "merged" => Merged
    "closed" => Closed
    _ => return None
  }
  Some({
    number: reply.number,
    title: reply.title,
    state,
    url: reply.url,
    additions: reply.additions,
    deletions: reply.deletions,
    checks: reply.checks.map(checks => {
      passed: checks.passed,
      failed: checks.failed,
      pending: checks.pending,
    }),
  })
}

///|
/// What GitHub last said about `artifact`, when it is a pull request.
fn State::summary_of(
  self : State,
  artifact : @protocol.SessionArtifact,
  owner? : @interop.ConversationIdentity,
) -> PullRequest? {
  guard artifact.type_ is PullRequest else { return None }
  self.summary(artifact.url, owner?)
}

///|
async fn cloud_request(
  owner : @interop.ConversationIdentity,
  account : @protocol.AccountSession?,
  path : String,
  method_ : @http.RequestMethod,
  body? : Json,
) -> Json {
  guard owner is Cloud(account=id, session~) &&
    account is Some(auth) &&
    auth.user.user_id == id else {
    fail("Cloud account changed")
  }
  @cloud_client.request(
    @cloud_client.cloud_origin,
    "/v1/sessions/\{@uri.encode_component(session)}/" + path,
    method_,
    token=auth.token,
    body?,
  )
}
