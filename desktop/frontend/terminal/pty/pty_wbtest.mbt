///|
fn test_router() -> (
  Router,
  Array[(Connection, TransportId?, String, Int32)],
  Array[(Connection, TransportId?, String)],
) {
  let acks : Array[(Connection, TransportId?, String, Int32)] = []
  let closes : Array[(Connection, TransportId?, String)] = []
  let r = Router::new(
    emit_ack=(connection, transport, id, seq) => {
      acks.push((connection, transport, id, seq))
    },
    emit_close=(connection, transport, id) => {
      closes.push((connection, transport, id))
    },
  )
  (r, acks, closes)
}

///|
test "concurrent openings on the same transport buffer and flush per-PTY output accurately" {
  let (r, acks, closes) = test_router()
  let conn = Connection::Host(@interop.Remote("dev-1"))
  let tid = TransportId::Host(@interop.WebSocket(id=10))
  r.begin_opening(opening_id="open-shell", connection=conn, transport=tid)
  r.begin_opening(opening_id="open-cmd", connection=conn, transport=tid)
  r.deliver_output(
    connection=conn,
    transport=tid,
    id="pty-2",
    sequence=1,
    data="Y21kLW91dA==",
  )
  r.deliver_output(
    connection=conn,
    transport=tid,
    id="pty-1",
    sequence=1,
    data="c2hlbGwtcHJvbXB0",
  )
  assert_true(acks.is_empty())
  // Shell A claims pty-1 via complete_opening + flush_pending without disturbing pty-2.
  let shell_out : Array[(String, () -> Unit)] = []
  r.complete_opening(opening_id="open-shell")
  r.flush_pending(connection=conn, transport=tid, id="pty-1", on_output=(
    data,
    ack,
  ) => shell_out.push((data, ack)))
  assert_eq(shell_out.length(), 1)
  assert_eq(shell_out[0].0, "c2hlbGwtcHJvbXB0")
  (shell_out[0].1)()
  // One-shot ACK only sends once.
  (shell_out[0].1)()
  assert_eq(acks, [(conn, Some(tid), "pty-1", 1)])
  // Command B claims pty-2 via flush_pending + complete_opening.
  let cmd_out : Array[(String, () -> Unit)] = []
  r.flush_pending(connection=conn, transport=tid, id="pty-2", on_output=(
    data,
    ack,
  ) => cmd_out.push((data, ack)))
  r.complete_opening(opening_id="open-cmd")
  assert_eq(cmd_out.length(), 1)
  assert_eq(cmd_out[0].0, "Y21kLW91dA==")
  (cmd_out[0].1)()
  assert_eq(acks.length(), 2)
  assert_eq(acks[1], (conn, Some(tid), "pty-2", 1))
  // With no active openings left and no live session for pty-2, stray output ACKs immediately.
  r.deliver_output(
    connection=conn,
    transport=tid,
    id="pty-2",
    sequence=2,
    data="c3RyYXk=",
  )
  assert_eq(acks.length(), 3)
  assert_eq(acks[2], (conn, Some(tid), "pty-2", 2))
  assert_true(closes.is_empty())
}

///|
test "cancelling an unsent opening during auth aborts sending without disturbing sibling openings" {
  let (r, acks, closes) = test_router()
  let conn = Connection::Cloud(account="u", session="s-auth", epoch=1)
  let tid = TransportId::Cloud(50)
  // Two openings share Cloud auth (transport not yet bound, sent=false).
  r.begin_opening(opening_id="cmd-cancel", connection=conn)
  r.begin_opening(opening_id="cmd-keep", connection=conn)
  // User closes cmd-cancel before Cloud auth finishes.
  r.cancel_opening(opening_id="cmd-cancel")
  // Auth finishes and both async tasks attempt to transition to sending:
  // cmd-cancel MUST abort (returns false); cmd-keep proceeds (returns true).
  assert_false(r.mark_opening_sending(opening_id="cmd-cancel", transport=tid))
  assert_true(r.mark_opening_sending(opening_id="cmd-keep", transport=tid))
  // Once bound to tid, attempting to rebind cmd-keep to a different transport fails.
  assert_false(
    r.mark_opening_sending(
      opening_id="cmd-keep",
      transport=TransportId::Cloud(51),
    ),
  )
  assert_true(r.cancelled_openings.is_empty())
  assert_true(acks.is_empty())
  assert_true(closes.is_empty())
}

///|
test "cancelling a sent opening closes only its original transport and refuses mismatched transport overrides" {
  let (r, acks, closes) = test_router()
  let conn = Connection::Host(@interop.Remote("dev-2"))
  let tid_a = TransportId::Host(@interop.WebSocket(id=20))
  let tid_b = TransportId::Host(@interop.WebSocket(id=21))
  r.begin_opening(opening_id="open-a", connection=conn, transport=tid_a)
  r.begin_opening(opening_id="open-b", connection=conn, transport=tid_a)
  r.begin_opening(opening_id="open-mismatch", connection=conn, transport=tid_a)
  r.deliver_output(
    connection=conn,
    transport=tid_a,
    id="pty-a",
    sequence=1,
    data="YQ==",
  )
  r.deliver_output(
    connection=conn,
    transport=tid_a,
    id="pty-b",
    sequence=1,
    data="Yg==",
  )
  r.cancel_opening(opening_id="open-a")
  r.cancel_opening(opening_id="open-mismatch")
  // Mismatched resolved_transport on a cancelled opening must NOT close tid_b.
  assert_true(
    r.reap_cancelled_opening(
      opening_id="open-mismatch",
      pty_id="pty-m",
      resolved_transport=tid_b,
    ),
  )
  assert_true(closes.is_empty())
  // Matching late reply on original tid_a closes pty-a and ACKs pty-a without
  // touching sibling open-b or pty-b's pending buffer.
  assert_true(
    r.reap_cancelled_opening(
      opening_id="open-a",
      pty_id="pty-a",
      resolved_transport=tid_a,
    ),
  )
  assert_eq(closes, [(conn, Some(tid_a), "pty-a")])
  assert_eq(acks, [(conn, Some(tid_a), "pty-a", 1)])
  // Sibling open-b is NOT cancelled and still flushes pty-b's buffered chunk.
  assert_false(
    r.reap_cancelled_opening(
      opening_id="open-b",
      pty_id="pty-b",
      resolved_transport=tid_a,
    ),
  )
  let b_out : Array[String] = []
  r.flush_pending(connection=conn, transport=tid_a, id="pty-b", on_output=(
    data,
    ack,
  ) => {
    b_out.push(data)
    ack()
  })
  r.complete_opening(opening_id="open-b")
  assert_eq(b_out, ["Yg=="])
  assert_eq(acks.length(), 2)
  assert_eq(acks[1], (conn, Some(tid_a), "pty-b", 1))
}

///|
test "reject_opening releases unclaimed pending chunks once no openings remain" {
  let (r, acks, _) = test_router()
  let conn = Connection::Host(@interop.Remote("dev-reject"))
  let tid = TransportId::Host(@interop.WebSocket(id=25))
  r.begin_opening(opening_id="open-fail", connection=conn, transport=tid)
  r.deliver_output(
    connection=conn,
    transport=tid,
    id="pty-stray",
    sequence=4,
    data="eA==",
  )
  assert_true(acks.is_empty())
  r.reject_opening(opening_id="open-fail")
  assert_eq(acks, [(conn, Some(tid), "pty-stray", 4)])
  assert_true(r.pending.is_empty())
}

///|
test "disconnected transport cannot resurrect liveness or pollute replacement transport with reused PTY id" {
  let (r, acks, closes) = test_router()
  let conn = Connection::Cloud(account="u", session="s-reuse", epoch=1)
  let old_tid = TransportId::Cloud(1)
  let new_tid = TransportId::Cloud(2)
  r.begin_opening(opening_id="old-open", connection=conn, transport=old_tid)
  r.disconnect(conn, transport=old_tid)
  assert_true(r.live_transports.is_empty())
  // Start a fresh opening on replacement transport new_tid.
  r.begin_opening(opening_id="new-open", connection=conn, transport=new_tid)
  // Stale output from disconnected old_tid reuses the same pty id "terminal-1".
  r.deliver_output(
    connection=conn,
    transport=old_tid,
    id="terminal-1",
    sequence=1,
    data="U1RBTEU=",
  )
  // Stale old_tid must NOT resurrect a liveness entry or pollute new_tid.
  assert_true(r.lookup_liveness(conn, Some(old_tid)) is None)
  let new_out : Array[String] = []
  r.flush_pending(connection=conn, transport=new_tid, id="terminal-1", on_output=(
    data,
    ack,
  ) => {
    new_out.push(data)
    ack()
  })
  r.complete_opening(opening_id="new-open")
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
    let sessions : Map[
      (Connection, TransportId?, String),
      (String, (String, () -> Unit) -> Unit),
    ] = Map([])
    sessions[(conn, Some(tid), "pty-\{i}")] = (
      "tab-\{i}",
      (_, ack) => deferred_acks.push(ack),
    )
    r.sync_routes(sessions~, opening_channels=[], input_writers=Map([]))
    r.deliver_output(
      connection=conn,
      transport=tid,
      id="pty-\{i}",
      sequence=1,
      data="b2s=",
    )
    // User closes the last tab: sync_routes removes all sessions & writers
    // BEFORE the socket disconnects.
    r.sync_routes(sessions=Map([]), opening_channels=[], input_writers=Map([]))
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
test "InputWriter preserves FIFO across sync_routes refresh, pauses cleanly, and fences stale settlements" {
  let (r, _, _) = test_router()
  let conn = Connection::Host(@interop.Local)
  let tid = TransportId::Host(@interop.LocalBridge)
  let writes : Array[(String, Bool, String)] = []
  let write_cmd = (
    _router : Router,
    _key : String,
    _writer : InputWriter,
    batch : InputBatch,
    _on_paused : (String, String, InputWriteFailure) -> @cmd.Cmd,
  ) => {
    writes.push((batch.chunk.data, batch.chunk.binary, batch.token))
    @cmd.none
  }
  let paused : Array[(String, String, InputWriteFailure)] = []
  let on_paused = (key : String, id : String, failure : InputWriteFailure) => {
    paused.push((key, id, failure))
    @cmd.none
  }
  let noop_send : (@cmd.Cmd) -> Unit = _ => ()
  // Without a live writer, input returns false so caller falls back to pre-open queue.
  assert_false(
    r.try_dispatch_input_with(
      key="tab-1",
      data="a",
      binary=false,
      send=noop_send,
      on_paused~,
      write_cmd~,
    ),
  )
  // Install via real sync_routes projection.
  let writers : Map[String, InputWriterSpec] = Map([])
  writers["tab-1"] = {
    connection: conn,
    transport: Some(tid),
    id: "pty-1",
    accepting: true,
  }
  r.sync_routes(sessions=Map([]), opening_channels=[], input_writers=writers)
  let w1 = r.input_writers.get("tab-1").unwrap()
  assert_true(
    r.try_dispatch_input_with(
      key="tab-1",
      data="l",
      binary=false,
      send=noop_send,
      on_paused~,
      write_cmd~,
    ),
  )
  assert_true(
    r.try_dispatch_input_with(
      key="tab-1",
      data="s",
      binary=false,
      send=noop_send,
      on_paused~,
      write_cmd~,
    ),
  )
  // Refresh projection (simulating workspace switch or repeated readiness on
  // the same transport): same writer instance stays in place, strictly FIFO.
  r.sync_routes(sessions=Map([]), opening_channels=[], input_writers=writers)
  let w2 = r.input_writers.get("tab-1").unwrap()
  assert_true(physical_equal(w1, w2))
  assert_true(
    r.try_dispatch_input_with(
      key="tab-1",
      data="\u{1b}[1;1R",
      binary=false,
      send=noop_send,
      on_paused~,
      write_cmd~,
    ),
  )
  assert_true(
    r.try_dispatch_input_with(
      key="tab-1",
      data="AQID",
      binary=true,
      send=noop_send,
      on_paused~,
      write_cmd~,
    ),
  )
  assert_eq(writes.length(), 1)
  assert_eq(writes[0].0, "l")
  r.settle_input(
    key="tab-1",
    writer=w1,
    token=writes[0].2,
    result=Ok(()),
    send=noop_send,
    on_paused~,
    write_cmd~,
  )
  assert_eq(writes.length(), 2)
  assert_eq(writes[1].0, "s\u{1b}[1;1R")
  assert_false(writes[1].1)
  r.settle_input(
    key="tab-1",
    writer=w1,
    token=writes[1].2,
    result=Ok(()),
    send=noop_send,
    on_paused~,
    write_cmd~,
  )
  assert_eq(writes.length(), 3)
  assert_eq(writes[2].0, "AQID")
  assert_true(writes[2].1)
  // Write failure pauses input and emits one on_paused; subsequent keystrokes
  // return true (consumed & dropped) instead of bouncing back to root update.
  r.settle_input(
    key="tab-1",
    writer=w1,
    token=writes[2].2,
    result=Err(WriteFailed("broken pipe")),
    send=noop_send,
    on_paused~,
    write_cmd~,
  )
  assert_false(w1.accepting)
  assert_eq(paused, [("tab-1", "pty-1", WriteFailed("broken pipe"))])
  assert_true(
    r.try_dispatch_input_with(
      key="tab-1",
      data="ignored",
      binary=false,
      send=noop_send,
      on_paused~,
      write_cmd~,
    ),
  )
  assert_eq(writes.length(), 3)
  // Overflow while active pauses immediately; a subsequent ConnectionLost on
  // the in-flight batch must not overwrite the overflow failure or double-emit.
  paused.clear()
  writes.clear()
  let over_writers : Map[String, InputWriterSpec] = Map([])
  over_writers["tab-over"] = {
    connection: conn,
    transport: Some(tid),
    id: "pty-over",
    accepting: true,
  }
  r.sync_routes(
    sessions=Map([]),
    opening_channels=[],
    input_writers=over_writers,
  )
  let w_over = r.input_writers.get("tab-over").unwrap()
  let full = Array::make(InputByteLimit, "a").join("")
  assert_true(
    r.try_dispatch_input_with(
      key="tab-over",
      data=full,
      binary=false,
      send=noop_send,
      on_paused~,
      write_cmd~,
    ),
  )
  assert_true(
    r.try_dispatch_input_with(
      key="tab-over",
      data="x",
      binary=false,
      send=noop_send,
      on_paused~,
      write_cmd~,
    ),
  )
  assert_eq(paused, [("tab-over", "pty-over", BufferLimitExceeded)])
  r.settle_input(
    key="tab-over",
    writer=w_over,
    token=writes[0].2,
    result=Err(ConnectionLost),
    send=noop_send,
    on_paused~,
    write_cmd~,
  )
  assert_eq(paused.length(), 1)
  // Disconnect fences any remaining stale settlement.
  r.disconnect(conn, transport=tid)
  assert_false(w_over.accepting)
}

///|
test "InputQueue uses deterministic monotonic tokens and enforces UTF8 byte and chunk limits" {
  let q = InputQueue::empty()
  guard q.enqueue("hi", binary=false) is Ok(q) else { fail("enqueue failed") }
  guard q.enqueue("!", binary=false) is Ok(q) else { fail("enqueue failed") }
  guard q.enqueue("AQID", binary=true) is Ok(q) else { fail("enqueue failed") }
  guard q.take_next_batch() is Some((b1, q)) else { fail("missing batch 1") }
  assert_eq(b1.token, "b-1")
  assert_eq(b1.chunk.data, "hi!")
  assert_false(b1.chunk.binary)
  let q = q.clear_active()
  guard q.take_next_batch() is Some((b2, q)) else { fail("missing batch 2") }
  assert_eq(b2.token, "b-2")
  assert_eq(b2.chunk.data, "AQID")
  assert_true(b2.chunk.binary)
  assert_true(q.clear_active().is_idle())
  // Byte budget (UTF-8 multi-byte characters).
  let max_utf8 = Array::make(InputByteLimit / 2, "é").join("")
  guard InputQueue::empty().enqueue(max_utf8, binary=false) is Ok(full) else {
    fail("exact byte budget should fit")
  }
  assert_eq(full.enqueue("x", binary=false), Err(BufferLimitExceeded))
  // Chunk count budget.
  let mut chunked = InputQueue::empty()
  for i = 0; i < InputChunkLimit; i = i + 1 {
    guard chunked.enqueue("x", binary=false) is Ok(next) else {
      fail("chunk \{i} should fit")
    }
    chunked = next
  }
  assert_eq(chunked.enqueue("x", binary=false), Err(BufferLimitExceeded))
}
