// Unified Quick Open for the native desktop and the browser console. This is
// Workbench chrome: the package owns provider-prefix state, result navigation,
// and the Host file-search cache session. The shell owns the global shortcut
// that opens it, the modal exclusions that decide whether it may open at all,
// and the editor path that an accepted row reaches.

///|
/// Which provider owns the palette. Files are the default provider; a leading
/// `#` in the visible input selects workspace symbols.
#derive(Eq, Debug)
pub(all) enum Provider {
  Files
  Symbols
}

///|
fn Provider::prefix(self : Provider) -> String {
  match self {
    Files => ""
    Symbols => "#"
  }
}

///|
/// One selectable row. File rows open without a range; symbol rows retain the
/// precise range returned by MoonIDE.
#derive(Eq)
priv enum Item {
  FileRow(@files.Match)
  SymbolRow(@symbols.Symbol)
}

///|
/// File and symbol queries wait briefly while the user types. `Ready`
/// deliberately includes an empty result; `Failed` is reserved for
/// bridge/request failure.
#derive(Eq)
priv enum Phase {
  Debouncing
  Loading
  Ready
  Failed
}

///|
/// One open palette run. `value` is the exact text shown in the input,
/// including the `#` provider prefix when symbols are active. `owner` and
/// `root` are the conversation identity captured when the run started, so
/// `reconcile` can tell a shell change from a no-op. `generation` separates
/// successive queries even when their text is identical.
#derive(Eq)
priv struct Open {
  owner : @interop.ConversationIdentity
  cloud_access : @cloud_client.Access?
  /// Cloud's complete file index once `phase` is `Ready`; empty for Host runs,
  /// whose rows come from bounded Host queries.
  cloud_files : Array[@pathx.Relative]
  root : @common.Uri?
  value : String
  items : Array[Item]
  selected : Int32
  phase : Phase
  generation : Int32
}

///|
/// Frontend half of VS Code's FileQueryCacheState. `active_key` remains usable
/// while `loading_key` warms a replacement for the same root, so a failed
/// replacement cannot evict the last good cache. It outlives one palette run:
/// reopening reuses a compatible warm cache instead of paying for it again.
#derive(Eq)
priv struct FileQueryCache {
  owner : @interop.ConversationKey?
  root : @common.Uri?
  active_key : String?
  loading_key : String?
}

///|
/// Monotonic open/switch request controlled by the shell. Incrementing `seq`
/// lets repeated shortcuts refocus an already-open palette or switch its
/// provider while preserving the query suffix.
#derive(Eq, Debug)
pub(all) struct OpenRequest {
  provider : Provider
  seq : Int32
}

///|
/// The palette's whole state, private to the component cell. `cache` and
/// `generation` outlive a single modal open/close cycle so reopening reuses
/// a compatible warm Host cache and old replies can never become current.
#derive(Eq)
priv struct State {
  open : Open?
  last_seq : Int32?
  /// Page-level counter, kept across close so an old reply cannot become
  /// current again by reopening the palette.
  generation : Int32
  cache : FileQueryCache
}

///|
fn State::empty() -> State {
  {
    open: None,
    last_seq: None,
    generation: 0,
    cache: { owner: None, root: None, active_key: None, loading_key: None, },
  }
}

///|
/// Conversation and checkout identity searched by Quick Open. Owned by the
/// shell without touching editor tab or file-index projections.
#derive(Eq)
pub struct Scope {
  owner : @interop.ConversationIdentity
  cloud_access : @cloud_client.Access?
  root : @common.Uri?
}

///|
pub fn Scope::host(
  owner~ : @interop.ConversationKey,
  root? : @common.Uri,
) -> Scope {
  { owner: Host(owner), cloud_access: None, root, }
}

///|
/// Cloud has a complete file index, independently of a connected engine host.
pub fn Scope::cloud(
  owner~ : @interop.ConversationIdentity,
  root~ : @common.Uri,
  access~ : @cloud_client.Access,
) -> Scope {
  { owner, cloud_access: Some(access), root: Some(root), }
}

///|
/// Cloud symbol queries require access to the selected Cloud workspace.
pub fn Scope::supports(self : Scope, provider : Provider) -> Bool {
  provider is Files || self.owner is Host(_) || self.cloud_access is Some(_)
}

///|
/// Workspace data read by one palette run, assembled internally from `Props`.
#derive(Eq)
priv struct Input {
  owner : @interop.ConversationIdentity
  cloud_access : @cloud_client.Access?
  root : @common.Uri?
  open_files : Array[@pathx.Relative]
  active_file : @pathx.Relative?
}

///|
/// Internal snapshot combining the component's reactive `Val` inputs.
#derive(Eq)
priv struct Props {
  request : OpenRequest?
  input : Input?
}

///|
/// A row the user accepted. The palette has already closed itself by the time
/// this is emitted; opening the target is the shell's transition.
#derive(Eq, @debug.Debug)
pub(all) struct Accepted {
  path : String
  range : @common.Range?
}

///|
priv enum Msg {
  SyncInput
  ValueChanged(String)
  CloudFilesLoaded(
    owner~ : @interop.ConversationIdentity,
    generation~ : Int32,
    files~ : Array[@pathx.Relative],
  )
  CloudFilesFailed(owner~ : @interop.ConversationIdentity, generation~ : Int32)
  FilesDue(
    owner~ : @interop.ConversationKey,
    query~ : String,
    generation~ : Int32,
  )
  FileCacheLoaded(
    owner~ : @interop.ConversationKey,
    cache_key~ : String,
    generation~ : Int32,
  )
  FileCacheRequestFailed(
    owner~ : @interop.ConversationKey,
    cache_key~ : String,
    generation~ : Int32,
  )
  FilesLoaded(
    owner~ : @interop.ConversationKey,
    cache_key~ : String,
    query~ : String,
    generation~ : Int32,
    files~ : Array[@pathx.Relative],
  )
  FilesRequestFailed(
    owner~ : @interop.ConversationKey,
    cache_key~ : String,
    query~ : String,
    generation~ : Int32,
  )
  SymbolsDue(
    owner~ : @interop.ConversationIdentity,
    query~ : String,
    generation~ : Int32,
  )
  SymbolsLoaded(
    owner~ : @interop.ConversationIdentity,
    query~ : String,
    generation~ : Int32,
    items~ : Array[@symbols.Symbol],
  )
  SymbolsRequestFailed(
    owner~ : @interop.ConversationIdentity,
    query~ : String,
    generation~ : Int32,
  )
  Move(Int32)
  Select(Int32)
  Pick(Int32)
  Dismiss
}

///|
/// Which provider the visible input currently selects.
fn Open::provider(self : Open) -> Provider {
  if self.value.has_prefix("#") {
    Symbols
  } else {
    Files
  }
}

///|
/// Provider-local query: file input verbatim, symbol input without exactly one
/// leading `#`.
fn Open::query(self : Open) -> String {
  match self.provider() {
    Files => self.value
    Symbols => self.value[1:].to_owned()
  }
}

///|
fn Open::current(self : Open) -> Item? {
  self.items.get(self.selected)
}

///|
/// Rewrite only the provider prefix, preserving the visible query suffix.
fn value_for_provider(value : String, provider : Provider) -> String {
  let suffix = if value.strip_prefix("#") is Some(rest) {
    rest.to_owned()
  } else {
    value
  }
  provider.prefix() + suffix
}

///|
fn Item::name(self : Item) -> String {
  match self {
    FileRow(file) => file.name
    SymbolRow(symbol) => symbol.name
  }
}

///|
fn Item::detail(self : Item) -> String {
  match self {
    FileRow(file) => file.path.0
    SymbolRow(symbol) => symbol.detail()
  }
}

///|
fn Item::accepted(self : Item) -> Accepted {
  match self {
    FileRow(file) => { path: file.path.0, range: None, }
    SymbolRow(symbol) => { path: symbol.path, range: Some(symbol.range), }
  }
}
