// State-transition coverage for the quick pick. Commands are intentionally
// opaque here; these tests assert that only the matching owner/query/generation
// can change the plain-data state, and that the Host cache session survives the
// failures it is designed to survive. What the palette *shows* is covered by
// the black-box tests against its rendered markup.

///|
fn test_emit() -> @cmd.Emit[Msg] {
  @cmd.Emit(_ => @cmd.none)
}

///|
fn test_owner() -> @interop.ConversationKey {
  { channel: @interop.ChannelId::Local, session: "desktop-test", }
}

///|
fn test_uri(path : String) -> @common.Uri raise {
  guard @resource.of_path(@interop.ChannelId::Local, path) is Some(resource) else {
    fail("test resource path was invalid: \{path}")
  }
  resource
}

///|
fn test_input(
  root? : @common.Uri,
  owner? : @interop.ConversationKey,
  open_files~ : Array[@pathx.Relative] = [],
  active_file? : @pathx.Relative,
) -> Input {
  {
    owner: Host(owner.unwrap_or(test_owner())),
    cloud_access: None,
    root,
    open_files,
    active_file,
  }
}

///|
fn test_symbol(name : String, path : String) -> @symbols.Symbol {
  {
    name,
    kind: Some(12),
    container: Some("Parser"),
    path,
    range: @common.Range(5, 2, 5, 13),
  }
}

///|
/// Open the palette and keep only the state: these tests assert on plain data.
fn State::begin(self : State, input : Input, provider : Provider) -> State {
  let (_, next) = self.open(test_emit(), input, provider)
  next
}

///|
/// Apply one message and keep only the state.
fn State::step(self : State, msg : Msg, input : Input) -> State {
  let (_, next, _) = self.handle(test_emit(), msg, input)
  next
}

///|
fn State::is_open(self : State) -> Bool {
  self.open is Some(_)
}

///|
fn State::settle(self : State, input : Input) -> State {
  let (_, next) = self.reconcile(test_emit(), input)
  next
}

///|
test "opening picks a provider and re-entering rewrites only its prefix" {
  let input = test_input(root=test_uri("/work/proj"))
  let opened = State::empty().begin(input, Files)
  guard opened.open is Some(first) else {
    fail("the shortcut should open the palette")
  }
  assert_eq(first.value, "")
  assert_true(first.provider() is Files)
  assert_eq(first.items.length(), 0)
  let changed = opened.step(ValueChanged("parse"), input)
  guard changed.open is Some(files) else {
    fail("typing should keep the palette open")
  }
  assert_eq(files.value, "parse")
  assert_true(files.provider() is Files)
  let symbols_state = changed.begin(input, Symbols)
  guard symbols_state.open is Some(symbols) else {
    fail("switching providers should keep the palette open")
  }
  assert_eq(symbols.value, "#parse")
  assert_eq(symbols.query(), "parse")
  assert_true(symbols.phase is Debouncing)
  let generation = symbols.generation
  // Invoking the provider that is already selected only restores focus.
  let refocused = symbols_state.begin(input, Symbols)
  guard refocused.open is Some(same) else { fail("palette expected") }
  assert_eq(same.value, "#parse")
  assert_eq(same.generation, generation)
  let back = refocused.begin(input, Files)
  guard back.open is Some(back) else { fail("palette expected") }
  assert_eq(back.value, "parse")
  assert_true(back.provider() is Files)
  // A palette opened straight onto symbols starts querying immediately: there
  // is no keystroke to debounce.
  let fresh_symbols = State::empty().begin(input, Symbols)
  guard fresh_symbols.open is Some(fresh) else { fail("palette expected") }
  assert_eq(fresh.value, "#")
  assert_true(fresh.phase is Loading)
}

///|
test "a root that arrives after opening restarts both providers once" {
  let rootless = test_input()
  let waiting = State::empty().begin(rootless, Files)
  guard waiting.open is Some(pending) &&
    waiting.cache.loading_key is Some(cache_key) else {
    fail("rootless Quick Open should wait for its file cache")
  }
  assert_eq(waiting.cache.root, None)
  let placed = test_input(root=test_uri("/work/api"))
  // The same state and input must produce the same plain-data result, and a
  // second reconciliation against an unchanged root must not restart again.
  let first = waiting.settle(placed)
  assert_true(first == waiting.settle(placed))
  assert_true(first.settle(placed) == first)
  assert_eq(first.cache.root, Some(test_uri("/work/api")))
  guard first.cache.loading_key is Some(restarted_key) else {
    fail("the arriving root should restart file-cache population")
  }
  assert_true(restarted_key != cache_key)
  guard first.open is Some(retrying) else {
    fail("the arriving root should leave the picker open")
  }
  assert_eq(retrying.generation, pending.generation + 1)
  assert_true(retrying.phase is Loading)
  let symbol_waiting = State::empty().begin(rootless, Symbols)
  guard symbol_waiting.open is Some(symbol_pending) else {
    fail("rootless symbol Quick Open should remain open")
  }
  let symbol_first = symbol_waiting.settle(placed)
  assert_true(symbol_first == symbol_waiting.settle(placed))
  guard symbol_first.open is Some(symbol_retrying) else {
    fail("the arriving root should leave the symbol picker open")
  }
  assert_eq(symbol_retrying.generation, symbol_pending.generation + 1)
  assert_eq(symbol_retrying.query(), symbol_pending.query())
  assert_true(symbol_retrying.phase is Loading)
  // A reply minted against the previous root cannot settle the restarted run.
  let stale = symbol_first.step(
    SymbolsLoaded(
      owner=Host(test_owner()),
      query=symbol_pending.query(),
      generation=symbol_pending.generation,
      items=[test_symbol("stale", "src/old.mbt")],
    ),
    placed,
  )
  assert_true(stale == symbol_first)
}

///|
test "file Quick Open populates a cache session before adopting ranked rows" {
  let input = test_input(
    root=test_uri("/work/proj"),
    open_files=[Relative("src/open.mbt"), Relative("src/active.mbt")],
    active_file=Relative("src/active.mbt"),
  )
  let opened = State::empty().begin(input, Files)
  guard opened.open is Some(loading) else { fail("palette expected") }
  guard opened.cache.loading_key is Some(cache_key) else {
    fail("opening should populate a cache")
  }
  assert_true(opened.cache.active_key is None)
  assert_true(loading.phase is Loading)
  // Open tabs are immediately useful rows while the Host index warms.
  assert_eq(loading.items.map(item => item.detail()), [
    "src/active.mbt", "src/open.mbt",
  ])
  let populated = opened.step(
    FileCacheLoaded(
      owner=test_owner(),
      cache_key~,
      generation=loading.generation,
    ),
    input,
  )
  assert_eq(populated.cache.active_key, Some(cache_key))
  assert_true(populated.cache.loading_key is None)
  let indexed = populated.step(
    FilesLoaded(
      owner=test_owner(),
      cache_key~,
      query="",
      generation=loading.generation,
      files=[
        Relative("src/open.mbt"),
        Relative("src/other.mbt"),
        Relative("src/active.mbt"),
      ],
    ),
    input,
  )
  guard indexed.open is Some(ready) else { fail("palette expected") }
  assert_true(ready.phase is Ready)
  assert_eq(ready.items.map(item => item.detail()), [
    "src/active.mbt", "src/open.mbt", "src/other.mbt",
  ])
  let filtered = indexed.step(ValueChanged("other"), input)
  guard filtered.open is Some(filtered) else { fail("palette expected") }
  assert_eq(filtered.items.map(item => item.detail()), ["src/other.mbt"])
}

///|
test "an initial file cache failure is visible and retryable" {
  let input = test_input(root=test_uri("/work/proj"))
  let opened = State::empty().begin(input, Files)
  guard opened.open is Some(initial) else { fail("palette expected") }
  guard opened.cache.loading_key is Some(cache_key) else {
    fail("cache load expected")
  }
  let failed = opened.step(
    FileCacheRequestFailed(
      owner=test_owner(),
      cache_key~,
      generation=initial.generation,
    ),
    input,
  )
  guard failed.open is Some(failure) else { fail("palette expected") }
  assert_true(failure.phase is Failed)
  assert_true(failed.cache.active_key is None)
  assert_true(failed.cache.loading_key is None)
  let retrying = failed.step(ValueChanged("src"), input)
  guard retrying.open is Some(pending) else { fail("palette expected") }
  assert_true(pending.phase is Debouncing)
  assert_true(retrying.cache.loading_key is Some(_))
}

///|
test "reopening while cache population is running does not start another load" {
  let input = test_input(root=test_uri("/work/proj"))
  let opened = State::empty().begin(input, Files)
  guard opened.cache.loading_key is Some(first_key) else {
    fail("cache load expected")
  }
  let dismissed = opened.step(Dismiss, input)
  assert_false(dismissed.is_open())
  let reopened = dismissed.begin(input, Files)
  guard reopened.open is Some(second) else { fail("palette expected") }
  assert_true(second.generation > 1)
  assert_eq(reopened.cache.loading_key, Some(first_key))
  assert_true(reopened.cache.active_key is None)
}

///|
test "file cache keeps the previous key until replacement succeeds" {
  let input = test_input(root=test_uri("/work/proj"))
  let seeded = {
    ..State::empty(),
    cache: {
      owner: Some(test_owner()),
      root: Some(test_uri("/work/proj")),
      active_key: Some("old-cache"),
      loading_key: None,
    },
  }
  let opened = seeded.begin(input, Files)
  guard opened.open is Some(initial) else { fail("palette expected") }
  guard opened.cache.loading_key is Some(replacement) else {
    fail("a replacement cache should warm on each picker run")
  }
  assert_eq(opened.cache.active_key, Some("old-cache"))
  assert_true(initial.phase is Loading)
  let cached = opened.step(
    FilesLoaded(
      owner=test_owner(),
      cache_key="old-cache",
      query="",
      generation=initial.generation,
      files=[Relative("src/main.mbt"), Relative("README.md")],
    ),
    input,
  )
  guard cached.open is Some(ready) else { fail("palette expected") }
  assert_true(ready.phase is Ready)
  assert_eq(ready.items.map(item => item.detail()), [
    "src/main.mbt", "README.md",
  ])
  let refresh_failed = cached.step(
    FileCacheRequestFailed(
      owner=test_owner(),
      cache_key=replacement,
      generation=ready.generation,
    ),
    input,
  )
  guard refresh_failed.open is Some(still_ready) else {
    fail("palette expected")
  }
  assert_true(still_ready.phase is Ready)
  assert_eq(still_ready.items.map(item => item.detail()), [
    "src/main.mbt", "README.md",
  ])
  assert_eq(refresh_failed.cache.active_key, Some("old-cache"))
  assert_true(refresh_failed.cache.loading_key is None)
  let changed = refresh_failed.step(ValueChanged("src"), input)
  guard changed.open is Some(debouncing) else { fail("palette expected") }
  assert_true(debouncing.phase is Debouncing)
  assert_eq(debouncing.items.map(item => item.detail()), ["src/main.mbt"])
  let stale = changed.step(
    FilesLoaded(
      owner=test_owner(),
      cache_key="old-cache",
      query="",
      generation=ready.generation,
      files=[Relative("wrong.mbt")],
    ),
    input,
  )
  guard stale.open is Some(still_debouncing) else { fail("palette expected") }
  assert_true(still_debouncing.phase is Debouncing)
  assert_eq(still_debouncing.items.map(item => item.detail()), ["src/main.mbt"])
  let loading = stale.step(
    FilesDue(owner=test_owner(), query="src", generation=debouncing.generation),
    input,
  )
  guard loading.open is Some(in_flight) else { fail("palette expected") }
  assert_true(in_flight.phase is Loading)
  let loaded = loading.step(
    FilesLoaded(
      owner=test_owner(),
      cache_key="old-cache",
      query="src",
      generation=in_flight.generation,
      files=[Relative("src/current.mbt")],
    ),
    input,
  )
  guard loaded.open is Some(current) else { fail("palette expected") }
  assert_true(current.phase is Ready)
  assert_eq(current.items.map(item => item.detail()), ["src/current.mbt"])
}

///|
test "leading hash switches providers and fences stale symbol replies" {
  let input = test_input(root=test_uri("/work/proj"))
  let opened = State::empty().begin(input, Symbols)
  guard opened.open is Some(initial) else { fail("palette expected") }
  let changed = opened.step(ValueChanged("#parse"), input)
  guard changed.open is Some(pending) else { fail("palette expected") }
  let item = test_symbol("parse_hover", "src/main.mbt")
  let stale = changed.step(
    SymbolsLoaded(
      owner=Host(test_owner()),
      query="",
      generation=initial.generation,
      items=[item],
    ),
    input,
  )
  guard stale.open is Some(still_pending) else {
    fail("a stale reply must not close the palette")
  }
  assert_true(still_pending.phase is Debouncing)
  assert_eq(still_pending.items.length(), 0)
  let files = stale.step(ValueChanged("parse"), input)
  guard files.open is Some(files_open) else { fail("palette expected") }
  assert_true(files_open.provider() is Files)
  let still_files = files.step(
    SymbolsLoaded(
      owner=Host(test_owner()),
      query=pending.query(),
      generation=pending.generation,
      items=[item],
    ),
    input,
  )
  guard still_files.open is Some(current) else { fail("palette expected") }
  assert_true(current.provider() is Files)
  assert_eq(current.items.length(), 0)
}

///|
test "symbol Quick Open distinguishes failure from an empty result" {
  let input = test_input(root=test_uri("/work/proj"))
  let opened = State::empty().begin(input, Symbols)
  let changed = opened.step(ValueChanged("#missing"), input)
  guard changed.open is Some(pending) else { fail("palette expected") }
  let loading = changed.step(
    SymbolsDue(
      owner=Host(test_owner()),
      query=pending.query(),
      generation=pending.generation,
    ),
    input,
  )
  guard loading.open is Some(in_flight) else { fail("palette expected") }
  assert_true(in_flight.phase is Loading)
  let failed = loading.step(
    SymbolsRequestFailed(
      owner=Host(test_owner()),
      query=pending.query(),
      generation=pending.generation,
    ),
    input,
  )
  guard failed.open is Some(failure) else { fail("palette expected") }
  assert_true(failure.phase is Failed)
  assert_eq(failure.items.length(), 0)
  let loaded = loading.step(
    SymbolsLoaded(
      owner=Host(test_owner()),
      query=pending.query(),
      generation=pending.generation,
      items=[],
    ),
    input,
  )
  guard loaded.open is Some(empty) else { fail("palette expected") }
  assert_true(empty.phase is Ready)
  assert_eq(empty.items.length(), 0)
}

///|
test "symbols without a source path are dropped from the rows" {
  let input = test_input(root=test_uri("/work/proj"))
  let opened = State::empty().begin(input, Symbols)
  guard opened.open is Some(search) else { fail("palette expected") }
  let ready = opened.step(
    SymbolsLoaded(
      owner=Host(test_owner()),
      query=search.query(),
      generation=search.generation,
      items=[test_symbol("placed", "src/main.mbt"), test_symbol("unplaced", "")],
    ),
    input,
  )
  guard ready.open is Some(rows) else { fail("palette expected") }
  assert_eq(rows.items.map(item => item.name()), ["placed"])
}

///|
fn cloud_test_input(
  account~ : String = "account",
  session~ : String = "cloud-session",
  epoch~ : Int32 = 1,
) -> Input raise {
  guard @resource.cloud_root("https://cloud.moonbitlang.cn", account, session)
    is Some(root) else {
    fail("invalid Cloud root")
  }
  {
    owner: @interop.Cloud(account~, session~),
    cloud_access: Some({ token: "fixture-token", epoch, }),
    root: Some(root),
    open_files: [],
    active_file: None,
  }
}

///|
fn step_silent(state : State, props : Props, msg : Msg) -> State {
  let (next, _) = step(
    test_emit(),
    state,
    props,
    msg,
    on_accept=(_, _, _) => @cmd.none,
    on_dismiss=_ => @cmd.none,
  )
  next
}

///|
test "accepting a row closes the palette and returns its target" {
  let input = test_input(root=test_uri("/work/proj"))
  let ready = State::empty()
    .begin(input, Symbols)
    .step(
      SymbolsLoaded(owner=Host(test_owner()), query="", generation=1, items=[
        test_symbol("parse_hover", "src/main.mbt"),
      ]),
      input,
    )
  let (_, accepted, target) = ready.handle(test_emit(), Pick(0), input)
  assert_false(accepted.is_open())
  assert_eq(
    target,
    Some({ path: "src/main.mbt", range: Some(@common.Range(5, 2, 5, 13)), }),
  )
  let files_input = test_input(root=test_uri("/work/proj"), open_files=[
    Relative("src/open.mbt"),
  ])
  let (_, _, file_target) = State::empty()
    .begin(files_input, Files)
    .handle(test_emit(), Pick(0), files_input)
  assert_eq(file_target, Some({ path: "src/open.mbt", range: None, }))
}

///|
test "Cloud file Quick Open ranks the complete index and fences epochs" {
  let input = cloud_test_input()
  let owner = @interop.Cloud(account="account", session="cloud-session")
  let opened = State::empty().begin(input, Files)
  let loaded = opened
    .step(ValueChanged("src/#literal"), input)
    .step(
      CloudFilesLoaded(owner~, generation=1, files=[
        Relative("src/#literal.mbt"),
        Relative("src/other.mbt"),
      ]),
      input,
    )
  let (_, closed, accepted) = loaded.handle(test_emit(), Pick(0), input)
  assert_false(closed.is_open())
  assert_eq(accepted, Some({ path: "src/#literal.mbt", range: None, }))
  let other = cloud_test_input(account="other")
  let reopened = opened.settle(other).begin(other, Files)
  let (_, late, late_accepted) = reopened.handle(
    test_emit(),
    CloudFilesLoaded(owner~, generation=1, files=[Relative("private.mbt")]),
    other,
  )
  assert_true(late == reopened)
  assert_eq(late_accepted, None)
  assert_false(opened.settle(cloud_test_input(epoch=2)).is_open())
}

///|
test "State::sync handles seq 0, arriving roots, provider switches, and warm cache across closes" {
  let root = test_uri("/work/proj")
  let rootless = test_input()
  let placed = test_input(root~)
  let (_, opened) = State::empty().sync(test_emit(), {
    request: Some({ provider: Files, seq: 0, }),
    input: Some(rootless),
  })
  assert_true(opened.is_open())
  assert_eq(opened.last_seq, Some(0))
  let (_, restarted) = opened.sync(test_emit(), {
    request: Some({ provider: Files, seq: 0, }),
    input: Some(placed),
  })
  guard restarted.open is Some(after_root) else { fail("palette expected") }
  assert_eq(after_root.root, Some(root))
  let loading_key = restarted.cache.loading_key.unwrap()
  let typed = restarted
    .step(
      FileCacheLoaded(
        owner=test_owner(),
        cache_key=loading_key,
        generation=after_root.generation,
      ),
      placed,
    )
    .step(ValueChanged("main"), placed)
  let (_, switched) = typed.sync(test_emit(), {
    request: Some({ provider: Symbols, seq: 2, }),
    input: Some(placed),
  })
  guard switched.open is Some(sym_open) else { fail("palette expected") }
  assert_eq(sym_open.value, "#main")
  let (_, closed) = switched.sync(test_emit(), {
    request: None,
    input: Some(placed),
  })
  assert_false(closed.is_open())
  assert_eq(closed.cache.active_key, Some(loading_key))
  let (_, reopened) = closed.sync(test_emit(), {
    request: Some({ provider: Files, seq: 3, }),
    input: Some(placed),
  })
  assert_true(reopened.is_open())
  assert_eq(reopened.cache.active_key, Some(loading_key))
}

///|
test "step fences stale searches, superseded roots, superseded dismissals, and closed cache warmups" {
  let root_a = test_uri("/work/proj-a")
  let root_b = test_uri("/work/proj-b")
  let input_a = test_input(root=root_a, open_files=[Relative("src/a.mbt")])
  let input_b = test_input(
    owner={ channel: @interop.ChannelId::Local, session: "desktop-other", },
    root=root_b,
  )
  let props_a : Props = {
    request: Some({ provider: Files, seq: 7, }),
    input: Some(input_a),
  }
  let (_, files_a) = State::empty().sync(test_emit(), props_a)

  let mut accepted_tag : (Int32, @common.Uri?, Accepted)? = None
  let mut dismissed_seq : Int32? = None
  let (after_pick, _) = step(
    test_emit(),
    files_a,
    props_a,
    Pick(0),
    on_accept=(seq, origin_root, target) => {
      accepted_tag = Some((seq, origin_root, target))
      @cmd.none
    },
    on_dismiss=seq => {
      dismissed_seq = Some(seq)
      @cmd.none
    },
  )
  assert_false(after_pick.is_open())
  assert_eq(
    accepted_tag,
    Some((7, Some(root_a), { path: "src/a.mbt", range: None, })),
  )
  let (after_trailing, _) = step(
    test_emit(),
    after_pick,
    props_a,
    Dismiss,
    on_accept=(_, _, _) => @cmd.none,
    on_dismiss=seq => {
      dismissed_seq = Some(seq)
      @cmd.none
    },
  )
  assert_false(after_trailing.is_open())
  assert_eq(dismissed_seq, None)

  let props_sym : Props = {
    request: Some({ provider: Symbols, seq: 1, }),
    input: Some(input_a),
  }
  let (_, sym_open) = State::empty().sync(test_emit(), props_sym)
  let debouncing = step_silent(sym_open, props_sym, ValueChanged("#foo"))
  guard debouncing.open is Some(pending) else { fail("palette expected") }
  let retired = step_silent(
    debouncing,
    { request: None, input: Some(input_b), },
    SymbolsDue(
      owner=Host(test_owner()),
      query=pending.query(),
      generation=pending.generation,
    ),
  )
  assert_false(retired.is_open())

  let rebound_props : Props = {
    request: Some({ provider: Files, seq: 7, }),
    input: Some(test_input(root=root_b)),
  }
  let mut accepted_rebound = false
  let (reconciled, _) = step(
    test_emit(),
    files_a,
    rebound_props,
    Pick(0),
    on_accept=(_, _, _) => {
      accepted_rebound = true
      @cmd.none
    },
    on_dismiss=_ => @cmd.none,
  )
  assert_false(accepted_rebound)
  guard reconciled.open is Some(after_rebind) else { fail("palette expected") }
  assert_eq(after_rebind.root, Some(root_b))

  let typed = step_silent(files_a, props_a, ValueChanged("abc"))
  let switched_req : Props = {
    request: Some({ provider: Symbols, seq: 8, }),
    input: Some(input_a),
  }
  let kept = step_silent(typed, switched_req, Dismiss)
  assert_true(kept.is_open())
  let switched = step_silent(kept, switched_req, SyncInput)
  guard switched.open is Some(after_switch) else { fail("palette expected") }
  assert_eq(after_switch.value, "#abc")

  let loading_key = files_a.cache.loading_key.unwrap()
  let (_, closed_a) = files_a.sync(test_emit(), { request: None, input: None, })
  let warmed_closed = step_silent(
    closed_a,
    { request: None, input: None, },
    FileCacheLoaded(
      owner=test_owner(),
      cache_key=loading_key,
      generation=files_a.generation,
    ),
  )
  assert_false(warmed_closed.is_open())
  assert_eq(warmed_closed.cache.active_key, Some(loading_key))
}
