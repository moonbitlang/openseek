///|
test "native push serializes token and locale changes and ignores replies from a retired session" {
  let dispatch = test_dispatch()
  let base = mobile_model("device-a")
  let (_, first) = update_native_push(
    dispatch,
    base,
    Device(Ready(environment="sandbox", token="01")),
  )
  let request = first.account_controls.native_push.request
  let (_, changed) = update_native_push(
    dispatch,
    first,
    Device(Ready(environment="sandbox", token="02")),
  )
  assert_eq(changed.account_controls.native_push.request, request)
  let (_, resync) = update_native_push(
    dispatch,
    { ..changed, locale: Japanese, },
    Reply(request, Ok(204)),
  )
  let push = resync.account_controls.native_push
  assert_true(
    push.phase
    is Sending(op=Register, device=Ready(token="02", ..), locale=Japanese, ..),
  )
  assert_eq(push.request, request + 1)
  let (_, renewed) = sync_native_push(dispatch, Init, resync, {
    ..resync,
    account: resync.account.map(a => { ..a, token: "new-bearer", }),
  })
  let renewal = renewed.account_controls.native_push
  assert_true(renewal.request > push.request)
  assert_true(
    renewal.phase
    is Sending(op=Register, device=Ready(token="02", ..), locale=Japanese, ..),
  )
  let (_, signed_out) = sync_native_push(dispatch, Init, resync, {
    ..resync,
    account: None,
  })
  let (_, late) = update_native_push(
    dispatch,
    { ..base, account_controls: signed_out.account_controls, },
    Reply(push.request, Ok(204)),
  )
  assert_true(late.account_controls.native_push.device is Off)
  assert_true(late.account_controls.native_push.phase is Idle)
}

///|
test "a failed locale update keeps the confirmed device removable" {
  let dispatch = test_dispatch()
  let (_, pending) = update_native_push(
    dispatch,
    mobile_model("device-a"),
    Device(Ready(environment="production", token="aa")),
  )
  let ack = NativePushMsg::Reply(
    pending.account_controls.native_push.request,
    Ok(204),
  )
  let (_, on) = update_native_push(dispatch, pending, ack)
  let (_, renewing) = sync_native_push(dispatch, Init, on, {
    ..on,
    locale: Japanese,
  })
  let request = renewing.account_controls.native_push.request
  assert_true(request > on.account_controls.native_push.request)
  // Changing the locale while the first PUT is in flight must produce
  // the same renewal once the initial binding is confirmed.
  let (_, queued) = update_native_push(
    dispatch,
    { ..pending, locale: Japanese, },
    ack,
  )
  assert_true(
    queued.account_controls.native_push == renewing.account_controls.native_push,
  )
  for result in [Ok(429), Ok(503), Err(())] {
    let (_, failed) = update_native_push(
      dispatch,
      renewing,
      Reply(request, result),
    )
    let form = @mobile_shell.Form::new()
    failed.account_controls.native_push.settings(form, English)
    assert_true(form.resolve("push", None) is Some(NativePush(Request(Remove))))
  }
}

///|
test "native push requires registration before test and successful removal before disabling" {
  let dispatch = test_dispatch()
  fn next(model : Model, msg : NativePushMsg) -> Model {
    update_native_push(dispatch, model, msg).1
  }
  fn finish(model : Model, status : Int32) -> Model {
    next(model, Reply(model.account_controls.native_push.request, Ok(status)))
  }
  fn controls(model : Model) -> @mobile_shell.Form[Msg] {
    let form = @mobile_shell.Form::new()
    model.account_controls.native_push.settings(form, English)
    form
  }
  let base = mobile_model("device-a")
  let attempt = next(base, Device(Registering))
  let registering = controls(attempt)
  assert_true(registering.resolve("push", None) is None)
  assert_true(registering.resolve("test", None) is None)
  let failed_device = next(attempt, Device(Failed))
  assert_true(failed_device.native_notifications() is Some(_))
  assert_true(
    controls(failed_device).resolve("push", None) is Some(NativePush(Enable)),
  )
  let denied = controls(next(base, Device(Blocked)))
  assert_true(denied.resolve("push", None) is Some(NativePush(Settings)))
  let device = NativePushMsg::Device(
    Ready(environment="production", token="aa"),
  )
  let pending = next(next(failed_device, Device(Registering)), device)
  assert_true(controls(pending).resolve("test", None) is None)
  let unavailable = finish(pending, 404)
  // The host clears its pending opt-in on failure. Re-enter it before the
  // next PUT so foreground refresh doesn't report the device as off.
  assert_true(
    controls(unavailable).resolve("push", None) is Some(NativePush(Enable)),
  )
  let retrying = next(next(unavailable, Device(Registering)), device)
  assert_true(
    retrying.account_controls.native_push.phase is Sending(op=Register, ..),
  )
  let on = finish(next(retrying, device), 204)
  assert_true(on.native_notifications() is None)
  assert_true(finish(next(on, Request(Test)), 401).account is None)
  assert_true(
    controls(on).resolve("test", None) is Some(NativePush(Request(Test))),
  )
  let tested = finish(next(on, Request(Test)), 202)
  assert_true(tested.account_controls.native_push.phase is Registered)
  let gone = finish(next(on, Request(Test)), 410)
  assert_true(controls(gone).resolve("test", None) is None)
  assert_true(controls(gone).resolve("push", None) is Some(NativePush(Enable)))
  let failed = finish(next(on, Request(Remove)), 502)
  assert_true(
    controls(failed).resolve("push", None) is Some(NativePush(Request(Remove))),
  )
  let off = finish(next(failed, Request(Remove)), 204)
  assert_true(controls(off).resolve("push", None) is Some(NativePush(Enable)))
}

///|
test "native push offer follows this client's accepted prompt only" {
  let cloud = integrated_cloud_model()
  let epoch = cloud.cloud.epoch
  let request = cloud.cloud.conversations["cloud-a"].send_request
  assert_true(
    submitted_task(
      CloudAction(@cloud.SendAccepted(epoch, "cloud-a", request)),
      cloud,
      cloud,
    ),
  )
  assert_false(
    submitted_task(
      CloudAction(@cloud.SendAccepted(epoch - 1, "cloud-a", request)),
      cloud,
      cloud,
    ),
  )
  assert_false(
    submitted_task(
      CloudAction(@cloud.SendAccepted(epoch, "cloud-a", request - 1)),
      cloud,
      cloud,
    ),
  )
  let sending = test_model().replace_conversation(
    with_pending_prompt(
      { ..test_conversation(), run: Starting(submission_id="mine"), },
      "mine",
      "first prompt",
    ),
  )
  fn started(id : String) -> Msg {
    FromDevice(
      Local,
      Started(
        run_id="run",
        session="desktop-test",
        model=Deepseek(V4Pro),
        max_steps=1000,
        session_root=None,
        submission_id=Some(id),
      ),
    )
  }
  let (_, accepted) = update(test_dispatch(), started("mine"), sending)
  assert_true(submitted_task(started("mine"), sending, accepted))
  assert_false(submitted_task(started("other"), sending, accepted))
  assert_false(submitted_task(started("mine"), accepted, accepted))
}
