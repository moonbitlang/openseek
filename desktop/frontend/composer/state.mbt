///|
/// Which provider owns the visible completion token.
#derive(Eq)
priv enum CompletionKind {
  SlashCommands(Trigger)
  SkillMentions
  Symbols
  Files
}

///|
/// One completion row and the payload applied when it is accepted.
#derive(Eq)
priv struct CompletionItem {
  label : String
  choice : CompletionChoice
}

///|
#derive(Eq)
priv enum CompletionChoice {
  PrepareCommand(String)
  RunCommand(String, detail~ : String)
  OpenModel(ModelSelect)
  OpenEffort(ReasoningSelect)
  OpenApproval(ApprovalSelect)
  OpenNativePicker(NativePicker)
  AddMention(Mention, detail~ : String)
}

///|
fn CompletionChoice::detail(
  self : CompletionChoice,
  locale : @i18n.Locale,
) -> String {
  match self {
    PrepareCommand(detail) | RunCommand(_, detail~) | AddMention(_, detail~) =>
      detail
    OpenModel(_) | OpenNativePicker(ModelPicker) => ui(locale, ModelLabel)
    OpenEffort(_) | OpenNativePicker(EffortPicker) =>
      ui(locale, ReasoningEffort)
    OpenApproval(_) => ui(locale, ApprovalMode)
  }
}

///|
/// The open completion menu for one local composer entry.
#derive(Eq)
priv struct Completion {
  kind : CompletionKind
  menu : Menu[CompletionItem]
}

///|
/// Results from the last workspace-symbol request. Owner, root, and query are
/// all part of the cache identity so navigation cannot reuse stale rows.
#derive(Eq)
priv struct SymbolCache {
  owner : @interop.ConversationIdentity?
  root : @common.Uri?
  query : String
  items : Array[CompletionItem]
}

///|
fn SymbolCache::SymbolCache() -> SymbolCache {
  { owner: None, root: None, query: "", items: [], }
}

///|
fn CompletionItem::slash_commands(
  commands : Array[SlashCommand],
) -> Array[CompletionItem] {
  commands.map(command => {
    label: command.label,
    choice: if command.prompt is Some(_) || command.command == "feedback" {
      PrepareCommand(command.detail)
    } else {
      RunCommand(command.command, detail=command.detail)
    },
  })
}

///|
fn Entry::slash_completion(
  self : Entry,
  input : Input,
  trigger : Trigger,
  selected? : String,
) -> Completion {
  let items = CompletionItem::slash_commands(input.slash_commands)
  if input.toolbar_commands != NoPickers {
    for status in input.presentation.status {
      items.push(
        match self.effective_status(status) {
          ModelStatus(control) if !control.disabled =>
            {
              label: "/model",
              choice: if input.toolbar_commands is NativePickers {
                OpenNativePicker(ModelPicker)
              } else {
                OpenModel(control)
              },
            }
          ReasoningStatus(control) if !control.disabled =>
            {
              label: "/effort",
              choice: if input.toolbar_commands is NativePickers {
                OpenNativePicker(EffortPicker)
              } else {
                OpenEffort(control)
              },
            }
          ApprovalStatus(control) if control.enabled &&
            input.toolbar_commands is DesktopPickers =>
            { label: "/permissions", choice: OpenApproval(control), }
          _ => continue
        },
      )
    }
  }
  let items = items.filter(item => trigger.matches([item.label]))
  let menu = Menu(
    items,
    loading=false,
    draft_without_token=trigger.draft_without_token(),
  )
  let index = selected
    .bind(label => items.search_by(item => item.label == label))
    .unwrap_or(0)
  { kind: SlashCommands(trigger), menu: { ..menu, selected: index, }, }
}

///|
fn CompletionKind::of_trigger(trigger : Trigger) -> CompletionKind? {
  match trigger.marker() {
    "/" => Some(SlashCommands(trigger))
    "$" => Some(SkillMentions)
    "#" => Some(Symbols)
    "@" => Some(Files)
    _ => None
  }
}

///|
fn CompletionItem::from_symbol(symbol : @symbols.Symbol) -> CompletionItem {
  let location = if symbol.path.is_empty() {
    ""
  } else {
    "\{symbol.path}:\{symbol.range.start_line_number}"
  }
  let detail = if symbol.container is Some(container) && !container.is_empty() {
    if location.is_empty() {
      container
    } else {
      "\{container} · \{location}"
    }
  } else {
    location
  }
  {
    label: symbol.name,
    choice: AddMention(
      {
        ref_: @mention_context.Symbol(
          name=symbol.name,
          file=symbol.path,
          line=if symbol.path.is_empty() {
            0
          } else {
            symbol.range.start_line_number
          },
        ),
        range: if symbol.path.is_empty() {
          None
        } else {
          Some(symbol.range)
        },
      },
      detail~,
    ),
  }
}

///|
/// Append a chip copy-on-write unless an equal durable reference is already
/// present.
pub fn Draft::with_mention(self : Draft, mention : Mention) -> Draft {
  for existing in self.mentions {
    if existing.ref_ == mention.ref_ {
      return self
    }
  }
  let mentions = self.mentions.copy()
  mentions.push(mention)
  { ..self, mentions, }
}

///|
/// The shell command a draft holds, or `None` when it is an ordinary prompt.
///
/// Shell mode is a property of the draft itself rather than separate composer
/// state: in a conversation that offers it, a draft whose text begins with `!`
/// and carries no chips or images is a command — the TUI's `!` mode. The mode
/// therefore survives navigation and draft recovery with the text, and
/// deleting the `!` leaves it. Goal editing never is.
fn Input::shell_command(self : Input, entry : Entry, draft? : Draft) -> String? {
  let draft = draft.unwrap_or(entry.draft)
  guard entry.attachment_requests.is_empty() &&
    self.shell is (ShellAvailable | ShellUnavailable) &&
    self.goal.draft is None &&
    draft.mentions.is_empty() &&
    draft.images.is_empty() &&
    draft.task is [.. "!", .. command] else {
    return None
  }
  Some(command.to_owned())
}

///|
/// Consume one separator, preserving every character of the user's message.
fn Input::feedback_message(self : Input, draft : Draft) -> String? {
  guard self.goal.draft is None &&
    self.slash_commands.any(command => command.command == "feedback") else {
    return None
  }
  feedback_body(draft.task)
}

///|
fn feedback_body(task : String) -> String? {
  guard task.strip_prefix("/feedback") is Some(rest) else { return None }
  match rest {
    "" => Some("")
    [' ' | '\t' | '\n' | '\r', .. message] => Some(message.to_owned())
    _ => None
  }
}

///|
/// The draft as sent: one that is a prompt command's label, optionally
/// followed by text, becomes that command's prompt followed by the text.
fn Input::expanded(self : Input, draft : Draft) -> Draft {
  for command in self.slash_commands {
    guard command.prompt is Some(prompt) &&
      draft.task.strip_prefix(command.label) is Some(rest) &&
      rest is ("" | [' ' | '\n', ..]) else {
      continue
    }
    let rest = rest.trim()
    let task = if rest.is_empty() { prompt } else { "\{prompt} \{rest}" }
    return { ..draft, task, }
  }
  draft
}

///|
/// Encode the typed text and chips into the durable prompt sent to the engine.
pub fn Draft::prompt(self : Draft) -> String {
  @mention_context.encode(self.mentions.map(mention => mention.ref_), self.task)
}

///|
pub fn Draft::without_mention(self : Draft, index : Int32) -> Draft {
  guard self.mentions.get(index) is Some(_) else { return self }
  let mentions = self.mentions.copy()
  ignore(mentions.remove(index))
  { ..self, mentions, }
}

///|
/// Three-way merge a root-authored recovery snapshot with newer local typing.
fn Draft::reconciled(self : Draft, source~ : Draft, incoming~ : Draft) -> Draft {
  let task = if incoming.task == source.task {
    self.task
  } else if self.task == source.task || self.task.is_empty() {
    incoming.task
  } else if incoming.task.is_empty() || incoming.task == self.task {
    self.task
  } else {
    "\{incoming.task}\n\n\{self.task}"
  }
  let mentions = if incoming.mentions == source.mentions {
    self.mentions
  } else if self.mentions == source.mentions {
    incoming.mentions
  } else {
    let mut merged : Draft = {
      ..self,
      task,
      mentions: self.mentions.filter(mention => {
        !(mention.ref_ is @mention_context.ReviewChanges(_)) &&
        (
          !source.mentions.contains(mention) ||
          incoming.mentions.contains(mention)
        )
      }),
    }
    for mention in incoming.mentions {
      if mention.ref_ is @mention_context.ReviewChanges(_) {
        merged = merged.with_mention(mention)
      }
    }
    for mention in incoming.mentions {
      let externally_added = source.mentions.all(existing => {
        existing.ref_ != mention.ref_
      })
      if externally_added {
        merged = merged.with_mention(mention)
      }
    }
    merged.mentions
  }
  let images = if incoming.images == source.images {
    self.images
  } else if self.images == source.images {
    incoming.images
  } else {
    let images = self.images.copy()
    let retained = incoming.images.copy()
    for image in source.images {
      // Remove each acknowledged occurrence once: adding the same image
      // again while its first copy is sending still creates a new draft.
      match retained.search_by(existing => existing == image) {
        Some(index) => ignore(retained.remove(index))
        None =>
          if images.search_by(existing => existing == image) is Some(index) {
            ignore(images.remove(index))
          }
      }
    }
    [
      ..images,
      ..incoming.images.filter(image => {
        !source.images.contains(image) && !self.images.contains(image)
      }),
    ]
  }
  { task, mentions, images, }
}

///|
fn FileIndex::epoch(self : FileIndex) -> Int32 {
  match self {
    FileIndexEmpty(epoch~)
    | FileIndexLoading(epoch~)
    | FileIndexReady(epoch~, ..)
    | FileIndexFailed(epoch~) => epoch
  }
}

///|
fn FileIndex::needs_start(self : FileIndex) -> Bool {
  self is (FileIndexEmpty(..) | FileIndexFailed(..))
}

///|
fn FileIndex::loading(self : FileIndex, can_index : Bool) -> Bool {
  match self {
    FileIndexEmpty(..) | FileIndexLoading(..) => can_index
    FileIndexReady(truncated=true, ..) => true
    FileIndexFailed(..) | FileIndexReady(truncated=false, ..) => false
  }
}

///|
/// Rank the root-owned file candidates for the local draft without copying
/// that draft into the root Model.
fn Input::completion_files(
  self : Input,
  text : String,
) -> (Array[@files.Match], Bool) {
  guard Trigger::parse(text, inline_markers="$#@") is Some(trigger) &&
    trigger.marker() == "@" else {
    return ([], false)
  }
  (
    @files.Search(self.file_candidates, [], None).rank(trigger.query()),
    self.file_index.loading(self.root() is Some(_)),
  )
}

///|
/// Build the completion menu from the local draft and root-supplied providers.
fn Entry::completion_for(
  self : Entry,
  input : Input,
  text : String,
  symbols : SymbolCache,
  files~ : Array[@files.Match] = [],
  files_loading~ : Bool = false,
) -> Completion? {
  guard Trigger::parse(text, inline_markers="$#@") is Some(trigger) &&
    CompletionKind::of_trigger(trigger) is Some(kind) else {
    return None
  }
  match kind {
    SlashCommands(trigger) => Some(self.slash_completion(input, trigger))
    SkillMentions => {
      let items = [
        for installation in input.installed_skills if installation.enabled &&
        trigger.matches([
          installation.skill.name,
          installation.skill.description,
        ]) => {
          let skill = installation.skill
          CompletionItem::{
            label: "$\{skill.name}",
            choice: AddMention(
              {
                ref_: @mention_context.Skill(name=skill.name.trim().to_owned()),
                range: None,
              },
              detail=skill.description,
            ),
          }
        }
      ]
      if items.is_empty() {
        None
      } else {
        Some({
          kind,
          menu: Menu(
            items,
            loading=false,
            draft_without_token=trigger.draft_without_token(),
          ),
        })
      }
    }
    Symbols => {
      let root = input.root()
      guard root is Some(_) &&
        (self.owner is Host(_) || input.cloud_access is Some(_)) else {
        return None
      }
      let items = symbols.items.filter(item => {
        item.choice is AddMention(_, detail~) &&
        trigger.matches([item.label, detail])
      })
      Some({
        kind: Symbols,
        menu: Menu(
          items,
          loading=symbols.owner != Some(self.owner) ||
            symbols.root != root ||
            symbols.query != trigger.query(),
          draft_without_token=trigger.draft_without_token(),
        ),
      })
    }
    Files => {
      guard input.root() is Some(_) else { return None }
      let items = files.map(file => CompletionItem::{
        label: file.name,
        choice: AddMention(
          { ref_: @mention_context.File(path=file.path.0), range: None, },
          detail=file.path.0,
        ),
      })
      Some({
        kind: Files,
        menu: Menu(
          items,
          loading=files_loading,
          draft_without_token=trigger.draft_without_token(),
        ),
      })
    }
  }
}

///|
/// Replace the live search selection while retaining unrelated mentions.
/// The draft holds at most one semantic mention: the selection currently
/// shown in the Search explorer.
pub fn Draft::with_semantic_selection(
  self : Draft,
  reference : @mention_context.SemanticSearchReference?,
) -> Draft {
  let mentions = self.mentions.filter(mention => {
    !(mention.ref_
    is (@mention_context.SemanticSearch(_)
    | @mention_context.SemanticSearchArtifact(_)))
  })
  if reference is Some(reference) {
    mentions.push({
      ref_: @mention_context.SemanticSearch(reference),
      range: None,
    })
  }
  { ..self, mentions, }
}

///|
/// Keep each explicitly accepted Office quotation. Accepting the same payload
/// again is idempotent; None clears Office quotations without changing others.
pub fn Draft::with_office_selection(
  self : Draft,
  materialized : String?,
) -> Draft {
  let mentions = match materialized {
    None =>
      self.mentions.filter(mention => {
        !(mention.ref_ is @mention_context.OfficeSelection(_))
      })
    Some(materialized) => {
      let ref_ = @mention_context.OfficeSelection(materialized~)
      if self.mentions.any(mention => mention.ref_ == ref_) {
        return self
      }
      let mentions = self.mentions.copy()
      mentions.push({ ref_, range: None, })
      mentions
    }
  }
  { ..self, mentions, }
}

///|
/// Review selections are root-authored, just like editor feedback. Ordinary
/// local chips keep their exact selection ranges while these are reconciled.
pub fn Draft::with_review_changes(
  self : Draft,
  selection : @mention_context.ReviewChanges,
  adding~ : Bool,
) -> Draft {
  let refs = @mention_context.with_review_changes(
    self.mentions.map(mention => mention.ref_),
    selection,
    adding~,
  )
  {
    ..self,
    mentions: refs.map(ref_ => {
      match self.mentions.search_by(mention => mention.ref_ == ref_) {
        Some(index) => self.mentions[index]
        None => { ref_, range: None, }
      }
    }),
  }
}
