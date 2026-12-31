///|
test "dialog updates are pure and late replies cannot cross openings" {
  let emit : @cmd.Emit[Msg] = @cmd.Emit(_ => @cmd.none)
  let source : @protocol.SessionExportPayload = {
    session: "a",
    workspace: "/workspace",
    title: "Conversation A",
    archived: false,
  }
  let model = Model()
  let (_, first) = model.open(source)
  let (_, again) = model.open(source)
  assert_true(first == again)
  assert_true(model.content is None)
  let messages : Array[Msg] = [
    Download,
    Share,
    SignIn,
    Close,
    Published(generation=first.generation, Ok(SignInRequired)),
    Downloaded(generation=first.generation, Failed(Diagnostic("failed"))),
    SignedIn(generation=first.generation, Ok(())),
    ClipboardFinished(generation=first.generation, Ok(())),
  ]
  for msg in messages {
    let (_, a) = first.advance(emit, msg)
    let (_, b) = first.advance(emit, msg)
    assert_true(a == b)
  }
  let (_, pending) = first.advance(emit, Share)
  assert_true(pending.content is Some({ operation: Sharing(_), .. }))
  for msg in [Share, Download, SignIn] {
    let (_, ignored) = pending.advance(emit, msg)
    assert_true(ignored == pending)
  }
  let (_, closed) = pending.advance(emit, Close)
  let reply = Published(
    generation=pending.generation,
    Ok(Shared(url="https://shares.test/v1/shares/a")),
  )
  let (_, late) = closed.advance(emit, reply)
  assert_true(late == closed)
  let (_, other) = closed.open({
    ..source,
    session: "b",
    title: "Conversation B",
  })
  let (_, other_pending) = other.advance(emit, Share)
  let (_, stale) = other_pending.advance(emit, reply)
  assert_true(stale == other_pending)
  assert_true(
    stale.content is Some({ source: Host(_, { session: "b", .. }), .. }),
  )
}

///|
test "share login failure success and clipboard feedback transitions" {
  let emit : @cmd.Emit[Msg] = @cmd.Emit(_ => @cmd.none)
  let (_, open) = Model().open({
    session: "a",
    workspace: "/workspace",
    title: "A",
    archived: true,
  })
  let (_, pending) = open.advance(emit, Share)
  let replies : Array[@protocol.SessionShareReply] = [
    SignInRequired,
    Failed(message="Storage unavailable"),
    Shared(url="http://shares.test/a"),
  ]
  for reply in replies {
    let msg = Published(generation=pending.generation, Ok(reply))
    let (_, first) = pending.advance(emit, msg)
    let (_, again) = pending.advance(emit, msg)
    assert_true(first == again)
    match first.content {
      Some({ operation: SignInRequired, .. }) => {
        let (_, signing_in) = first.advance(emit, SignIn)
        let (_, signing_in_again) = first.advance(emit, SignIn)
        assert_true(signing_in == signing_in_again)
        assert_true(signing_in.content is Some({ operation: SigningIn, .. }))
        for result in [Ok(()), Err(@account_failure.Diagnostic("Cancelled"))] {
          let signed_in = SignedIn(generation=first.generation, result)
          let (_, done) = signing_in.advance(emit, signed_in)
          let (_, again) = signing_in.advance(emit, signed_in)
          assert_true(done == again)
          assert_true(
            done.content is Some({ operation: Ready | SignInFailed(_), .. }),
          )
          if result is Err(message) {
            guard done.content is Some({ operation: SignInFailed(detail), .. }) else {
              fail("expected sign-in failure with its diagnostic")
            }
            assert_true(detail == message)
            let (_, retry) = done.advance(emit, SignIn)
            assert_true(retry.content is Some({ operation: SigningIn, .. }))
          }
        }
      }
      Some({ publication: Some(_), .. }) => {
        let (_, downloading) = first.advance(emit, Download)
        let (_, downloaded) = downloading.advance(
          emit,
          Downloaded(generation=downloading.generation, Cancelled),
        )
        assert_true(
          downloaded.content
          is Some(
            {
              publication: Some({ url: "http://shares.test/a", .. }),
              operation: Ready,
              ..
            },
          ),
        )
        let (_, duplicate) = first.advance(emit, Share)
        assert_true(duplicate == first)
        for result in [Ok(()), Err("Clipboard denied")] {
          let copied = ClipboardFinished(generation=first.generation, result)
          let (_, done) = first.advance(emit, copied)
          let (_, again) = first.advance(emit, copied)
          assert_true(done == again)
          assert_true(
            done.content
            is Some({ publication: Some({ copy: Copied | Failed(_), .. }), .. }),
          )
        }
      }
      Some({ operation: Failed(Diagnostic("Storage unavailable")), .. }) => {
        let (_, retry) = first.advance(emit, Share)
        assert_true(retry.content is Some({ operation: Sharing(_), .. }))
      }
      _ => fail("unexpected publication state")
    }
  }
}

///|
test "download cancellation and saved but not opened remain distinct" {
  let emit : @cmd.Emit[Msg] = @cmd.Emit(_ => @cmd.none)
  let (_, open) = Model().open({
    session: "a",
    workspace: "/workspace",
    title: "A",
    archived: false,
  })
  let (_, pending) = open.advance(emit, Download)
  for
    result in [
      Ok(@protocol.SessionExportReply::{ path: None, opened: false, }),
      Ok({ path: Some("/exports/a.html"), opened: false, }),
      Ok({ path: Some("/exports/a.html"), opened: true, }),
      Err(Diagnostic("No access")),
    ] {
    let msg = Downloaded(
      generation=pending.generation,
      match result {
        Ok(reply) => DownloadResult::from_reply(reply)
        Err(failure) => Failed(failure)
      },
    )
    let (_, done) = pending.advance(emit, msg)
    let (_, again) = pending.advance(emit, msg)
    assert_true(done == again)
    match result {
      Ok({ path: None, .. }) =>
        assert_true(done.content is Some({ operation: Ready, .. }))
      Ok({ opened: false, .. }) =>
        assert_true(
          done.content is Some({ operation: Saved(opened=false, ..), .. }),
        )
      Ok(_) =>
        assert_true(
          done.content is Some({ operation: Saved(opened=true, ..), .. }),
        )
      Err(_) =>
        assert_true(
          done.content
          is Some({ operation: Failed(Diagnostic("No access")), .. }),
        )
    }
  }
}

///|
test "a native save consumes one terminal result and retries with a fresh generation" {
  let emit : @cmd.Emit[Msg] = _ => @cmd.none
  let (_, open) = Model().open_cloud(session="chat")
  let cases : Array[(@mobile_shell.ExportSaveOutcome, Operation)] = [
    (
      Saved(display_name=Some("chat.html")),
      Saved(path=Some("chat.html"), opened=false),
    ),
    (Saved(display_name=None), Saved(path=None, opened=false)),
    (Cancelled, Ready),
    (Failed(reason="disk full"), Failed(Diagnostic("disk full"))),
  ]
  for (outcome, expected) in cases {
    let (_, pending) = open.update(emit, Download, desktop=false)
    assert_true(pending.generation > open.generation)
    let messages : Array[Msg] = []
    pending.begin_save(msg => messages.push(msg))
    let request_id = pending.register_save().unwrap()
    assert_true(pending.content is Some({ operation: Downloading, .. }))
    assert_true(messages.is_empty())
    let replies : Array[@mobile_shell.Outcome] = []
    let command : @mobile_shell.ExportSaveCommand = { request_id, outcome, }
    let done = reply => replies.push(reply)
    assert_false(complete_save({ ..command, request_id: "unknown", }, done))
    assert_true(complete_save(command, done))
    assert_false(complete_save(command, done))
    assert_true(replies is [Completed])
    guard messages is [message] else { fail("expected one terminal result") }
    let (_, finished) = pending.update(emit, message, desktop=false)
    assert_true(
      finished.content is Some({ operation, .. }) && operation == expected,
    )
    if outcome is Failed(..) {
      let (_, retry) = finished.update(emit, Download, desktop=false)
      assert_true(retry.generation > pending.generation)
      assert_true(retry.content is Some({ operation: Downloading, .. }))
      let (_, stale) = retry.update(emit, message, desktop=false)
      assert_true(stale == retry)
    }
  }
}

///|
test "closing, changing account or replacing the export rejects late native saves" {
  let emit : @cmd.Emit[Msg] = _ => @cmd.none
  let (_, open) = Model().open_cloud(session="chat")
  let (_, pending) = open.update(emit, Download, desktop=false)
  let retire : Array[(Model) -> (@cmd.Cmd, Model)] = [
    model => model.update(emit, Close, desktop=false),
    model => model.account_changed(Ok(())),
    model => model.open_cloud(session="other"),
    model => {
      model.open({
        session: "other",
        workspace: "/workspace",
        title: "Other",
        archived: false,
      })
    },
    model => {
      model.open_file(
        CloudFile(account="123", session="other", path="file", scope=Workspace),
      )
    },
  ]
  for reset in retire {
    let mut called = false
    pending.begin_save(_ => called = true)
    let request_id = pending.register_save().unwrap()
    let (_, next) = reset(pending)
    assert_true(next.generation > pending.generation)
    assert_false(
      complete_save({ request_id, outcome: Saved(display_name=None), }, _ => {
        called = true
      }),
    )
    assert_false(called)
  }
  pending.begin_save(_ => ())
  ignore(pending.update(emit, Close, desktop=false))
  assert_true(pending.register_save() is None)
}

///|
fn Model::advance(
  self : Model,
  emit : @cmd.Emit[Msg],
  msg : Msg,
) -> (@cmd.Cmd, Model) {
  self.update(emit, msg, account={
    token: "ts_fixture",
    user: { user_id: "123", login: "octocat", avatar_url: "", },
  })
}

///|
test "sharing without an account requests login and never uploads automatically" {
  let emit : @cmd.Emit[Msg] = _ => @cmd.none
  let (_, opened) = Model().open({
    session: "a",
    workspace: "/workspace",
    title: "A",
    archived: false,
  })
  let (_, refused) = opened.update(emit, Share)
  assert_true(refused.content is Some({ operation: SignInRequired, .. }))
  let (_, signing_in) = refused.update(emit, SignIn)
  let (_, ready) = signing_in.account_changed(Ok(()))
  assert_true(
    ready.content is Some({ operation: Ready, publication: None, .. }),
  )
  let (_, retired) = ready.account_changed(Ok(()))
  assert_false(
    retired.account_expired(
      Published(generation=opened.generation, Ok(@protocol.SignInRequired)),
    ),
  )
  assert_false(retired.is_open())
}

///|
test "progress is pure and belongs only to the current upload" {
  let emit : @cmd.Emit[Msg] = @cmd.Emit(_ => @cmd.none)
  let (_, opened) = Model().open({
    session: "a",
    workspace: "/workspace",
    title: "A",
    archived: false,
  })
  let (_, pending) = opened.advance(emit, Share)
  for
    progress in [
      @protocol.Preparing,
      Connecting(attempt=1),
      Uploading(attempt=1),
      Waiting(attempt=1),
      Connecting(attempt=2),
      Uploading(attempt=2),
    ] {
    let msg = Progress({ generation: pending.generation, progress, })
    let (_, first) = pending.advance(emit, msg)
    let (_, again) = pending.advance(emit, msg)
    assert_true(first == again)
    assert_true(
      first.content is Some({ operation: Sharing(actual), .. }) &&
      actual == progress,
    )
    let (_, ignored) = opened.advance(emit, msg)
    assert_true(ignored == opened)
  }
  let late = Progress({
    generation: pending.generation,
    progress: Waiting(attempt=1),
  })
  let (_, failed) = pending.update(
    emit,
    Published(
      generation=pending.generation,
      Ok(@protocol.Failed(message="offline")),
    ),
  )
  let (_, retry) = failed.advance(emit, Share)
  let (_, ignored) = retry.advance(emit, late)
  assert_true(ignored == retry)
  let (_, closed) = pending.advance(emit, Close)
  let (_, ignored) = closed.advance(emit, late)
  assert_true(ignored == closed)
  let (_, done) = pending.update(
    emit,
    Published(
      generation=pending.generation,
      Ok(Shared(url="https://share.test/a")),
    ),
  )
  let (_, ignored) = done.advance(emit, late)
  assert_true(ignored == done)
}

///|
test "host progress belongs to both the selected source channel and current opening" {
  let emit : @cmd.Emit[Msg] = _ => @cmd.none
  let channel = @interop.ChannelId::Remote("selected-host")
  let (_, opened) = Model().open(
    {
      session: "session",
      workspace: "/workspace",
      title: "Title",
      archived: false,
    },
    channel~,
  )
  let (_, pending) = opened.advance(emit, Share)
  for
    (owner, generation) in [
      (@interop.Local, pending.generation),
      (channel, pending.generation - 1),
    ] {
    let (_, ignored) = pending.update(
      emit,
      HostProgress(owner, { generation, progress: Uploading(attempt=2), }),
    )
    assert_true(ignored == pending)
  }
  let (_, updated) = pending.update(
    emit,
    HostProgress(channel, {
      generation: pending.generation,
      progress: Uploading(attempt=2),
    }),
  )
  assert_true(
    updated.content is Some({ operation: Sharing(Uploading(attempt=2)), .. }),
  )
}

///|
test "the local debug console explains sharing is unsupported without requesting login" {
  let emit : @cmd.Emit[Msg] = _ => @cmd.none
  let (_, opened) = Model().open(
    {
      session: "session",
      workspace: "/workspace",
      title: "Title",
      archived: false,
    },
    channel=Remote("host"),
  )
  let (_, refused) = opened.update(emit, Share, desktop=false)
  assert_true(
    refused.content is Some({ operation: Failed(message), .. }) &&
    message.text(English).contains("MoonBit365Dev.app"),
  )
  let (_, downloading) = refused.update(emit, Download, desktop=false)
  assert_true(downloading.content is Some({ operation: Downloading, .. }))
}

///|
test "file sharing survives dismissal and reopening without starting another operation" {
  let emit : @cmd.Emit[Msg] = _ => @cmd.none
  let source = HostFile(@interop.Local, {
    max_bytes: None,
    root: Some("/workspace"),
    path: "report.bin",
  })
  let (_, opened) = Model().open_file(source)
  let (_, pending) = opened.advance(emit, Share)
  let (_, hidden) = pending.advance(emit, Close)
  assert_false(hidden.is_open())
  assert_true(hidden.file_pending())
  let (_, reopened) = hidden.open_file(source)
  assert_eq(reopened.generation, pending.generation)
  let (_, duplicate) = reopened.advance(emit, Share)
  assert_true(duplicate == reopened)
  let (_, hidden) = reopened.advance(emit, Close)
  let (_, finished) = hidden.advance(
    emit,
    Published(
      generation=hidden.generation,
      Ok(Shared(url="https://shares.test/file")),
    ),
  )
  assert_false(finished.is_open())
  let (_, reopened) = finished.open_file(source)
  let (_, duplicate) = reopened.advance(emit, Share)
  assert_true(duplicate == reopened)
  assert_true(
    reopened.content
    is Some({ publication: Some({ url: "https://shares.test/file", .. }), .. }),
  )
  let (_, closed) = reopened.advance(emit, Close)
  let (_, next) = closed.open_file(source)
  assert_true(next.generation > reopened.generation)
  assert_true(next.content is Some({ publication: None, .. }))
}

///|
test "file share failures allow explicit retry and account changes fence hidden responses" {
  let emit : @cmd.Emit[Msg] = _ => @cmd.none
  let (_, opened) = Model().open_file(
    CloudFile(account="123", session="cloud", path="data.bin", scope=Workspace),
  )
  let (_, pending) = opened.advance(emit, Share)
  let (_, failed) = pending.advance(
    emit,
    Published(
      generation=pending.generation,
      Ok(@protocol.Failed(message="offline")),
    ),
  )
  assert_false(failed.file_pending())
  let (_, retry) = failed.advance(emit, Share)
  assert_true(retry.generation > failed.generation)
  let (_, hidden) = retry.advance(emit, Close)
  let (_, changed) = hidden.account_changed(Ok(()))
  let (_, late) = changed.advance(
    emit,
    Published(
      generation=retry.generation,
      Ok(Shared(url="https://shares.test/old")),
    ),
  )
  assert_true(late == changed)
  assert_false(late.is_open())
  assert_true(late.content is None)
}

///|
test "file sharing uses the existing explicit sign-in and confirmation flow" {
  let emit : @cmd.Emit[Msg] = _ => @cmd.none
  let (_, opened) = Model().open_file(
    HostFile(@interop.Local, {
      max_bytes: None,
      root: Some("/workspace"),
      path: "file.bin",
    }),
  )
  let (_, needs_login) = opened.update(emit, Share)
  assert_true(needs_login.content is Some({ operation: SignInRequired, .. }))
  let (_, signing_in) = needs_login.update(emit, SignIn)
  let (_, signed_in) = signing_in.account_changed(Ok(()))
  assert_true(signed_in.content is Some({ operation: Ready, .. }))
  assert_false(signed_in.file_pending())
}

///|
async test "local share authorization uses the account captured by the operation" {
  let first : @protocol.AccountSession = {
    token: "token-a",
    user: { user_id: "account-a", login: "same-label", avatar_url: "", },
  }
  let second : @protocol.AccountSession = {
    token: "token-b",
    user: { user_id: "account-b", login: "same-label", avatar_url: "", },
  }
  let captured = first
  // Authorization is derived from the operation's account, not a display name
  // or a subsequently selected account.
  assert_true(
    share_authorization(Local, "old-operation", captured, desktop=true)
    is LocalAccount(user_id="account-a"),
  )
  assert_true(
    share_authorization(Local, "new-operation", second, desktop=true)
    is LocalAccount(user_id="account-b"),
  )
}

///|
test "disabling share keeps download available and ignores Share" {
  let emit : @cmd.Emit[Msg] = _ => @cmd.none
  let (_, opened) = Model().open({
    session: "a",
    workspace: "/workspace",
    title: "A",
    archived: false,
  })
  let account : @protocol.AccountSession = {
    token: "ts_fixture",
    user: { user_id: "123", login: "octocat", avatar_url: "", },
  }
  let (_, first) = opened.update(
    emit,
    Share,
    account~,
    desktop=false,
    allow_share=false,
  )
  let (_, second) = opened.update(
    emit,
    Share,
    account~,
    desktop=false,
    allow_share=false,
  )
  assert_true(first == opened)
  assert_true(second == opened)
  let (_, downloading) = opened.update(
    emit,
    Download,
    account~,
    desktop=false,
    allow_share=false,
  )
  assert_true(downloading.content is Some({ operation: Downloading, .. }))
}

///|
test "closing the dialog while SigningIn clears state, fences late replies, and allows reopening" {
  let emit : @cmd.Emit[Msg] = _ => @cmd.none
  let session_source : @protocol.SessionExportPayload = {
    session: "a",
    workspace: "/workspace",
    title: "A",
    archived: false,
  }
  let file_source = HostFile(@interop.Local, {
    max_bytes: None,
    root: Some("/workspace"),
    path: "report.bin",
  })
  let (_, open_session) = Model().open(session_source)
  let (_, open_file) = Model().open_file(file_source)
  for opened in [open_session, open_file] {
    let (_, needs_login) = opened.update(emit, Share)
    assert_true(needs_login.content is Some({ operation: SignInRequired, .. }))
    let (_, signing_in) = needs_login.update(emit, SignIn)
    assert_true(signing_in.content is Some({ operation: SigningIn, .. }))
    let (_, closed) = signing_in.update(emit, Close, desktop=true)
    let (_, closed_again) = signing_in.update(emit, Close, desktop=true)
    assert_true(closed == closed_again)
    assert_false(closed.is_open())
    assert_true(closed.content is None)
    assert_false(closed.file_pending())
    for result in [Ok(()), Err(@account_failure.Diagnostic("Cancelled"))] {
      let (_, late) = closed.update(
        emit,
        SignedIn(generation=signing_in.generation, result),
        desktop=true,
      )
      assert_true(late == closed)
    }
    let (_, changed) = closed.account_changed(Ok(()))
    assert_false(changed.is_open())
    assert_true(changed.content is None)
    let (_, reopened) = closed.open(session_source)
    assert_true(reopened.generation > signing_in.generation)
    assert_true(reopened.content is Some({ operation: Ready, .. }))
  }
}

///|
test "remote share 401 expiry requires sign-in while upload-grant HTTP 403 stays retryable" {
  let emit : @cmd.Emit[Msg] = _ => @cmd.none
  let (_, opened) = Model().open(
    { session: "a", workspace: "/workspace", title: "A", archived: false, },
    channel=Remote("device-1"),
  )
  let (_, pending) = opened.advance(emit, Share)
  let expired_msg = Published(
    generation=pending.generation,
    Ok(@protocol.SignInRequired),
  )
  assert_true(pending.account_expired(expired_msg))
  assert_false(
    pending.account_expired(
      Published(generation=pending.generation - 1, Ok(@protocol.SignInRequired)),
    ),
  )
  let (_, needs_sign_in) = pending.advance(emit, expired_msg)
  assert_true(needs_sign_in.content is Some({ operation: SignInRequired, .. }))
  assert_false(needs_sign_in.account_expired(expired_msg))
  let forbidden_msg = Published(
    generation=pending.generation,
    Err(ShareAuthorizationHttp(403)),
  )
  assert_false(pending.account_expired(forbidden_msg))
  let (_, failed_403) = pending.advance(emit, forbidden_msg)
  let (_, failed_403_again) = pending.advance(emit, forbidden_msg)
  assert_true(failed_403 == failed_403_again)
  assert_true(
    failed_403.content
    is Some({ operation: Failed(ShareAuthorizationHttp(403)), .. }),
  )
  assert_true(
    Failure::ShareAuthorizationHttp(403).text(English).contains("HTTP 403"),
  )
  let (_, retried) = failed_403.advance(emit, Share)
  assert_true(retried.generation > failed_403.generation)
  assert_true(retried.content is Some({ operation: Sharing(Preparing), .. }))
}

///|
test "controlled export and file-share modal components construct valid Val[Html] across open, hidden-pending, and allow_share=false states" {
  let emit : @cmd.Emit[Msg] = @cmd.Emit(_ => @cmd.none)
  let locale = @rabbita.Val::constant(@i18n.Locale::English)
  let closed : @rabbita.Val[@html.Html] = component(
    locale~,
    emit~,
    state=@rabbita.Val::constant(Model()),
  )
  ignore(closed)

  let (_, opened_export) = Model().open({
    session: "a",
    workspace: "/workspace",
    title: "Conversation A",
    archived: false,
  })
  let open_export : @rabbita.Val[@html.Html] = component(
    locale~,
    emit~,
    state=@rabbita.Val::constant(opened_export),
    allow_share=@rabbita.Val::constant(false),
    on_open_sub=_ => @sub.none,
  )
  ignore(open_export)

  let (_, opened_file) = Model(id_prefix="file-share").open_file(
    HostFile(@interop.Local, {
      max_bytes: None,
      root: Some("/workspace"),
      path: "report.bin",
    }),
  )
  let (_, pending_file) = opened_file.advance(emit, Share)
  let (_, hidden_pending) = pending_file.advance(emit, Close)
  assert_false(hidden_pending.is_open())
  assert_true(hidden_pending.file_pending())
  let open_file_view : @rabbita.Val[@html.Html] = component(
    id_prefix="file-share",
    locale~,
    emit~,
    state=@rabbita.Val::constant(pending_file),
    allow_share=@rabbita.Val::constant(true),
    on_open_sub=_ => @sub.none,
  )
  ignore(open_file_view)
  let hidden_file_view : @rabbita.Val[@html.Html] = component(
    id_prefix="file-share",
    locale~,
    emit~,
    state=@rabbita.Val::constant(hidden_pending),
  )
  ignore(hidden_file_view)
}
