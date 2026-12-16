///|
/// One renderer-private key for a direct child of `#stream`.
#derive(Eq)
priv struct TranscriptRenderKey {
  value : String
}

///|
fn TranscriptRenderKey::wire(self : TranscriptRenderKey) -> String {
  self.value
}

///|
fn TranscriptRenderKey::row(identity : String) -> TranscriptRenderKey {
  { value: "row\u{0}\{identity}", }
}

///|
/// The response still streaming, keyed by its run: a new run gets a fresh
/// node, and the durable commit that lands it replaces this one.
fn TranscriptRenderKey::live(identity : String) -> TranscriptRenderKey {
  { value: "live\u{0}\{identity}", }
}

///|
fn TranscriptRenderKey::empty() -> TranscriptRenderKey {
  { value: "empty", }
}

///|
fn empty_transcript_view(
  locale~ : @i18n.Locale = English,
  input : EmptyContent,
) -> @html.Html {
  ignore(input)
  @html.div(class="empty", [
    @html.div(class="empty-badge", [@icons.icon(@icons.icon_logo)]),
    @html.h2(class="empty-title", ui(locale, WhatBuild)),
  ])
}

///|
/// Bind the parent-owned effects only while rendering. The empty block itself
/// remains pure and comparable.
fn EmptyContent::render(
  locale~ : @i18n.Locale = English,
  self : EmptyContent,
  actions : Actions,
) -> @html.Html {
  ignore(actions)
  empty_transcript_view(locale~, self)
}

///|
/// One renderer-private key for a direct child of `#transcript`.
#derive(Eq)
priv struct TranscriptSectionKey {
  value : String
}

///|
fn TranscriptSectionKey::wire(self : TranscriptSectionKey) -> String {
  self.value
}

///|
/// A stream is scoped by both channel and session because separate devices
/// may legitimately use the same session id.
fn TranscriptSectionKey::stream(input : Input) -> TranscriptSectionKey {
  {
    value: "stream\u{0}\{input.source.wire()}\u{0}\{input.focused.map_or(input.identity, channel => channel.uri_authority())}\u{0}\{input.active_session}",
  }
}

///|
fn TranscriptSectionKey::jump_latest() -> TranscriptSectionKey {
  { value: "jump-latest", }
}

///|
fn Source::assistant_name(self : Source) -> String {
  match self {
    OpenSeek => "OpenSeek"
  }
}

///|
/// The session a sub-run tool card links its child transcript under, or
/// `None` when this transcript can hold no sub-run.
///
/// Only OpenSeek writes `<parent>-sr-N` child records; a Codex or legacy
/// transcript with a coincidentally-shaped brief must not be given a link to a
/// session that does not exist. An unsaved conversation has no parent id to
/// hang a child off, and `subrun_child_session` rejects the empty parent.
fn Input::subrun_parent(self : Input) -> String? {
  Some(self.active_session)
}

///|
/// One direct child of `#stream`, as the data its Html is a function of. The
/// callbacks a rendered block needs are supplied at render time rather than
/// stored, so blocks compare by value: the component recomputes a block's
/// Html only when the block itself changed, and a streaming delta leaves every
/// settled row's Html untouched.
#derive(Eq)
priv struct Block {
  /// The stream the block belongs to. It is part of the block's branch
  /// identity so a conversation switch never continues another conversation's
  /// branch, even where durable sequence numbers coincide.
  stream : TranscriptSectionKey
  key : TranscriptRenderKey
  content : BlockContent
}

///|
/// The empty block's pure rendering inputs. Keeping these values in the block
/// lets `assoc_by` update only this branch when the menu opens or its query
/// changes, while the stable branch key preserves its DOM and input focus.
#derive(Eq)
priv struct EmptyContent {
  project_label : String?
  current_project : @common.Uri?
  projects : Array[ProjectChoice]
  can_choose_project : Bool
  project_menu_open : Bool
  project_query : String
}

///|
fn Input::empty_content(self : Input) -> EmptyContent {
  {
    project_label: self.project_label,
    current_project: self.current_project,
    projects: self.projects,
    can_choose_project: self.can_choose_project,
    project_menu_open: self.project_menu_open,
    project_query: self.project_query,
  }
}

///|
#derive(Eq)
priv enum BlockContent {
  Minimal(MinimalContent)
  /// Nothing to show: no durable items and nothing streaming.
  Empty(EmptyContent)
  /// One transcript item. `step_label` is the ordinal an OpenSeek provider
  /// response carries ("#3"); `anchor` is a user turn's overview anchor;
  /// `subrun_parent` is the session a sub-run tool card links its child
  /// transcript under, when this transcript can hold one.
  Item(
    item~ : @transcript.TranscriptItem,
    anchor~ : String?,
    step_label~ : String?,
    assistant_name~ : String,
    subrun_parent~ : String?,
    wait_labels~ : Map[Int32, String],
    fork~ : ForkAction?,
    edit~ : UserEditAction?,
  )
  /// The key distinguishes live output in a producer-owned row from a
  /// provisional tail that has not been associated with a transcript item.
  Live(
    prose~ : String?,
    reasoning~ : String?,
    reasoning_complete~ : Bool,
    step_label~ : String?,
    assistant_name~ : String,
  )
}

///|
/// Notices do not consume a new chat's project-selection surface.
fn Input::has_draft_notices(self : Input) -> Bool {
  self.can_choose_project &&
  !self.items.is_empty() &&
  self.items.all(row => row.item.kind is Failure(_)) &&
  self.streaming_reasoning is None &&
  self.streaming_response is None
}

///|
/// The direct children of `#stream` in display order. Vector order determines
/// visual order; the keys only determine node identity.
fn stream_blocks(input : Input) -> @vector.Vector[Block] {
  if input.minimal {
    return input.minimal_blocks()
  }
  let stream = TranscriptSectionKey::stream(input)
  guard !input.items.is_empty() ||
    input.streaming_reasoning is Some(_) ||
    input.streaming_response is Some(_) else {
    return @vector.singleton({
      stream,
      key: TranscriptRenderKey::empty(),
      content: Empty(input.empty_content()),
    })
  }
  let assistant_name = input.source.assistant_name()
  let subrun_parent = input.subrun_parent()
  let blocks : Array[Block] = []
  // An opening failure is not a sent conversation: retain the title picker
  // alongside the notice so the same draft can retry or choose another root.
  if input.has_draft_notices() {
    blocks.push({
      stream,
      key: TranscriptRenderKey::empty(),
      content: Empty(input.empty_content()),
    })
  }
  // OpenSeek numbers its model steps: every provider response that is not a
  // checkpoint replay is one. Codex and legacy items carry no ordinal.
  let descriptions : Map[String, String] = Map([])
  let mut steps = 0
  for index, row in input.items {
    let item = row.item
    let step_label = if input.source is OpenSeek &&
      item.kind is Assistant(replay=false, ..) {
      steps += 1
      Some("#\{steps}")
    } else {
      None
    }
    let content = match item.kind {
      Assistant(prose=Some(prose), ..) if row.streaming =>
        Live(
          prose=Some(prose),
          reasoning=None,
          reasoning_complete=true,
          step_label~,
          assistant_name~,
        )
      _ =>
        Item(
          item~,
          fork=input.fork_action(item),
          edit=input.user_edit_action(item),
          anchor=if item.kind is User(..) {
            Some(@transcript_overview.TurnKey::of(item, index~).anchor())
          } else {
            None
          },
          step_label~,
          assistant_name~,
          subrun_parent~,
          wait_labels=job_wait_labels(locale=input.locale, item, descriptions),
        )
    }
    blocks.push({
      stream,
      key: TranscriptRenderKey::row(row.identity),
      content,
    })
  }
  if input.streaming_reasoning is Some(_) || input.streaming_response is Some(_) {
    blocks.push({
      stream,
      key: TranscriptRenderKey::live(input.streaming_identity),
      content: Live(
        prose=input.streaming_response,
        reasoning=input.streaming_reasoning,
        reasoning_complete=input.reasoning_complete,
        step_label=if input.source is OpenSeek {
          Some("#\{steps + 1}")
        } else {
          None
        },
        assistant_name~,
      ),
    })
  }
  @vector.from_array(blocks)
}

///|
/// The identity of the block's memoized branch: its stream, then its key.
fn Block::branch_key(self : Block) -> String {
  "\{self.stream.wire()}\u{0}\{self.key.wire()}"
}

///|
fn Block::has_live_minimal_process(self : Block) -> Bool {
  match self.content {
    Minimal(content) => content.has_live_process()
    _ => false
  }
}

///|
/// The block's Html. The parent's actions are captured by the component and
/// passed through here; a block never stores them.
fn Block::render(
  locale~ : @i18n.Locale = English,
  self : Block,
  actions : Actions,
  clock_ms~ : Double = 0.0,
  content_version~ : Int32 = 0,
  live_version~ : Int32 = 0,
  changes? : @review_changes.Control,
  editor? : @html.Html,
  begin_edit~ : @cmd.Cmd,
  user_markdown~ : UserMarkdown,
  artifact_view? : (@workspace_file_ref.WorkspaceFileRef) -> @html.Html,
) -> @html.Html {
  let on_open = path => (actions.open)(path)
  match self.content {
    Empty(empty) => empty.render(locale~, actions)
    Minimal(content) =>
      content.render(
        locale~,
        actions,
        clock_ms~,
        content_version~,
        live_version~,
        artifact_view?,
      )
    Item(
      item~,
      anchor~,
      step_label~,
      assistant_name~,
      subrun_parent~,
      wait_labels~,
      fork~,
      edit~,
    ) =>
      transcript_item_view(
        artifact_view?,
        locale~,
        item,
        on_open,
        wait_labels~,
        fork?=fork.map(value => value.render(locale~, actions.fork)),
        edit?=edit.map(value => value.render(locale~, begin_edit)),
        editor?,
        anchor?,
        changes?,
        user_markdown~,
        on_jump=target => (actions.jump)(target),
        assistant_name~,
        step_label?,
        subrun?=subrun_parent.map(parent => SubrunLink::{
          parent,
          open: session => (actions.open_session)(session),
        }),
      )
    Live(prose~, reasoning~, reasoning_complete~, step_label~, assistant_name~) =>
      assistant_view(
        artifact_view?,
        locale~,
        on_open,
        prose?,
        reasoning?,
        step_label?,
        assistant_name~,
        live=true,
        reasoning_complete~,
      )
  }
}

///|
/// The rendered blocks as Rabbita's keyed children of `#stream`: map
/// insertion order is the display order, and a key pairs a block's node with
/// its own element while its siblings move, appear, or leave.
fn keyed_stream(
  rendered : @vector.Vector[(String, @html.Html)],
  run_status : @html.Html?,
) -> Map[String, @html.Html] {
  let children : Map[String, @html.Html] = Map([])
  for pair in rendered {
    children[pair.0] = pair.1
  }
  if run_status is Some(row) {
    children["run-status"] = row
  }
  children
}

///|
/// Build the left-gutter conversation overview rail rendered as a non-scrolling
/// overlay sibling of `#transcript` inside `.transcript-stage`.
fn overview_rail(
  locale~ : @i18n.Locale = English,
  input : Input,
  overview~ : @transcript_overview.State,
  overview_emit~ : @cmd.Emit[@transcript_overview.Msg],
) -> @html.Html {
  let visible_items = input.items.map(row => row.item)
  @transcript_overview.rail(
    locale~,
    @transcript_overview.entries(visible_items, minimal=input.minimal, display=text => {
      if @command_context.parse(text) is Some(shell) {
        return "$ \{shell.command}"
      }
      match @mention_context.parse(text) {
        Some(message) => message.display_text()
        None => text
      }
    }),
    overview,
    overview_emit,
    clock=ms => clock_label(locale~, ms),
  )
}

///|
/// The keyed direct children of `#transcript`. The stream key includes channel
/// and session, so switching conversations replaces the entire stream instead
/// of reusing rows whose durable sequence numbers happen to match.
fn section_children(
  locale~ : @i18n.Locale = English,
  input : Input,
  stream~ : Map[String, @html.Html],
  pinned~ : Bool,
  on_jump_latest~ : @cmd.Cmd,
  native_jump_token? : String,
) -> Map[String, @html.Html] {
  let children : Map[String, @html.Html] = Map([])
  if input.loading_older_history {
    children.set(
      "older-history",
      @html.div(
        class="transcript-loading-older",
        attrs=@html.Attrs::build().role("status"),
        ui(locale, LoadingOlderHistory),
      ),
    )
  }
  children.set(
    TranscriptSectionKey::stream(input).wire(),
    @html.div(id="stream", class="stream", stream),
  )
  // Reading history unpins auto-follow (see `watch_transcript_scroll`); the
  // floating button is the way back to the live tail. Sticky inside the
  // scroller with zero height, so it never adds scroll length.
  if !pinned && !@mobile_shell.owns(Transcript) {
    children.set(
      TranscriptSectionKey::jump_latest().wire(),
      @html.div(class="jump-latest-wrap", [
        @html.button(
          class="jump-latest",
          attrs?=native_jump_token.map(token => {
            @html.Attrs::build().data_set("native-transcript-jump", token)
          }),
          type_="button",
          title=ui(locale, JumpLatest),
          on_click=on_jump_latest,
          @icons.icon(@icons.icon_arrow_down),
        ),
      ]),
    )
  }
  children
}
