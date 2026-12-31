// The file-editor subsystem: the editor side-panel's state and messages,
// extracted from the main frontend package so the panel owns its own
// update/view loop. The main package wraps `Msg` in one root variant and
// delegates to `update`/`sync`/`panel_view`, passing the active
// conversation's identity in as `Ctx` — this package never sees the app
// model.

///|
/// One entry of the file panel's tree: a file or directory directly inside
/// some listed directory. `path` is relative to the conversation's workspace
/// ("" being the root), the key the host's `read_directory` / `read_file` ops
/// take.
#derive(Eq)
pub struct FileEntry {
  name : String
  path : @pathx.Relative
  is_dir : Bool
}

///|
/// A decoded `read_file` reply. Withheld files are their own cases — the
/// wording of their notices is this side's business. The file's address is
/// the document key the read was issued for, so the reply carries none.
pub(all) enum FileContent {
  Binary
  Oversized
  // Office packages are returned as base64 because the host's text editor
  // contract cannot carry ZIP bytes in a String. The renderer consumes them
  // for `.docx`, `.xlsx`, and `.pdf` files.
  Office(data_base64~ : String, media_type~ : String, sig~ : String)
  Raster(url~ : String, sig~ : String)
  // `sig` is the file's mtime signature, stat'ed by the host from the same
  // handle it read — the baseline `stat_files` results are compared against.
  Content(content~ : String, sig~ : String)
}

///|
/// Where one open tab's document stands. Content lives on the tab (not in
/// the viewer) so switching tabs redisplays instantly without a host
/// round-trip; the withheld and deleted cases keep their own notices.
#derive(Eq)
pub(all) enum TabState {
  // A `read_file` is in flight (just opened, restored after a conversation
  // switch, or reloading after a disk change).
  TabLoading
  // `sig` is the loaded content's mtime signature; a differing `stat_files`
  // result means the file changed on disk. Withheld tabs carry no baseline
  // (their replies have none), so they only refresh on an explicit re-open —
  // but deletion still shows, since that compares against `""`, not a
  // baseline.
  TabLoaded(content~ : String, sig~ : String)
  // A read-only Office surface rendered from the original package bytes.
  TabOffice(document~ : @office_viewer.RenderedDocument, sig~ : String)
  // PDF.js owns rendering after the surface is mounted. Keep the original
  // bytes and the runtime state on this tab; other tabs never receive events
  // from its asynchronous loader.
  TabPdf(document~ : PdfDocument, sig~ : String)
  TabImage(url~ : String, sig~ : String)
  TabBinary
  TabOversized
  // The host could not read this file. Unlike `TabDeleted`, this keeps the
  // failure reason without guessing whether the cause was removal,
  // permissions, or a transient filesystem error.
  TabReadFailed(Failure)
  // Git proved that the path is not an ordinary file the editor may open
  // (currently a symlink, submodule, or directory). Keep the tab as a bookmark
  // without retaining source that belonged to an earlier regular file.
  TabUnavailable(String)
  // The file vanished from disk while open. The tab stays — its name is the
  // user's bookmark — showing a notice until the file reappears or the tab
  // is closed.
  TabDeleted
}

///|
/// The Git baseline attached to a document opened from Changes. Ordinary file
/// opens carry `None`; review opens start at `ReviewLoading` and settle to one
/// of the typed `git.original_file` outcomes. Keeping this on the document
/// makes a tab switch restore the same review without another host round-trip.
#derive(Eq)
pub(all) enum ReviewBaseline {
  ReviewLoading
  ReviewContent(String)
  // A legitimate empty baseline: added/untracked files and unborn HEAD.
  ReviewMissing
  ReviewBinary
  ReviewOversized
  ReviewFailed(String)
}

///|
/// The per-tab review presentation. Source mode keeps the selected code or
/// Markdown surface; full-diff mode shows the context-bounded source comparison
/// in the separately selected side-by-side or inline layout.
#derive(Eq)
pub(all) enum ReviewViewMode {
  ReviewSource
  ReviewDiff
}

///|
/// The presentation selected for an ordinary generated MoonBit interface.
/// Source is the default and the UML diagram is shown on request. Diff/review
/// and positioned navigation ignore this preference and keep the source
/// surface.
#derive(Eq)
pub(all) enum MbtiViewMode {
  MbtiDiagram
  MbtiSource
}

///|
/// The presentation selected for an ordinary Markdown file. Rendered is the
/// default; Source shows the same text, coloured as Markdown, in the code
/// Viewer. Diff/review and historical comparisons ignore this preference.
#derive(Eq)
pub(all) enum MarkdownViewMode {
  MarkdownRendered
  MarkdownSource
}

///|
/// The presentation selected for an ordinary `moon.mod`. The dependency
/// graph is the default, while positioned navigation, reviews, and history
/// keep the source surface.
#derive(Eq)
pub enum MoonModViewMode {
  MoonModDependencies
  MoonModSource
}

///|
/// One package-graph request cached for an open `moon.mod` tab. Every state
/// carries the request generation so closing/reopening or invalidating a graph
/// cannot accept a late Host reply from its predecessor.
#derive(Eq)
pub enum PackageGraphState {
  PackageGraphLoading(Int32)
  PackageGraphReady(Int32, String)
  PackageGraphFailed(Int32, String)
}

///|
/// The layout shared by Line and sectioned semantic comparison. This
/// panel-level preference is independent from `ReviewViewMode`: returning to
/// source keeps it for the next review and the next changed file.
#derive(Eq)
pub enum ReviewDiffLayout {
  ReviewSideBySide
  ReviewInline
}

///|
/// Desktop-owned comparison algorithm preference. Line keeps the complete
/// file DiffEditor; Token and Tree select the sectioned semantic review.
/// Non-MoonBit comparisons keep using Line without overwriting this preference.
#derive(Eq, Debug)
pub enum ReviewDiffMode {
  ReviewDiffLine
  ReviewDiffToken
  ReviewDiffTree
}

///|
/// One changed-file review request parked on its document. Separate request
/// generations fence its HEAD reply and newest working-tree read; keeping the
/// tokens outside `ReviewBaseline` avoids repeating them in every settled
/// variant.
#derive(Eq)
pub(all) struct ReviewState {
  // The HEAD-side request token. It remains stable while newer working-tree
  // reads are started for the same review.
  generation : Int32
  // The newest working-tree read token. Keeping this separate from the HEAD
  // token lets watcher-driven reloads reject replies that complete out of
  // order without invalidating an in-flight baseline.
  working_generation : Int32
  baseline : ReviewBaseline
  // Presentation belongs to this file; switching another tab cannot change it.
  view_mode : ReviewViewMode
  // Preserve the exact Changes row that the user selected. Porcelain can
  // legitimately report two rows for one path (for example, a staged
  // deletion plus a recreated untracked file), so the document path alone
  // cannot identify which working/HEAD pair is under review.
  selected : ChangedFile
}

///|
/// One open document, keyed by its device-bound absolute resource URI in
/// `State.docs`. Workspace membership is derived only for project operations;
/// opening a file never requires a workspace-relative name. Content and Diff
/// are presentations of this same document, never separate document identities.
pub(all) struct Doc {
  name : String
  state : TabState
  // `Some` retains the comparison selected from Changes, including while the
  // same file is viewed as Content or reopened through Files/Search. Content and a
  // missing HEAD become Viewer quick-diff baselines; the other cases remain
  // visible as precise review-status chrome.
  review : ReviewState?
  // The file changed on disk while its tab was in the background; reloaded
  // on activation rather than eagerly, so a build storm costs one read.
  stale : Bool
}

///|
pub impl Eq for Doc with fn equal(self, other) {
  if physical_equal(self, other) {
    return true
  }
  let { name, state, review, stale, } = self
  let {
    name: other_name,
    state: other_state,
    review: other_review,
    stale: other_stale,
  } = other
  stale == other_stale &&
  name == other_name &&
  review == other_review &&
  state == other_state
}

///|
/// Successful content stays visible during a refresh. Ordinary notices have
/// no content to keep; reviews retain their independent baseline lifecycle.
fn Doc::prepare_read(self : Doc) -> Doc {
  if self.review is None &&
    self.state is (TabBinary | TabOversized | TabReadFailed(_)) {
    { ..self, state: TabLoading, stale: false, }
  } else {
    self
  }
}

///|
/// One file's decoded `fs.stat_files` result: its current mtime signature,
/// or why the host has none — the file is missing, or it could not be
/// inspected at all.
pub struct FileStat {
  path : @common.Uri
  signature : @protocol.FileSignature
}

///|
/// Every open file observed by this host, regardless of its viewer. A text tab
/// and several native previews of the same resource share one stat request.
fn Ctx::observed_files(self : Ctx) -> Array[@common.Uri] {
  let paths = self.open_files.filter(path => path.scheme != "openseek-draft")
  for path in self.preview_files {
    if !paths.contains(path) {
      paths.push(path)
    }
  }
  paths
}

///|
/// Poll uncovered files with the same subscription. A failed or parked
/// workspace watcher also falls back here; native previews remain observable
/// even when the current conversation has no checkout or is on another host.
fn State::polled_files(self : State, ctx : Ctx) -> Array[@common.Uri] {
  guard ctx.owner is @interop.Host(_) else { return [] }
  ctx
  .observed_files()
  .filter(path => {
    (ctx.checkout_ready() || ctx.preview_files.contains(path)) &&
    (
      ctx.relative(path) is None ||
      self.watching is None ||
      self.watch_error is Some(_) ||
      ctx.preview_rechecks.contains(path)
    )
  })
}

///|
/// One concrete filesystem event from the host watcher. Paths are relative
/// to the watcher's explicit root. A rename keeps both names so the file tree
/// and any open tab at either address can be reconciled.
#derive(Eq)
pub(all) enum FileChange {
  Modified(@pathx.Relative)
  Created(@pathx.Relative)
  Removed(@pathx.Relative)
  Renamed(old~ : @pathx.Relative, new~ : @pathx.Relative)
}

///|
/// The exact watcher configuration most recently sent to one host connection:
/// every open tab plus the root/expanded directories whose immediate children
/// the file tree needs to keep current.
#derive(Eq)
pub(all) struct WatchedPaths {
  owner : @interop.ConversationKey
  root : @common.Uri
  files : Array[@pathx.Relative]
  directories : Array[@pathx.Relative]
  recursive : Bool
}

///|
/// A lazily requested snapshot of one concrete workspace root. Host and Cloud
/// file indexes provide workspace-relative paths;
/// owner/root transitions reset it with the rest of the file-panel cache.
#derive(Eq)
pub enum FileIndex {
  // No consumer has requested this workspace root yet.
  IndexEmpty
  // The first request is in flight. A watcher event can arrive after the
  // recursive watch starts but before that request settles; `refresh_again`
  // preserves one follow-up scan across that race.
  IndexLoading(refresh_again~ : Bool)
  // The first request failed. A later EnsureFileIndex retries it.
  IndexFailed
  // `truncated` means the Host stopped at its response cap. A ready snapshot
  // remains usable while one refresh runs; watcher bursts coalesce into at
  // most one follow-up scan. When `refreshing` is false, `refresh_again` marks
  // a failed refresh whose stale snapshot must be retried by the next
  // EnsureFileIndex consumer.
  IndexReady(
    files~ : Array[@pathx.Relative],
    truncated~ : Bool,
    refreshing~ : Bool,
    refresh_again~ : Bool,
  )
}

///|
/// Which inventory the explorer pane shows. This is a panel preference, so it
/// follows the user across conversation switches while each inventory's data
/// remains scoped to its owning conversation.
#derive(Eq)
pub(all) enum ExplorerMode {
  ExplorerFiles
  ExplorerChanges
  // Workspace text search is the third inventory owned by this file panel.
  ExplorerSearch
}

///|
/// A changed path's stable presentation category. The host keeps Git's raw
/// index/worktree columns as well; this category is only for labels and color.
#derive(Eq)
pub(all) enum ChangeKind {
  ChangeModified
  ChangeAdded
  ChangeDeleted
  ChangeRenamed
  ChangeCopied
  ChangeUnmerged
  ChangeTypeChanged
  ChangeUntracked
  ChangeSubmodule
  ChangeSymlink
  ChangeUnknown
}

///|
/// One current path from the checkout's active review comparison. Renames and
/// copies retain their original path for explanatory UI.
#derive(Eq)
pub(all) struct ChangedFile {
  path : @pathx.Relative
  original_path : @pathx.Relative?
  index_status : String
  worktree_status : String
  kind : ChangeKind
}

///|
/// The lazily requested changed-file inventory. A ready snapshot remains
/// visible during a background refresh. `refreshing` limits the host to one
/// outstanding request; `refresh_again` coalesces later watcher/run signals
/// into at most one follow-up.
#derive(Eq)
pub(all) enum ChangeList {
  ChangeListIdle
  ChangeListLoading(refresh_again~ : Bool)
  ChangeListFailed(String)
  ChangeListReady(
    repository~ : Bool,
    files~ : Array[ChangedFile],
    refreshing~ : Bool,
    refresh_again~ : Bool,
  )
}

///|
/// The lazily loaded, snapshot-pinned Git graph. A ready page stays visible
/// while more rows are requested; `load_error` therefore does not discard the
/// history the user can still inspect.
#derive(Eq)
pub(all) enum GitGraphState {
  GitGraphIdle
  GitGraphLoading
  GitGraphFailed(String)
  GitGraphReady(
    repository~ : Bool,
    snapshot~ : @protocol.GitHistorySnapshot,
    commits~ : Array[@protocol.GitHistoryCommit],
    has_more~ : Bool,
    loading_more~ : Bool,
    load_error~ : String?,
  )
}

///|
/// The inline file expansion for the currently selected commit.
#derive(Eq)
pub enum GitCommitFiles {
  GitCommitFilesIdle
  GitCommitFilesLoading(commit~ : String)
  GitCommitFilesFailed(commit~ : String, message~ : String)
  GitCommitFilesReady(
    commit~ : String,
    parent~ : String?,
    files~ : Array[@protocol.GitHistoricalChange],
  )
}

///|
#derive(Eq)
pub enum HistoryBlob {
  HistoryBlobLoading
  HistoryBlobMissing
  HistoryBlobBinary
  HistoryBlobOversized
  HistoryBlobContent(String)
  HistoryBlobError(String)
}

///|
#derive(Eq)
pub enum HistoryDiffSide {
  HistoryOriginal
  HistoryModified
}

///|
#derive(Eq)
pub struct HistoryDiffDoc {
  diff : @dock.GitHistoryDiff
  generation : Int32
  original : HistoryBlob
  modified : HistoryBlob
}

///|
/// The checkout placement a sync pass settled on for `State::owner`.
/// Availability and identity are one value: parking keeps the identity the
/// panel had before the gap, so recovery can tell the same checkout coming
/// back from another checkout taking its place.
#derive(Eq)
pub(all) enum ReconciledPlacement {
  // No owner has been claimed yet, so nothing has been reconciled.
  PlacementUnknown
  // A ready checkout. Filesystem requests may address it.
  PlacementLive(@interop.CheckoutPlacement)
  // Placement is unresolved or missing, so host-backed work stays suspended.
  // `last_known` is the identity from before the gap, and `None` only when the
  // owner was claimed while placement was already unresolved. Parking is
  // tracked here rather than folded into review recovery because a repaired
  // review may still be awaiting its authoritative Changes snapshot when
  // placement disappears a second time.
  PlacementParked(last_known~ : @interop.CheckoutPlacement?)
}

///|
/// The checkout identity this panel is reconciled against, live or retained
/// across a gap. Identity comparisons and cache retirement read through this;
/// a value here does not mean the checkout is currently usable.
fn ReconciledPlacement::identity(
  self : ReconciledPlacement,
) -> @interop.CheckoutPlacement? {
  match self {
    PlacementUnknown => None
    PlacementLive(value) => Some(value)
    PlacementParked(last_known~) => last_known
  }
}

///|
/// The file subsystem's state: a lazily-loaded file tree of the active
/// conversation's workspace and the document table behind the dock's open
/// file tabs. Documents use absolute resource URIs; tree entries remain
/// workspace-relative. `owner` records
/// which conversation the cached tree and documents belong to, so switching
/// Host channels, Cloud accounts or sessions never shares file contents.
/// Strip membership, order, and the active tab live in
/// the root model's per-conversation dock states — the open file list arrives
/// through `Ctx`.
#derive(Eq)
pub(all) struct State {
  owner : @interop.ConversationIdentity?
  cloud_epoch : Int32?
  cloud_artifact_epoch : Int32?
  // Settled documents for Cloud strips parked by conversation switches.
  // Resource URIs bind origin/account/session/path; no credentials or renderers.
  cloud_documents : Map[@interop.ConversationIdentity, Map[@common.Uri, Doc]]
  // The placement incarnation last reconciled for `owner`, including whether
  // it is currently parked. A conversation can move from its project root into
  // a newly-created worktree without changing owner; retaining the complete
  // value makes that transition a hard cache and request boundary without
  // storing independently drifting roots.
  placement : ReconciledPlacement
  // Whether the file-tree pane (the toggleable column right of the viewer)
  // is shown. A panel preference, not per-conversation state, so it
  // survives conversation switches.
  tree_open : Bool
  // Keep the PDF zoom fallback and each Office file's fit/manual zoom choice
  // across conversation switches. Font preferences remain shared while search
  // queries reset at owner/checkout boundaries.
  office_zoom : Int32
  office_zoom_preferences : Map[@common.Uri, OfficeZoomPreference]
  office_slides : Map[@common.Uri, Int32]
  office_slide_notes : Map[@common.Uri, Map[Int32, String]]
  office_notes_open : Bool
  office_outlines : Map[@common.Uri, Array[@office_viewer.WordOutlineEntry]]
  office_pages_open : Bool
  office_pages_tab : OfficePagesTab
  pdf_invert_dark : Bool
  office_query : String
  office_search_match : (Int32, Int32)?
  office_prefer_system_fonts : Bool
  office_navigation : OfficeCitationNavigation?
  oversized_navigation : OversizedNavigation?
  // Browser selection is provisional until the user accepts its preview.
  office_selection : OfficeSelectionPreview?
  // None when no draft exists; Some("") is an open, empty draft.
  office_selection_comment : String?
  excel_copy_generation : Int32
  excel_copy_selection : OfficeSelectionPreview?
  excel_copy_feedback : ExcelCopyFeedback?
  office_region_request : OfficeRegionRequest?
  office_region : OfficeRegionDraft?
  office_region_id : Int64
  pdf_capture : PdfCaptureDraft?
  pdf_capture_batch : Bool
  // Feedback identity is independent of the image contents and draft text.
  pdf_capture_id : Int64
  // Monotonic across document reloads and owner changes, so late PDF runtime
  // callbacks cannot settle a later load of the same path and signature.
  pdf_generation : Int32
  pdf_jobs : Map[@common.Uri, PdfJob]
  pdf_recovery : Map[@common.Uri, Array[PdfDraft]]
  // The explorer's Files/Changes/Search selection. The selection survives a
  // conversation switch; checkout-derived inventories do not (see `sync`).
  explorer_mode : ExplorerMode
  // Workspace text search is a child inventory of this file subsystem. Its
  // reducer/request/view remain in grep_search, while this State supplies the
  // same owner/root lifecycle already used by Files and Changes.
  search : @grep_search.State
  github_review : @github_review.State
  // Side-by-side/inline remains a reviewer preference rather than
  // document state. Line applies it to its retained models; Token/Tree update
  // the DiffEditor mounted inside every semantic section.
  review_diff_layout : ReviewDiffLayout
  // Narrow mobile viewports default comparisons to single-column inline rows
  // until explicitly toggled, without altering the desktop split default.
  mobile_diff_layout : ReviewDiffLayout?
  text_zoom : Int32
  mobile_soft_wrap : Bool
  text_query : String
  text_search_index : Int32
  markdown_section : Int32
  // The requested MoonBit-aware algorithm and filtering policy are desktop
  // preferences. Other file types keep rendering the Line surface while
  // these values remain parked for the next `.mbt` comparison.
  review_diff_mode : ReviewDiffMode
  review_diff_ignore_comments : Bool
  review_diff_ignore_tests : Bool
  // Token/Tree comparisons are computed once during state reconciliation.
  // The view renders only section chrome and stable editor hosts; the
  // imperative lifecycle consumes the same plan to mount one DiffEditor per
  // top-level fragment.
  semantic_review_input : SemanticReviewInput?
  semantic_review_plan : @moon_diff_provider.SectionedSemanticReviewPlan?
  // VS Code's MultiDiffEditor keeps collapse state per document item. Our
  // semantic input is one tab-local document, so reset these section keys when
  // that input changes while preserving them across layout/theme rerenders.
  semantic_review_collapsed : Array[String]
  // Whether DiffEditor's current (possibly source-mode parked) comparison has
  // at least one completed change for cyclic previous/next navigation.
  review_diff_navigation_available : Bool
  // A cross-file destination waits for both sides, fenced by exact row and generation.
  review_navigation_destination : ReviewNavigationDestination?
  // Bound a cross-file search when semantic filters hide unreviewed lines.
  // None means no search is in progress; zero means its one cycle is exhausted.
  review_navigation_remaining : Int32?
  // None includes all types; Some([]) deliberately includes no types.
  change_extensions : Array[String?]?
  change_path_filter : String
  changes : ChangeList
  // Review directories start expanded; keep user folds across Git refreshes.
  change_tree_collapsed : Array[@pathx.Relative]
  change_tree_focus : ChangeTreeItem?
  // Git graph state is conversation/workspace scoped like Changes, but is
  // refreshed only at meaningful repository boundaries rather than on the
  // three-second working-tree poll.
  git_graph : GitGraphState
  git_graph_generation : Int32
  git_graph_selected : String?
  git_commit_files : GitCommitFiles
  git_commit_files_generation : Int32
  git_actual_head : String?
  git_actual_head_known : Bool
  // Section presentation is a page-lifetime preference and survives owner
  // switches; the drag ratio itself lives as a CSS custom property on the
  // permanent pane element.
  changes_collapsed : Bool
  git_graph_collapsed : Bool
  // Historical content is not a filesystem document and never joins the
  // watcher/LSP projections. Keys combine commit and current path.
  history_docs : Map[String, HistoryDiffDoc]
  history_generation : Int32
  // Exact changed rows and their shared Line/Token/Tree review coverage.
  // Complete may come from the file control or full hunk coverage.
  review_context_reveal : @mention_context.ReviewChanges?
  review_context : Array[@mention_context.ReviewChanges]
  review_progress : Array[ChangedFileReview]
  // Monotonic identity of the visible hunk surface. Mode, filter, collapse,
  // source/diff, and document transitions advance it so a callback queued by
  // an older surface cannot restore its active hunk after the transition.
  review_hunk_surface_generation : Int32
  // Only the currently focused or navigated hunk is retained for the toolbar.
  // Its exact row, diff generation, and surface generation fence callbacks
  // from older inputs.
  review_active_hunk : ReviewActiveHunk?
  // A completed empty comparison has no active hunk. Track completion with
  // the same identity fences so navigation can appear atomically in both cases.
  review_hunk_ready : (ChangedFile, Int32, Int32)?
  review_navigation_display : ReviewNavigationDisplay?
  // Monotonic request token retained across conversation re-roots and advanced
  // across same-owner placement changes. Owner plus this generation rejects an
  // old A→B→A reply or one from an earlier checkout incarnation.
  changes_generation : Int32
  // Placement/conversation epoch carried by filesystem request replies.
  // Advancing this value on either boundary rejects reads, listings, and
  // stats that outlived the checkout they addressed.
  request_epoch : Int32
  // Cached Cloud surfaces outlive content revalidation, but never an owner
  // or credential switch. Their callbacks use this separate incarnation.
  cloud_surface_epoch : Int32
  // Page-lifetime navigation token. Transcript file-link clicks capture it;
  // every competing editor navigation advances it, so a slower older click
  // cannot move the viewer after a newer user action has taken precedence.
  file_link_generation : Int32
  // Last settled Git comparison identity (task/branch base, or HEAD fallback).
  // The legacy field name stays internal; `changes_head_known` distinguishes
  // a first/unborn snapshot from no snapshot yet so a comparison transition
  // can refresh every surviving review baseline precisely.
  changes_head : String?
  changes_head_known : Bool
  // Monotonic token shared by changed-file baseline and working-tree reads.
  // Each side records its current token in `ReviewState`; it outlives
  // conversation re-roots for the same A→B→A reason as `changes_generation`.
  review_generation : Int32
  // The pending comparison whose loading notice has survived the reveal
  // delay. A newer review generation does not inherit this value, so rapid
  // file changes cannot flash an older timer's notice.
  diff_loading_generation : Int32?
  // A missing checkout can discard either half of an in-flight review. Mark
  // that boundary explicitly so the first authoritative snapshot after
  // recovery restarts only incomplete requests once; ordinary polling must
  // never supersede a healthy slow read.
  review_recovery_pending : Bool
  // Legacy hosts cannot identify HEAD in their Changes reply. Their
  // compatibility refreshes keep a settled baseline visible while one new
  // HEAD read is in flight; recording that request by path prevents a slow
  // read from being superseded by every Changes poll.
  background_review_requests : Map[@common.Uri, Int32]
  // Previous visibility of the Host explorer, or of either Cloud Git view.
  // Reopening a view refreshes its inventory even if a watcher stayed active.
  explorer_was_visible : Bool
  // The effective paths most recently requested from the Host (`None` =
  // parked). Recursive selections omit ordinary paths already covered by the
  // workspace-wide watch, so equality means the native watch policy is truly
  // unchanged rather than merely producing an equivalent Host filter.
  watching : WatchedPaths?
  // Monotonic counter of the most recently requested watcher configuration.
  // Combined with `Ctx.watch_namespace`, it advances on every replacement or
  // park independently of root and filesystem request epochs.
  watch_generation : Int32
  // `fs.watch` can reject activation, and an active watcher can later stop.
  // Keep either failure separate from directory/file requests so a later
  // successful listing does not hide the loss of live updates. The root app
  // owns its toast presentation; this state only prevents a retry loop.
  watch_error : Failure?
  // The file tree's keyboard entry, independent of the editor's DOM focus.
  tree_focus : @pathx.Relative?
  // Follow editor changes or directory links once, then leave manual scrolling alone.
  tree_reveal : TreeReveal
  // Directory paths the user has expanded, and those with a `read_directory`
  // in flight; plain arrays since a workspace tree is small.
  expanded : Array[@pathx.Relative]
  loading : Array[@pathx.Relative]
  // In-flight reads invalidated by a newer parent listing; drain their replies
  // before allowing another read for the same path. Cached listings never mark these.
  removed_directory_reads : Map[@pathx.Relative, RemovedDirectoryRead]
  // Listed directories' entries, keyed by the directory's relative path.
  children : Map[@pathx.Relative, Array[FileEntry]]
  // Parallel directory replies clear only their own failures.
  directory_errors : Map[@pathx.Relative, Failure]
  // Each open document, keyed by device-bound absolute URI. The key set
  // mirrors the dock strip's file tabs (`Ctx.open_files`): the root update
  // adds an entry when it opens a tab and drops it when the tab closes.
  docs : Map[@common.Uri, Doc]
  download : @common.Uri?
  download_generation : Int32
  // Per-tab MBTI presentation. Absence is the normal default (`MbtiSource`),
  // so a closed and later reopened interface starts as source again. A
  // positioned open records `MbtiSource` over an explicit diagram selection.
  mbti_view_modes : Map[@common.Uri, MbtiViewMode]
  // Per-tab Markdown presentation. Absence is the default
  // (`MarkdownRendered`), so a closed and reopened file renders again.
  markdown_view_modes : Map[@common.Uri, MarkdownViewMode]
  // Per-tab moon.mod presentation and the Host-produced package graph JSON.
  // Absence from `moon_mod_view_modes` defaults to source;
  // absence from `package_graphs` means the next active rendered view starts
  // one request. The generation is page-lifetime state used to fence replies.
  moon_mod_view_modes : Map[@common.Uri, MoonModViewMode]
  package_graphs : Map[@common.Uri, PackageGraphState]
  package_graph_generation : Int32
  // The directory whose immediate children are open in the breadcrumb's
  // VS Code-style picker. The legacy field and message names remain so this
  // presentation change does not grow the package's public API.
  highlighted : @pathx.Relative?
  // The workspace-wide file snapshot used by completion consumers.
  index : FileIndex
  // The last file operation failure, surfaced in the panel header;
  // `None` while nothing has failed.
  error : Failure?
}

///|
pub fn State::empty() -> State {
  {
    owner: None,
    cloud_epoch: None,
    cloud_artifact_epoch: None,
    cloud_documents: Map([]),
    placement: PlacementUnknown,
    tree_open: false,
    office_zoom: 100,
    office_zoom_preferences: Map([]),
    office_slides: Map([]),
    office_slide_notes: Map([]),
    office_notes_open: false,
    office_outlines: Map([]),
    office_pages_open: false,
    office_pages_tab: PagesThumbnails,
    pdf_invert_dark: false,
    office_query: "",
    office_search_match: None,
    office_prefer_system_fonts: false,
    office_navigation: None,
    oversized_navigation: None,
    office_selection: None,
    office_selection_comment: None,
    excel_copy_generation: 0,
    excel_copy_selection: None,
    excel_copy_feedback: None,
    office_region_request: None,
    office_region: None,
    office_region_id: 0L,
    pdf_capture: None,
    pdf_capture_batch: false,
    pdf_capture_id: 0L,
    pdf_generation: 0,
    pdf_jobs: Map([]),
    pdf_recovery: Map([]),
    explorer_mode: ExplorerFiles,
    search: @grep_search.State::empty(),
    github_review: @github_review.State::empty(),
    review_diff_layout: ReviewSideBySide,
    mobile_diff_layout: None,
    text_zoom: 100,
    mobile_soft_wrap: true,
    text_query: "",
    text_search_index: 0,
    markdown_section: 1,
    review_diff_mode: ReviewDiffToken,
    // Token/Tree starts from semantic production changes. Both explicit
    // toggles can restore comments/blank lines or test blocks when needed.
    review_diff_ignore_comments: true,
    review_diff_ignore_tests: true,
    semantic_review_input: None,
    semantic_review_plan: None,
    semantic_review_collapsed: [],
    review_diff_navigation_available: false,
    review_navigation_destination: None,
    review_navigation_remaining: None,
    change_extensions: None,
    change_path_filter: "",
    changes: ChangeListIdle,
    change_tree_collapsed: [],
    change_tree_focus: None,
    git_graph: GitGraphIdle,
    git_graph_generation: 0,
    git_graph_selected: None,
    git_commit_files: GitCommitFilesIdle,
    git_commit_files_generation: 0,
    git_actual_head: None,
    git_actual_head_known: false,
    changes_collapsed: false,
    git_graph_collapsed: false,
    history_docs: Map([]),
    history_generation: 0,
    review_context_reveal: None,
    review_context: [],
    review_progress: [],
    review_hunk_surface_generation: 0,
    review_active_hunk: None,
    review_hunk_ready: None,
    review_navigation_display: None,
    changes_generation: 0,
    request_epoch: 0,
    cloud_surface_epoch: 0,
    file_link_generation: 0,
    changes_head: None,
    changes_head_known: false,
    review_generation: 0,
    diff_loading_generation: None,
    review_recovery_pending: false,
    background_review_requests: Map([]),
    explorer_was_visible: false,
    watching: None,
    watch_generation: 0,
    watch_error: None,
    tree_focus: None,
    tree_reveal: TreeRevealInactive,
    expanded: [],
    loading: [],
    removed_directory_reads: Map([]),
    children: Map([]),
    directory_errors: Map([]),
    download: None,
    download_generation: 0,
    docs: Map([]),
    mbti_view_modes: Map([]),
    markdown_view_modes: Map([]),
    moon_mod_view_modes: Map([]),
    package_graphs: Map([]),
    package_graph_generation: 0,
    highlighted: None,
    index: IndexEmpty,
    error: None,
  }
}

///|
/// An open MBTI tab defaults to source without storing a map entry. Explicit
/// source/diagram selections then live only for that tab's lifetime.
fn State::mbti_view_mode(self : State, path : @common.Uri) -> MbtiViewMode {
  self.mbti_view_modes.get(path).unwrap_or(MbtiSource)
}

///|
/// An open Markdown tab renders by default without storing a map entry.
/// Explicit rendered/source selections live only for that tab's lifetime.
fn State::markdown_view_mode(
  self : State,
  path : @common.Uri,
) -> MarkdownViewMode {
  self.markdown_view_modes.get(path).unwrap_or(MarkdownRendered)
}

///|
/// An open `moon.mod` defaults to source without storing a map
/// entry. Explicit source/graph selections live only for that tab's lifetime.
fn State::moon_mod_view_mode(
  self : State,
  path : @common.Uri,
) -> MoonModViewMode {
  self.moon_mod_view_modes.get(path).unwrap_or(MoonModSource)
}

///|
/// Prepare the file subsystem for a shell-driven open that must happen before
/// the ordinary post-dispatch `sync` pass. Host documents and inventories
/// reset here; settled Cloud documents follow the open bookmarks. Panel
/// preferences and request fences survive an A -> B -> A conversation switch.
pub fn State::prepare_owner(
  self : State,
  owner : @interop.ConversationIdentity,
  open_files : Array[@common.Uri],
  cloud_epoch? : Int32,
) -> State {
  guard self.owner != Some(owner) else { return self }
  let (docs, cloud_documents) = self.switch_documents(owner, open_files)
  let office_slide_notes = retain_settled_document_uris(
    self.office_slide_notes,
    docs,
    cloud_documents,
  )
  let office_outlines = retain_settled_document_uris(
    self.office_outlines,
    docs,
    cloud_documents,
  )
  let markdown_view_modes = retain_settled_document_uris(
    self.markdown_view_modes,
    docs,
    cloud_documents,
  )
  {
    ..State::empty(),
    owner: Some(owner),
    cloud_epoch,
    cloud_artifact_epoch: cloud_epoch,
    cloud_documents,
    tree_open: self.tree_open,
    office_zoom: self.office_zoom,
    office_zoom_preferences: self.office_zoom_preferences,
    office_slide_notes,
    office_notes_open: self.office_notes_open,
    office_outlines,
    markdown_view_modes,
    office_pages_open: self.office_pages_open,
    office_pages_tab: self.office_pages_tab,
    pdf_invert_dark: self.pdf_invert_dark,
    office_prefer_system_fonts: self.office_prefer_system_fonts,
    pdf_generation: self.pdf_generation,
    pdf_jobs: self.pdf_jobs,
    pdf_recovery: self.pdf_recovery,
    explorer_mode: self.explorer_mode,
    search: self.search.reset_checkout(),
    github_review: self.github_review,
    review_diff_layout: self.review_diff_layout,
    mobile_diff_layout: self.mobile_diff_layout,
    text_zoom: self.text_zoom,
    mobile_soft_wrap: self.mobile_soft_wrap,
    review_diff_mode: self.review_diff_mode,
    review_diff_ignore_comments: self.review_diff_ignore_comments,
    review_diff_ignore_tests: self.review_diff_ignore_tests,
    changes_generation: self.changes_generation,
    git_graph_generation: self.git_graph_generation,
    request_epoch: self.request_epoch + 1,
    cloud_surface_epoch: self.cloud_surface_epoch + 1,
    file_link_generation: self.file_link_generation,
    review_generation: self.review_generation,
    package_graph_generation: self.package_graph_generation + 1,
    watch_generation: self.watch_generation,
    // Preserve the old host configuration until `sync` can explicitly retire
    // or replace it against the newly resolved checkout placement.
    watching: self.watching,
    docs,
  }
}

///|
/// Where the file tree docks inside the editor panel: flat along the bottom
/// (Emacs-window style) or as a column on the viewer's right. A Settings
/// choice owned by the main package and passed in through `Ctx`; the two
/// layouts share one DOM order and differ only in CSS, so switching never
/// re-keys the viewer host.
#derive(Eq)
pub(all) enum TreeLayout {
  BottomPanel
  RightSidebar
}

///|
/// The stored wire name's inverse; an unknown value falls back to the
/// default right sidebar, so a missing key and a stale value read the same.
pub fn TreeLayout::parse(value : String) -> TreeLayout {
  match value {
    "bottom-panel" => BottomPanel
    _ => RightSidebar
  }
}

///|
pub fn TreeLayout::wire(self : TreeLayout) -> String {
  match self {
    BottomPanel => "bottom-panel"
    RightSidebar => "right-sidebar"
  }
}

///|
/// The active conversation's identity, passed in by the main package on every
/// `update`/`sync`/`panel_view` call: which conversation the panel serves, its
/// complete directory placement, whether the app is in dark mode (drives the
/// embedded viewer's theme attribute), the interface language, and where the
/// file tree docks.
#derive(Eq)
pub(all) struct Ctx {
  locale : @i18n.Locale
  model : String
  thinking : @protocol.Thinking?
  owner : @interop.ConversationIdentity
  cloud_files : CloudFiles?
  cloud_artifacts : CloudFiles?
  cloud_scheduled : Bool
  cloud_overview_open : Bool
  feedback_enabled : Bool
  // The current placement incarnation for filesystem request/reply fencing.
  request_epoch : Int32
  // Page-unique prefix for watcher identities. The native watcher outlives a
  // page reload, so the counter alone is not enough to prevent reuse.
  watch_namespace : String
  // `None` while this connection has not loaded the conversation's placement.
  // Unknown and missing placements both block filesystem requests so neither
  // can be resolved against the registered project's main checkout.
  placement : @interop.CheckoutPlacement?
  dark_mode : Bool
  tree_layout : TreeLayout
  // The app's phone-narrow layout flag. Narrow, the tree and the viewer
  // share one full-width pane (CSS shows exactly one), so opening a file
  // closes the tree — a drill-down — instead of showing both side by side.
  narrow : Bool
  // The dock's projection, recomputed by the root each dispatch: whether the
  // file body is actually on-screen (open on Chat with a file or picker active),
  // which files the strip holds (in strip order — the stat/watch/reload sweeps
  // run over this list), and which file tab is active (`None` while no file tab
  // is on screen).
  panel_open : Bool
  open_files : Array[@common.Uri]
  // Native previews participate in filesystem watching without opening text
  // documents or starting language services for binary files.
  preview_files : Array[@common.Uri]
  preview_rechecks : Array[@common.Uri]
  active_file : @common.Uri?
  open_history_diffs : Array[@dock.GitHistoryDiff]
  active_history_diff : @dock.GitHistoryDiff?
  github : @github.State
}

///|
/// The concrete root used by file and language-service requests.
pub fn Ctx::root(self : Ctx) -> @common.Uri? {
  match self.owner {
    Host(_) => self.placement.bind(value => value.checkout_root())
    Cloud(account~, session~) =>
      self.cloud_files.bind(_ => {
        @resource.cloud_root(@cloud.cloud_origin, account, session)
      })
  }
}

///|
/// The separate read-only root for session-scoped Cloud artifacts.
pub fn Ctx::cloud_artifact_root(self : Ctx) -> @common.Uri? {
  match self.owner {
    Host(_) => None
    Cloud(account~, session~) =>
      self.cloud_artifacts.bind(_ => {
        @resource.cloud_artifact_root(@cloud.cloud_origin, account, session)
      })
  }
}

///|
fn Ctx::is_artifact(self : Ctx, path : @common.Uri) -> Bool {
  self.cloud_artifact_root() is Some(root) &&
  @resource.relative_file_to(path, root) is Some(_)
}

///|
fn Ctx::file_access(self : Ctx, path : @common.Uri) -> CloudFiles? {
  if self.is_artifact(path) {
    self.cloud_artifacts
  } else {
    self.cloud_files
  }
}

///|
fn Ctx::independent_preview(self : Ctx, path : @common.Uri) -> Bool {
  path.scheme == "openseek-draft" || self.is_artifact(path)
}

///|
pub fn Ctx::has_independent_preview(self : Ctx) -> Bool {
  self.active_file is Some(path) && self.independent_preview(path)
}

///|
/// Resolve a Cloud document URI to its explicit server scope and relative path.
fn Ctx::cloud_file_target(
  self : Ctx,
  path : @common.Uri,
) -> (@protocol.CloudFileScope, @pathx.Relative)? {
  if self.root() is Some(root) &&
    @resource.relative_file_to(path, root) is Some(relative) {
    return Some((Workspace, relative))
  }
  if self.cloud_artifact_root() is Some(root) &&
    @resource.relative_file_to(path, root) is Some(relative) {
    return Some((Artifact, relative))
  }
  None
}

///|
fn Ctx::search_input(self : Ctx) -> @grep_search.Input? {
  match self.owner {
    Host(owner) =>
      Some(
        @grep_search.Input(
          owner~,
          root=self.root(),
          model=self.model,
          thinking=self.thinking,
        ),
      )
    Cloud(..) => {
      guard self.root() is Some(root) && self.cloud_files is Some(files) else {
        return None
      }
      Some(
        @grep_search.Input::cloud(owner=self.owner, root~, access={
          token: files.token,
          epoch: files.epoch,
        }),
      )
    }
  }
}

///|
/// The registered project used by Git and worktree requests.
fn Ctx::workspace(self : Ctx) -> @common.Uri? {
  self.placement.bind(value => value.project_root())
}

///|
/// An in-memory preview has no filesystem or Cloud session of its own.
pub fn Ctx::previewing_attachment(self : Ctx) -> Bool {
  self.active_file is Some({ scheme: "openseek-draft", .. })
}

///|
/// Whether this context currently names a concrete checkout directory.
fn Ctx::checkout_ready(self : Ctx) -> Bool {
  match self.owner {
    Host(_) => self.placement is Some(value) && value.is_ready()
    Cloud(..) => self.cloud_files is Some(_)
  }
}

///|
pub(all) enum Msg {
  DownloadFile(desktop~ : Bool, path~ : @common.Uri)
  FileDownloadReady(
    owner~ : @interop.ConversationIdentity,
    auth_epoch~ : Int32,
    generation~ : Int32,
    path~ : @common.Uri,
    bytes~ : Bytes,
  )
  FileDownloaded(
    owner~ : @interop.ConversationIdentity,
    auth_epoch~ : Int32,
    generation~ : Int32,
    path~ : @common.Uri,
    result~ : Result[Unit, Failure],
  )
  OfficeCitationLocated(OfficeCitationNavigation, Bool)
  OfficeCitationLaidOut(OfficeCitationNavigation)
  ReviewContextRevealFinished(
    source~ : @mention_context.ReviewSource,
    found~ : Bool,
  )
  ReviewContextChanged(
    owner~ : @interop.ConversationIdentity,
    selection~ : @mention_context.ReviewChanges,
    adding~ : Bool,
  )
  GithubReview(@github_review.Msg)
  UpdatePullRequest
  PullRequestUpdated
  // Open the directory's immediate children under the breadcrumb. Selecting
  // the already-open directory toggles the picker closed; an uncached level
  // is listed through the same request/cache as the explorer tree.
  RevealDirectory(@pathx.Relative)
  // Click-away and Escape close the transient picker only when `path` still
  // names the open directory.
  HighlightCleared(@pathx.Relative)
  // Show or hide the file-tree pane (the column right of the viewer).
  ToggleTree
  // Select the ordinary workspace tree, changed-file list, or workspace Search.
  // Selecting Changes also requests (or explicitly refreshes) its snapshot.
  ExplorerModeSelected(ExplorerMode)
  // Search reducer events stay nested under the Explorer owner. A selected
  // result is intercepted by the application root exactly like FileSelected
  // and ChangedFileSelected because opening a dock tab is shell state.
  Search(@grep_search.Msg)
  SearchMatchSelected(path~ : String, range~ : @common.Range)
  SemanticSelectionChanged(
    owner~ : @interop.ConversationKey,
    reference~ : @mention_context.SemanticSearchReference?,
  )
  // The Office viewer emits a versioned `office.selection.v1` envelope after
  // a native Word text or Excel range selection. The root prepares a preview;
  // only a subsequent confirmation attaches it to the composer.
  OfficeSelectionChanged(
    owner~ : @interop.ConversationIdentity,
    epoch~ : Int32,
    path~ : @common.Uri,
    sig~ : String,
    selection~ : String,
  )
  OfficeSelectionConfirmed(OfficeSelectionPreview)
  OfficeFeedbackChanged(OfficeSelectionPreview, String)
  OfficeFeedbackSubmitted(OfficeSelectionPreview, String, apply~ : Bool)
  OfficeSelectionDismissed(OfficeSelectionPreview)
  ExcelSelectionCopyRequested(OfficeSelectionPreview, ExcelCopyFormat)
  ExcelSelectionCopyFinished(OfficeSelectionPreview, Int32, Bool)
  ExcelSelectionCopyExpired(OfficeSelectionPreview, Int32)
  ExcelSelectionCleared(OfficeSelectionPreview)
  // Office surface controls are kept in the file panel so standalone viewer
  // behavior remains reusable while embedded hosts own their chrome.
  OfficeZoomChanged(String)
  OfficeFitWidth
  OfficePagesToggled
  OfficePagesTabSelected(OfficePagesTab)
  OfficeWordOutlineSelected(selector~ : String, path~ : String, title~ : String)
  OfficeNotesToggled
  OfficeSlideStepped(Int32)
  OfficeSlideChanged(String)
  OfficeSlideReported(
    owner~ : @interop.ConversationIdentity,
    epoch~ : Int32,
    path~ : @common.Uri,
    slide~ : Int32,
  )
  OfficeWidthFitted(@interop.ConversationIdentity, Int32, @common.Uri, Int32)
  OfficeSearchChanged(String)
  OfficeFind(Bool)
  OfficeSearchCounted(
    owner~ : @interop.ConversationIdentity,
    epoch~ : Int32,
    path~ : @common.Uri,
    query~ : String,
    current~ : Int32,
    total~ : Int32,
  )
  OfficeSystemFontsToggled
  PdfStateChanged(
    owner~ : @interop.ConversationIdentity,
    epoch~ : Int32,
    path~ : @common.Uri,
    sig~ : String,
    generation~ : Int32,
    event~ : String,
  )
  PdfSelectionChanged(
    owner~ : @interop.ConversationIdentity,
    epoch~ : Int32,
    path~ : @common.Uri,
    sig~ : String,
    generation~ : Int32,
    selection~ : String,
  )
  OfficeRegionRequested
  OfficeRegionFinished(
    OfficeRegionRequest,
    Result[@office_capture.Capture, String]?,
  )
  OfficeRegionFeedbackChanged(OfficeRegionPreview, String)
  OfficeRegionBatchChanged(OfficeRegionPreview, Bool)
  OfficeRegionSubmissionDeclined(OfficeRegionPreview)
  OfficeRegionDismissed(OfficeRegionPreview)
  PdfCaptureRequested
  PdfCaptureFinished(
    owner~ : @interop.ConversationIdentity,
    epoch~ : Int32,
    path~ : @common.Uri,
    sig~ : String,
    generation~ : Int32,
    result~ : Result[@pdf_capture.Capture, String],
  )
  PdfCaptureFeedbackChanged(PdfCapturePreview, String)
  PdfCaptureBatchChanged(PdfCapturePreview, Bool)
  PdfCaptureSubmissionDeclined(PdfCapturePreview)
  PdfCaptureDismissed(PdfCapturePreview)
  PdfPageChanged(String)
  PdfFitWidth
  PdfFitPage
  PdfRotated
  PdfRotatedCounterClockwise
  PdfInvertToggled
  PdfFind(Bool)
  TextZoomChanged(String)
  MobileSoftWrapToggled
  TextSearchChanged(String)
  TextSearchStepped(Bool)
  MarkdownSectionChanged(String)
  ReviewHunkJumped(String)
  PdfPasswordChanged(String)
  PdfPasswordSubmitted
  PdfPasswordCancelled
  PdfEditModeToggled
  PdfEditUndoRequested
  PdfEditRedoRequested
  PdfTextLinesLoaded(
    owner~ : @interop.ConversationIdentity,
    epoch~ : Int32,
    path~ : @common.Uri,
    sig~ : String,
    generation~ : Int32,
    result~ : Result[@protocol.InspectPdfTextReply, Failure],
  )
  PdfTextEditCommitted(
    owner~ : @interop.ConversationIdentity,
    epoch~ : Int32,
    path~ : @common.Uri,
    generation~ : Int32,
    edit~ : @protocol.EditPdfTextPayload,
  )
  PdfCloudWrite(
    path~ : @common.Uri,
    job~ : PdfJob,
    page~ : Int32,
    action~ : PdfCloudAction,
  )
  PdfTextEditFinished(
    owner~ : @interop.ConversationIdentity,
    epoch~ : Int32,
    path~ : @common.Uri,
    sig~ : String,
    generation~ : Int32,
    page~ : Int32,
    result~ : Result[PdfSaved, Failure],
  )
  // Expand or collapse a directory row in the file tree; the first expansion
  // lazily lists the directory through the host.
  ChangeExtensionToggled(String?)
  ChangeFiltersCleared
  ChangePathFilterChanged(String)
  TreeFocused(@pathx.Relative)
  // Focus a transcript-linked directory once its expanded ancestors render.
  RevealTreeDirectory(@pathx.Relative)
  DirExpand(@pathx.Relative)
  DirToggle(@pathx.Relative)
  // Ensure the current workspace's file snapshot exists. Loading and ready
  // states make this idempotent; a failed first request is retryable.
  EnsureFileIndex
  // A `read_directory` reply: `owner`/`path` say which request it answers so a
  // reply that lost a conversation switch can be dropped.
  DirLoaded(
    owner~ : @interop.ConversationIdentity,
    epoch~ : Int32,
    path~ : @pathx.Relative,
    entries~ : Array[FileEntry],
  )
  DirFailed(
    owner~ : @interop.ConversationIdentity,
    epoch~ : Int32,
    path~ : @pathx.Relative,
    message~ : Failure,
  )
  // A workspace snapshot reply. The owner/epoch pair rejects a result that
  // outlived a conversation or concrete-root transition.
  FilesIndexed(
    owner~ : @interop.ConversationIdentity,
    epoch~ : Int32,
    files~ : Array[@pathx.Relative],
    truncated~ : Bool,
  )
  // A request failed or was cancelled. A failed background refresh keeps the
  // previously ready snapshot; only an initial fetch becomes IndexFailed.
  FileIndexFailed(owner~ : @interop.ConversationIdentity, epoch~ : Int32)
  // A `git.changes` reply. `head` carries the immutable comparison when the
  // host can identify one: a task or branch baseline when present, otherwise
  // resolved HEAD. `None` means no commit exists or a legacy host omitted the
  // identity. The owner fence rejects late responses.
  ChangesLoaded(
    owner~ : @interop.ConversationIdentity,
    generation~ : Int32,
    repository~ : Bool,
    head~ : String?,
    files~ : Array[ChangedFile],
  )
  ChangesFailed(
    owner~ : @interop.ConversationIdentity,
    generation~ : Int32,
    message~ : String,
  )
  // A low-frequency fallback while Changes is visible. The selective file
  // watcher intentionally follows only open/listed paths, so polling also
  // catches nested external edits and index-only staging operations.
  // The tick carries no owner or request token: `changes_poll_wanted` decides
  // from live state whether the interval exists at all, so a tick can only be
  // delivered for the conversation and snapshot that currently want one.
  ChangesPollDue
  // The actual checkout HEAD is separate from Review's possibly older
  // comparison boundary. It invalidates the graph without rebasing reviews.
  GitHeadObserved(
    owner~ : @interop.ConversationIdentity,
    generation~ : Int32,
    head~ : String?,
  )
  GitHistoryRefreshRequested
  GitHistoryLoadMoreRequested
  GitHistoryLoaded(
    owner~ : @interop.ConversationIdentity,
    generation~ : Int32,
    append~ : Bool,
    reply~ : @protocol.GitHistoryReply,
  )
  GitHistoryFailed(
    owner~ : @interop.ConversationIdentity,
    generation~ : Int32,
    append~ : Bool,
    message~ : String,
  )
  GitCommitSelected(String)
  GitCommitChangesLoaded(
    owner~ : @interop.ConversationIdentity,
    generation~ : Int32,
    reply~ : @protocol.GitCommitChangesReply,
  )
  GitCommitChangesFailed(
    owner~ : @interop.ConversationIdentity,
    generation~ : Int32,
    commit~ : String,
    message~ : String,
  )
  GitCommitChangesRetry(String)
  HistoricalFileSelected(@dock.GitHistoryDiff)
  ToggleChangesSection
  ChangeDirectoryExpanded(@pathx.Relative, Bool)
  ChangeTreeFocused(ChangeTreeItem)
  ChangeTreeReviewToggled(ChangeTreeItem)
  ToggleGitGraphSection
  // A file row was clicked: read it and show it in the viewer. `name` is the
  // entry's display name, kept for the viewer's title and language guess.
  FileSelected(path~ : @pathx.Relative, name~ : String)
  // One explicit size-limit override, scoped to the notice the user clicked.
  PreviewLargeFile(
    owner~ : @interop.ConversationIdentity,
    epoch~ : Int32,
    path~ : @common.Uri,
  )
  // A Changes row was clicked. The full decoded row carries the original path
  // needed by renames/copies and whether a working-tree read is possible.
  ChangedFileSelected(ChangedFile)
  ChangedFileNavigated(ChangedFile, Bool)
  ReviewDiffFileBoundary(Bool)
  // Reveal a still-pending full-diff notice only after its short grace period.
  // Owner, path, and request generation fence timers that outlive navigation.
  DiffLoadingDue(
    owner~ : @interop.ConversationIdentity,
    path~ : @common.Uri,
    generation~ : Int32,
  )
  // Switch the active changed-file review between its selected source
  // presentation and the full comparison. Unavailable/loading reviews ignore
  // the action.
  ToggleReviewDiff
  // Switch a visible comparison between side-by-side panes and inline rows.
  // Source mode and unavailable/loading comparisons ignore the action.
  ToggleReviewDiffLayout
  // Select the desktop-owned comparison mode. Token and Tree are accepted
  // only for a visible `.mbt` comparison; other files keep the preference
  // parked while rendering Line.
  ReviewDiffModeSelected(ReviewDiffMode)
  ToggleReviewDiffIgnoreComments
  ToggleReviewDiffIgnoreTests
  // Toggle one top-level entry in the Token/Tree multi-diff container.
  SemanticReviewSectionToggled(String)
  // DiffEditor's provider transaction also controls whether its existing
  // cyclic change-navigation commands have a target.
  ReviewDiffNavigationAvailabilityChanged(Bool)
  RevealPreviousReviewDiffChange
  RevealNextReviewDiffChange
  // Continue multi-diff navigation in another Token/Tree section. `true`
  // reveals the final change when moving backward; `false` reveals the first.
  RevealSemanticReviewSectionChange(String, Bool)
  // Mark the active changed-file review as reviewed, or return it to the
  // unreviewed queue. Ordinary file tabs ignore the action.
  ToggleReviewProgress
  // Select the ordinary `.mbti` tab's rendered diagram or source. Reviews,
  // history comparisons, and non-MBTI documents ignore the action.
  MbtiViewModeSelected(MbtiViewMode)
  // Select an ordinary Markdown tab's rendered view or its source. Reviews,
  // history comparisons, and non-Markdown documents ignore the action.
  MarkdownViewModeSelected(MarkdownViewMode)
  // Select an ordinary `moon.mod` tab's package dependency graph or source.
  // Reviews, history comparisons, and non-manifest documents ignore it.
  MoonModViewModeSelected(MoonModViewMode)
  // One Host-side `moon tree --package --json` request settled. The complete
  // owner/epoch/path/generation tuple fences checkout and close/reopen races.
  PackageGraphRequestLoaded(
    owner~ : @interop.ConversationIdentity,
    epoch~ : Int32,
    path~ : @common.Uri,
    generation~ : Int32,
    source~ : String,
  )
  PackageGraphRequestFailed(
    owner~ : @interop.ConversationIdentity,
    epoch~ : Int32,
    path~ : @common.Uri,
    generation~ : Int32,
    message~ : String,
  )
  // The visible DiffEditor publishes only its current projected hunk. The
  // reducer validates exact row, diff generation, and surface generation.
  ReviewActiveHunkChanged(
    ready~ : Bool,
    change~ : ChangedFile,
    review_generation~ : Int32,
    surface_generation~ : Int32,
    hunk~ : ReviewHunk?,
    file_changes~ : ReviewHunk?,
    position~ : ReviewHunkPosition?,
  )
  ToggleActiveReviewHunk
  ToggleReviewHunk(
    change~ : ChangedFile,
    review_generation~ : Int32,
    surface_generation~ : Int32,
    hunk~ : ReviewHunk,
    file_changes~ : ReviewHunk?,
    position~ : ReviewHunkPosition?,
  )
  // One `git.original_file` request settled. `path` is always the current
  // changed path (the dock/document key), even when the host read its rename
  // source from `original_path`.
  GitOriginalLoaded(
    owner~ : @interop.ConversationIdentity,
    path~ : @common.Uri,
    generation~ : Int32,
    background~ : Bool,
    original~ : @protocol.GitOriginalFileReply,
  )
  GitOriginalFailed(
    owner~ : @interop.ConversationIdentity,
    path~ : @common.Uri,
    generation~ : Int32,
    background~ : Bool,
    message~ : String,
  )
  HistoryBlobLoaded(
    owner~ : @interop.ConversationIdentity,
    key~ : String,
    generation~ : Int32,
    side~ : HistoryDiffSide,
    blob~ : @protocol.GitOriginalFileReply,
  )
  HistoryBlobFailed(
    owner~ : @interop.ConversationIdentity,
    key~ : String,
    generation~ : Int32,
    side~ : HistoryDiffSide,
    message~ : String,
  )
  // A Definition/References result accepted by the Viewer's location opener.
  // Carry the captured owner so a conversation switch that races the async
  // request cannot open the target in the next workspace.
  OpenNavigationLocation(
    owner~ : @interop.ConversationIdentity,
    path~ : @common.Uri,
    range~ : @common.Range,
    cloud_epoch~ : Int32?,
  )
  // `file` is the decoded reply (content + address, or a withheld-file
  // case). `range`, when present, is a jumped-to symbol's one-based range,
  // revealed in the viewer once the file loads. The caret stays collapsed at
  // its start while an independent exact-symbol or whole-line decoration makes
  // the destination visible without opening selection-driven Comment UI.
  // `annotation`, when present (an annotation chip's jump), is the user's
  // comment text,
  // re-shown as an editor bubble over `range`. A plain tree click leaves
  // both `None`. `file_link_generation` identifies the explicit editor
  // navigation that started this read. Positioned transcript links supply the
  // captured click generation; direct file, symbol, and mention opens use the
  // current generation. It fences the viewer navigation while still allowing
  // a late reply to settle a loading tab when no newer read owns that path.
  // `review_generation` is present only for the working-tree half of a
  // changed-row open.
  FileLoaded(
    owner~ : @interop.ConversationIdentity,
    epoch~ : Int32,
    path~ : @common.Uri,
    name~ : String,
    file~ : FileContent,
    file_link_generation~ : Int32?,
    review_generation~ : Int32?,
    range~ : @common.Range?,
    annotation~ : String?,
  )
  // A read failure carries the same path/generation identities as success so
  // a stale navigation read can settle its loading tab without surfacing an
  // error, and a stale review read cannot replace its successor. Background
  // reads leave both generation fields `None`.
  FileFailed(
    owner~ : @interop.ConversationIdentity,
    epoch~ : Int32,
    path~ : @common.Uri,
    file_link_generation~ : Int32?,
    review_generation~ : Int32?,
    message~ : Failure,
  )
  // An `fs.watch` request rejection or an asynchronous watcher failure. The
  // generation identifies the exact watcher configuration that produced it.
  FileWatchFailed(
    channel~ : @interop.ChannelId,
    root~ : @common.Uri,
    generation~ : String,
    message~ : Failure,
  )
  // A new watcher sends `changes=None` once it is attached, requesting a full
  // baseline reconciliation. Later pushes contain the exact debounced events.
  FsChanged(
    root~ : @common.Uri,
    generation~ : String,
    changes~ : Array[FileChange]?,
  )
  // The conversation's agent run finished: the workspace has settled, so
  // re-check the active MoonBit file's module. The pruned watcher cannot see
  // edits outside open files and listed directories, and an agent turn
  // routinely writes files the panel never shows — the finish boundary is
  // the one cheap signal that covers them. `owner` fences a background
  // conversation's finish.
  RunSettled(owner~ : @interop.ConversationIdentity)
  WorkspaceInvalidated(
    owner~ : @interop.ConversationIdentity,
    auth_epoch~ : Int32,
  )
  FileVersionChecked(
    owner~ : @interop.ConversationIdentity,
    epoch~ : Int32,
    path~ : @common.Uri,
    sig~ : String,
    unchanged~ : Bool,
  )
  // Files outside the checkout, or whose watcher failed, share one stat tick.
  RefreshExternalFiles
  // A `stat_files` reply: each open tab's current mtime signature, or that
  // the file is gone or could not be inspected. Owner plus request epoch
  // fence a request that outlived either its conversation or checkout.
  // External polls only compare file signatures; workspace changes can also
  // invalidate diagnostics without changing the active document itself.
  StatsLoaded(
    owner~ : @interop.ConversationIdentity,
    epoch~ : Int32,
    stats~ : Array[FileStat],
    recheck_diagnostics~ : Bool,
  )
  // The language server's diagnostics returned by `lsp_open`. The full owner
  // fences a reply that lost a device/session switch while the request ran.
  DiagnosticsLoaded(
    owner~ : @interop.ConversationIdentity,
    epoch~ : Int32,
    absolute~ : @common.Uri,
    diagnostics~ : Array[@protocol.LspDiagnostic],
  )
  CloudDiagnosticsPublished(
    root~ : @common.Uri,
    generation~ : String,
    path~ : String,
    diagnostics~ : Array[@protocol.LspDiagnostic],
  )
  // A later diagnostics push from the host. The wire event is channel-scoped
  // but carries no session, so the main package first rejects background
  // channels and this handler then verifies the panel still serves it.
  DiagnosticsPublished(
    channel~ : @interop.ChannelId,
    absolute~ : @common.Uri,
    diagnostics~ : Array[@protocol.LspDiagnostic],
  )
  // A user-invoked Definition/References request reached the host but failed.
  // The root app intercepts this message and shows its transient toast; the
  // owner prevents a late reply from surfacing over another conversation.
  LanguageRequestFailed(
    owner~ : @interop.ConversationIdentity,
    message~ : Failure,
    cloud_epoch~ : Int32?,
  )
  // The user commented on a selection in the editor viewer (the
  // agent-feedback inline input). NOT handled by this package's `update`:
  // the comment becomes a chip on the main package's composer draft, so the
  // main update intercepts it there and clears the editor's bubble through
  // `remove_editor_feedback`. `resource` is the viewer model URI the comment
  // was filed under — only the key for that removal; `file` is the file as
  // the conversation names it (workspace-relative, recorded when the panel
  // opened the file). `quote` is the selected text (rendered text for Markdown);
  // the range locates its source independently. `feedback_id`
  // addresses the bubble to clear.
  EditorCommentAdded(
    resource~ : ModelUri,
    file~ : @pathx.Relative,
    range~ : @common.Range,
    quote~ : String,
    comment~ : String,
    feedback_id~ : String,
  )
  // Submit feedback already attached by the root through its ordinary send path.
  ApplyAllFeedback
  // Viewer submissions follow the comment-added event and carry the resource
  // identity so the root routes them to the owning composer's send behavior.
  ApplyEditorFeedback(ModelUri)
  // The user submitted a comment from a full-diff surface. Both line domains
  // cross the package boundary: additions/context use the modified number,
  // while an original-pane selection remains identifiable to the composer
  // without pretending it exists in the working document.
  // Like `EditorCommentAdded`, the main update intercepts this message and
  // turns it into a deduplicated annotation chip.
  DiffCommentAdded(
    file~ : @pathx.Relative,
    original_line_number~ : Int32?,
    modified_line_number~ : Int32?,
    quote~ : String,
    comment~ : String,
    // Present when the comment came from the original-side code kernel.
    resource~ : ModelUri?,
    feedback_id~ : String?,
  )
}

///|
/// Workspace membership is derived for each operation; it is not document identity.
fn Ctx::relative(self : Ctx, file : @common.Uri) -> @pathx.Relative? {
  self.root().bind(root => @resource.relative_to(file, root))
}

///|
fn Ctx::resource(self : Ctx, path : @pathx.Relative) -> @common.Uri? {
  self.root().map(root => @resource.join_relative(root, path))
}

///|
/// A parent listing invalidated a pending read. Explicit opens coalesce one
/// retry after its stale reply drains, keeping replies unambiguous per path.
#derive(Eq)
enum RemovedDirectoryRead {
  DiscardReply
  RetryAfterReply
}

///|
/// The background review requests after the reply for `path` at `generation`
/// settles: a background reply for the newest request retires that request,
/// every other reply leaves the map untouched.
fn State::settled_background_review(
  self : State,
  path : @common.Uri,
  generation : Int32,
  background : Bool,
) -> Map[@common.Uri, Int32] {
  guard background &&
    self.background_review_requests.get(path) is Some(requested) &&
    requested == generation else {
    return self.background_review_requests
  }
  let requests = self.background_review_requests.copy()
  requests.remove(path)
  requests
}
