///|
fn test_router() -> (Router, Array[(Session, Int32)], Array[Session]) {
  let acks : Array[(Session, Int32)] = []
  let closes : Array[Session] = []
  let r = Router::new(emit_ack=(session, seq) => acks.push((session, seq)), emit_close=session => {
    closes.push(session)
  })
  (r, acks, closes)
}

///|
fn begin_sent(
  r : Router,
  opening_id~ : String,
  connection~ : Connection,
  transport~ : TransportId,
) -> Unit {
  r.begin_opening(opening_id~, connection~)
  ignore(r.mark_opening_sending(opening_id~, transport~))
}

///|
test "claim_opening on the sole/last opening delivers buffered output before pruning stray chunks" {
  let (r, acks, closes) = test_router()
  let conn = Connection::Host(@interop.Remote("dev-sole"))
  let tid = TransportId::Host(@interop.WebSocket(id=7))
  let claimed_session : Session = {
    connection: conn,
    transport: tid,
    id: "pty-1",
  }
  let stray_session : Session = {
    connection: conn,
    transport: tid,
    id: "pty-stray",
  }
  begin_sent(r, opening_id="open-only", connection=conn, transport=tid)
  r.deliver_output(session=claimed_session, sequence=1, data="b25seS1vdXQ=")
  r.deliver_output(session=stray_session, sequence=9, data="c3RyYXk=")
  assert_true(acks.is_empty())
  // Claiming the sole opening atomically delivers pty-1's output FIRST, then
  // removes the opening and ACKs/prunes unclaimed stray chunks.
  let out : Array[(String, () -> Unit)] = []
  r.claim_opening(opening_id="open-only", session=claimed_session, on_output=(
    data,
    ack,
  ) => out.push((data, ack)))
  assert_eq(out.length(), 1)
  assert_eq(out[0].0, "b25seS1vdXQ=")
  // Stray chunk was pruned & ACKed, while claimed_session waits for xterm's callback.
  assert_eq(acks, [(stray_session, 9)])
  (out[0].1)()
  // One-shot ACK only fires once.
  (out[0].1)()
  assert_eq(acks, [(stray_session, 9), (claimed_session, 1)])
  assert_true(r.pending.is_empty())
  assert_true(r.openings.is_empty())
  assert_true(closes.is_empty())
}

///|
test "concurrent openings on the same transport buffer and claim per-PTY output accurately" {
  let (r, acks, closes) = test_router()
  let conn = Connection::Host(@interop.Remote("dev-1"))
  let tid = TransportId::Host(@interop.WebSocket(id=10))
  let s1 : Session = { connection: conn, transport: tid, id: "pty-1", }
  let s2 : Session = { connection: conn, transport: tid, id: "pty-2", }
  begin_sent(r, opening_id="open-shell", connection=conn, transport=tid)
  begin_sent(r, opening_id="open-cmd", connection=conn, transport=tid)
  r.deliver_output(session=s2, sequence=1, data="Y21kLW91dA==")
  r.deliver_output(session=s1, sequence=1, data="c2hlbGwtcHJvbXB0")
  assert_true(acks.is_empty())
  // Shell A claims pty-1 without disturbing sibling pty-2.
  let shell_out : Array[(String, () -> Unit)] = []
  r.claim_opening(opening_id="open-shell", session=s1, on_output=(data, ack) => {
    shell_out.push((data, ack))
  })
  assert_eq(shell_out.length(), 1)
  assert_eq(shell_out[0].0, "c2hlbGwtcHJvbXB0")
  (shell_out[0].1)()
  (shell_out[0].1)()
  assert_eq(acks, [(s1, 1)])
  // Command B (last opening) claims pty-2 cleanly.
  let cmd_out : Array[(String, () -> Unit)] = []
  r.claim_opening(opening_id="open-cmd", session=s2, on_output=(data, ack) => {
    cmd_out.push((data, ack))
  })
  assert_eq(cmd_out.length(), 1)
  assert_eq(cmd_out[0].0, "Y21kLW91dA==")
  (cmd_out[0].1)()
  assert_eq(acks, [(s1, 1), (s2, 1)])
  // With no active openings left and no live session for pty-2, stray output ACKs immediately.
  r.deliver_output(session=s2, sequence=2, data="c3RyYXk=")
  assert_eq(acks, [(s1, 1), (s2, 1), (s2, 2)])
  assert_true(closes.is_empty())
}

///|
test "cancelling an unsent opening during auth aborts sending without disturbing sibling openings" {
  let (r, acks, closes) = test_router()
  let conn = Connection::Cloud(account="u", session="s-auth", epoch=1)
  let tid = TransportId::Cloud(50)
  // Two openings share Cloud auth (Preparing).
  r.begin_opening(opening_id="cmd-cancel", connection=conn)
  r.begin_opening(opening_id="cmd-keep", connection=conn)
  // User closes cmd-cancel before Cloud auth finishes.
  r.cancel_opening(opening_id="cmd-cancel")
  // Auth finishes: cmd-cancel MUST abort; cmd-keep proceeds.
  assert_false(r.mark_opening_sending(opening_id="cmd-cancel", transport=tid))
  assert_true(r.mark_opening_sending(opening_id="cmd-keep", transport=tid))
  // Once bound to tid, attempting to rebind cmd-keep fails.
  assert_false(
    r.mark_opening_sending(
      opening_id="cmd-keep",
      transport=TransportId::Cloud(51),
    ),
  )
  assert_eq(r.openings.length(), 1)
  assert_true(acks.is_empty())
  assert_true(closes.is_empty())
}

///|
test "cancelling a sent opening closes only its original transport and refuses mismatched transport overrides" {
  let (r, acks, closes) = test_router()
  let conn = Connection::Host(@interop.Remote("dev-2"))
  let tid_a = TransportId::Host(@interop.WebSocket(id=20))
  let tid_b = TransportId::Host(@interop.WebSocket(id=21))
  let sa : Session = { connection: conn, transport: tid_a, id: "pty-a", }
  let sb : Session = { connection: conn, transport: tid_a, id: "pty-b", }
  let sm : Session = { connection: conn, transport: tid_b, id: "pty-m", }
  begin_sent(r, opening_id="open-a", connection=conn, transport=tid_a)
  begin_sent(r, opening_id="open-b", connection=conn, transport=tid_a)
  begin_sent(r, opening_id="open-mismatch", connection=conn, transport=tid_a)
  r.deliver_output(session=sa, sequence=1, data="YQ==")
  r.deliver_output(session=sb, sequence=1, data="Yg==")
  r.cancel_opening(opening_id="open-a")
  r.cancel_opening(opening_id="open-mismatch")
  // Mismatched transport on a cancelled opening must NOT close tid_b.
  assert_true(r.reap_cancelled_opening(opening_id="open-mismatch", session=sm))
  assert_true(closes.is_empty())
  // Matching late reply on original tid_a closes pty-a and ACKs pty-a without
  // touching sibling open-b or pty-b's pending buffer.
  assert_true(r.reap_cancelled_opening(opening_id="open-a", session=sa))
  assert_eq(closes, [sa])
  assert_eq(acks, [(sa, 1)])
  // Sibling open-b is NOT cancelled and still claims pty-b's buffered chunk.
  assert_false(r.reap_cancelled_opening(opening_id="open-b", session=sb))
  let b_out : Array[String] = []
  r.claim_opening(opening_id="open-b", session=sb, on_output=(data, ack) => {
    b_out.push(data)
    ack()
  })
  assert_eq(b_out, ["Yg=="])
  assert_eq(acks, [(sa, 1), (sb, 1)])
}

///|
test "reject_opening releases unclaimed pending chunks once no openings remain" {
  let (r, acks, _) = test_router()
  let conn = Connection::Host(@interop.Remote("dev-reject"))
  let tid = TransportId::Host(@interop.WebSocket(id=25))
  let stray : Session = { connection: conn, transport: tid, id: "pty-stray", }
  begin_sent(r, opening_id="open-fail", connection=conn, transport=tid)
  r.deliver_output(session=stray, sequence=4, data="eA==")
  assert_true(acks.is_empty())
  r.reject_opening(opening_id="open-fail")
  assert_eq(acks, [(stray, 4)])
  assert_true(r.pending.is_empty())
}

///|
test "disconnected transport cannot resurrect liveness or pollute replacement transport with reused PTY id" {
  let (r, acks, closes) = test_router()
  let conn = Connection::Cloud(account="u", session="s-reuse", epoch=1)
  let old_tid = TransportId::Cloud(1)
  let new_tid = TransportId::Cloud(2)
  let old_s : Session = {
    connection: conn,
    transport: old_tid,
    id: "terminal-1",
  }
  let new_s : Session = {
    connection: conn,
    transport: new_tid,
    id: "terminal-1",
  }
  begin_sent(r, opening_id="old-open", connection=conn, transport=old_tid)
  r.disconnect(conn, transport=old_tid)
  assert_true(r.live_transports.is_empty())
  // Start a fresh opening on replacement transport new_tid.
  begin_sent(r, opening_id="new-open", connection=conn, transport=new_tid)
  // Stale output from disconnected old_tid reuses the same pty id "terminal-1".
  r.deliver_output(session=old_s, sequence=1, data="U1RBTEU=")
  // Stale old_tid must NOT resurrect a liveness entry or pollute new_tid.
  assert_true(r.lookup_liveness(conn, old_tid) is None)
  let new_out : Array[String] = []
  r.claim_opening(opening_id="new-open", session=new_s, on_output=(data, ack) => {
    new_out.push(data)
    ack()
  })
  assert_true(new_out.is_empty())
  assert_true(acks.is_empty())
  assert_true(closes.is_empty())
}

///|
test "disconnecting a connection clears liveness even after sync_routes removed all sessions" {
  let (r, acks, _) = test_router()
  let conn = Connection::Host(@interop.Remote("dev-leak"))
  let deferred_acks : Array[() -> Unit] = []
  for i = 1; i <= 20; i = i + 1 {
    let tid = TransportId::Host(@interop.WebSocket(id=i))
    let session : Session = {
      connection: conn,
      transport: tid,
      id: "pty-\{i}",
    }
    r.sync_routes(
      routes=[
        Running(
          key="tab-\{i}",
          session~,
          accepting_input=false,
          notify_accepted=false,
        ),
      ],
      send=_ => (),
      on_output=(_, _, ack) => deferred_acks.push(ack),
      on_paused=(_, _, _) => @cmd.none,
    )
    r.deliver_output(session~, sequence=1, data="b2s=")
    // User closes the last tab: sync_routes removes all sessions & writers
    // BEFORE the socket disconnects.
    r.sync_routes(routes=[], send=_ => (), on_output=(_, _, _) => (), on_paused=(
      _,
      _,
      _,
    ) => @cmd.none)
    r.disconnect(conn)
  }
  assert_true(r.live_transports.is_empty())
  assert_eq(deferred_acks.length(), 20)
  for ack in deferred_acks {
    ack()
  }
  assert_true(acks.is_empty())
}

///|
test "single InputWriter hands off from Opening to Running strictly FIFO with binary records and one-shot accepted notice" {
  let writes : Array[
    (String, Bool, String, (InputWriteFailure?, (@cmd.Cmd) -> Unit) -> Unit),
  ] = []
  let r = Router::new(emit_ack=(_, _) => (), emit_close=_ => (), emit_input=(
    _,
    batch,
    settle,
  ) => {
    writes.push((batch.chunk.data, batch.chunk.binary, batch.token, settle))
    @cmd.none
  })
  let conn = Connection::Host(@interop.Local)
  let tid = TransportId::Host(@interop.LocalBridge)
  let session1 : Session = { connection: conn, transport: tid, id: "pty-1", }
  let paused : Array[(String, String?, InputWriteFailure)] = []
  let accepted : Array[Connection] = []
  let on_paused = (
    key : String,
    session_id : String?,
    failure : InputWriteFailure,
  ) => {
    paused.push((key, session_id, failure))
    @cmd.none
  }
  let on_accepted = (connection : Connection) => {
    accepted.push(connection)
    @cmd.none
  }
  let noop_send : (@cmd.Cmd) -> Unit = _ => ()
  let noop_output : (String, String, () -> Unit) -> Unit = (_, _, _) => ()
  // Unknown tab ignores input silently.
  r.dispatch_input(
    key="tab-1",
    data="ignored",
    binary=false,
    send=noop_send,
    on_paused~,
    on_accepted~,
  )
  assert_true(writes.is_empty())
  // Project tab in Opening phase: keystrokes & binary records buffer in the
  // single Waiting writer without sending yet.
  r.sync_routes(
    routes=[Opening(key="tab-1", connection=conn, accepting_input=true)],
    send=noop_send,
    on_output=noop_output,
    on_paused~,
  )
  let w0 = r.input_writers.get("tab-1").unwrap()
  r.dispatch_input(
    key="tab-1",
    data="before-open",
    binary=false,
    send=noop_send,
    on_paused~,
    on_accepted~,
  )
  r.dispatch_input(
    key="tab-1",
    data="/w==",
    binary=true,
    send=noop_send,
    on_paused~,
    on_accepted~,
  )
  r.dispatch_input(
    key="tab-1",
    data="AA==",
    binary=true,
    send=noop_send,
    on_paused~,
    on_accepted~,
  )
  r.dispatch_input(
    key="tab-1",
    data="after-",
    binary=false,
    send=noop_send,
    on_paused~,
    on_accepted~,
  )
  assert_true(writes.is_empty())
  assert_true(accepted.is_empty())
  // Promote Opening -> Running: exact same writer instance is reused and
  // immediately starts pumping the first pre-open batch.
  let route1 : Route = Running(
    key="tab-1",
    session=session1,
    accepting_input=true,
    notify_accepted=true,
  )
  r.sync_routes(
    routes=[route1],
    send=noop_send,
    on_output=noop_output,
    on_paused~,
  )
  let w1 = r.input_writers.get("tab-1").unwrap()
  assert_true(physical_equal(w0, w1))
  assert_eq(writes.length(), 1)
  assert_eq((writes[0].0, writes[0].1), ("before-open", false))
  // While first batch is still in flight, burst typing and hidden terminal
  // responses enter the SAME writer (no concurrent writer), and notify_accepted
  // fires exactly once.
  for i = 0; i < 200; i = i + 1 {
    r.dispatch_input(
      key="tab-1",
      data="\{i},",
      binary=false,
      send=noop_send,
      on_paused~,
      on_accepted~,
    )
  }
  // Refresh projection mid-flight: same writer stays in place.
  r.sync_routes(
    routes=[
      Running(
        key="tab-1",
        session=session1,
        accepting_input=true,
        notify_accepted=false,
      ),
    ],
    send=noop_send,
    on_output=noop_output,
    on_paused~,
  )
  assert_true(physical_equal(w1, r.input_writers.get("tab-1").unwrap()))
  r.dispatch_input(
    key="tab-1",
    data="\u{1b}[1;1R",
    binary=false,
    send=noop_send,
    on_paused~,
    on_accepted~,
  )
  assert_eq(writes.length(), 1)
  assert_eq(accepted, [conn])
  // Drain in strict FIFO order; duplicate late settlement is ignored.
  (writes[0].3)(None, noop_send)
  (writes[0].3)(None, noop_send)
  assert_eq(writes.length(), 2)
  assert_eq((writes[1].0, writes[1].1), ("/w==", true))
  (writes[1].3)(None, noop_send)
  assert_eq(writes.length(), 3)
  assert_eq((writes[2].0, writes[2].1), ("AA==", true))
  (writes[2].3)(None, noop_send)
  assert_eq(writes.length(), 4)
  let expected_tail = "after-" +
    Array::makei(200, i => "\{i},").join("") +
    "\u{1b}[1;1R"
  assert_eq((writes[3].0, writes[3].1), (expected_tail, false))
  (writes[3].3)(None, noop_send)
  assert_true(w1.queue.active is None && w1.queue.pending.is_empty())
  assert_true(paused.is_empty())
}

///|
test "InputWriter pauses on failure or overflow, fences stale settlements, and discards pre-open input on removal or disconnect" {
  let writes : Array[
    (String, Bool, String, (InputWriteFailure?, (@cmd.Cmd) -> Unit) -> Unit),
  ] = []
  let r = Router::new(emit_ack=(_, _) => (), emit_close=_ => (), emit_input=(
    _,
    batch,
    settle,
  ) => {
    writes.push((batch.chunk.data, batch.chunk.binary, batch.token, settle))
    @cmd.none
  })
  let conn = Connection::Host(@interop.Local)
  let tid = TransportId::Host(@interop.LocalBridge)
  let session1 : Session = { connection: conn, transport: tid, id: "pty-1", }
  let paused : Array[(String, String?, InputWriteFailure)] = []
  let on_paused = (
    key : String,
    session_id : String?,
    failure : InputWriteFailure,
  ) => {
    paused.push((key, session_id, failure))
    @cmd.none
  }
  let noop_send : (@cmd.Cmd) -> Unit = _ => ()
  let noop_output : (String, String, () -> Unit) -> Unit = (_, _, _) => ()
  let noop_accepted : (Connection) -> @cmd.Cmd = _ => @cmd.none
  // Pre-open overflow emits session_id=None and pauses; removing the Opening
  // route (e.g. OpenFailed) releases the writer and its queue.
  r.sync_routes(
    routes=[Opening(key="tab-pre", connection=conn, accepting_input=true)],
    send=noop_send,
    on_output=noop_output,
    on_paused~,
  )
  let full = Array::make(InputByteLimit, "a").join("")
  r.dispatch_input(
    key="tab-pre",
    data=full,
    binary=false,
    send=noop_send,
    on_paused~,
    on_accepted=noop_accepted,
  )
  r.dispatch_input(
    key="tab-pre",
    data="x",
    binary=false,
    send=noop_send,
    on_paused~,
    on_accepted=noop_accepted,
  )
  assert_eq(paused, [("tab-pre", None, BufferLimitExceeded)])
  r.sync_routes(routes=[], send=noop_send, on_output=noop_output, on_paused~)
  assert_true(r.input_writers.get("tab-pre") is None)
  // Disconnect drops Waiting writers so pre-open input never replays on a new tab.
  r.sync_routes(
    routes=[Opening(key="tab-disc", connection=conn, accepting_input=true)],
    send=noop_send,
    on_output=noop_output,
    on_paused~,
  )
  r.dispatch_input(
    key="tab-disc",
    data="stale-before-disconnect",
    binary=false,
    send=noop_send,
    on_paused~,
    on_accepted=noop_accepted,
  )
  r.disconnect(conn)
  assert_true(r.input_writers.get("tab-disc") is None)
  // Write failure on a Running writer pauses input and ignores subsequent keys.
  paused.clear()
  writes.clear()
  r.sync_routes(
    routes=[
      Running(
        key="tab-1",
        session=session1,
        accepting_input=true,
        notify_accepted=false,
      ),
    ],
    send=noop_send,
    on_output=noop_output,
    on_paused~,
  )
  let w1 = r.input_writers.get("tab-1").unwrap()
  r.dispatch_input(
    key="tab-1",
    data="ls",
    binary=false,
    send=noop_send,
    on_paused~,
    on_accepted=noop_accepted,
  )
  (writes[0].3)(Some(WriteFailed("broken pipe")), noop_send)
  assert_false(w1.accepting)
  assert_eq(paused, [("tab-1", Some("pty-1"), WriteFailed("broken pipe"))])
  r.dispatch_input(
    key="tab-1",
    data="ignored",
    binary=false,
    send=noop_send,
    on_paused~,
    on_accepted=noop_accepted,
  )
  assert_eq(writes.length(), 1)
  // Overflow while active pauses immediately; a subsequent ConnectionLost on
  // the in-flight batch must not overwrite the overflow failure or double-emit.
  paused.clear()
  writes.clear()
  let over_session : Session = {
    connection: conn,
    transport: tid,
    id: "pty-over",
  }
  r.sync_routes(
    routes=[
      Running(
        key="tab-over",
        session=over_session,
        accepting_input=true,
        notify_accepted=false,
      ),
    ],
    send=noop_send,
    on_output=noop_output,
    on_paused~,
  )
  let w_over = r.input_writers.get("tab-over").unwrap()
  r.dispatch_input(
    key="tab-over",
    data=full,
    binary=false,
    send=noop_send,
    on_paused~,
    on_accepted=noop_accepted,
  )
  r.dispatch_input(
    key="tab-over",
    data="x",
    binary=false,
    send=noop_send,
    on_paused~,
    on_accepted=noop_accepted,
  )
  assert_eq(paused, [("tab-over", Some("pty-over"), BufferLimitExceeded)])
  (writes[0].3)(Some(ConnectionLost), noop_send)
  assert_eq(paused.length(), 1)
  // Disconnect fences any remaining stale settlement.
  r.disconnect(conn, transport=tid)
  assert_false(w_over.accepting)
}

///|
test "InputQueue uses deterministic monotonic tokens and enforces UTF8 byte and chunk limits" {
  let q = InputQueue::empty()
    .enqueue("hi", binary=false)
    .enqueue("!", binary=false)
    .enqueue("AQID", binary=true)
  guard q.take_next_batch() is Some((b1, q)) else { fail("missing batch 1") }
  assert_eq(b1.token, "b-1")
  assert_eq(b1.chunk.data, "hi!")
  assert_false(b1.chunk.binary)
  let q = q.clear_active()
  guard q.take_next_batch() is Some((b2, q)) else { fail("missing batch 2") }
  assert_eq(b2.token, "b-2")
  assert_eq(b2.chunk.data, "AQID")
  assert_true(b2.chunk.binary)
  let cleared = q.clear_active()
  assert_true(cleared.active is None && cleared.pending.is_empty())
  // Byte budget (UTF-8 multi-byte characters).
  let max_utf8 = Array::make(InputByteLimit / 2, "é").join("")
  let full = InputQueue::empty().enqueue(max_utf8, binary=false)
  let byte_err : InputWriteFailure? = try {
    ignore(full.enqueue("x", binary=false))
    None
  } catch {
    err => Some(err)
  }
  assert_eq(byte_err, Some(BufferLimitExceeded))
  // Chunk count budget.
  let mut chunked = InputQueue::empty()
  for i = 0; i < InputChunkLimit; i = i + 1 {
    chunked = chunked.enqueue("x", binary=false)
  }
  let chunk_err : InputWriteFailure? = try {
    ignore(chunked.enqueue("x", binary=false))
    None
  } catch {
    err => Some(err)
  }
  assert_eq(chunk_err, Some(BufferLimitExceeded))
}
