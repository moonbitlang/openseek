///|
fn encode_json_bytes(json : Json) -> Bytes {
  @utf8.encode(json.stringify())
}

///|
test "Cloud cached content retains only the server's opaque HTTP validator" {
  let etag = "W/\"content-v1-opaque\""
  let reply = decode_read_file_reply(
    encode_json_bytes({
      "kind": "content",
      "content": "hello",
      "absolute": "/hello.txt",
      "sig": "wire-signature",
    }),
    Some(etag),
  )
  assert_eq(
    reply,
    @protocol.Content(content="hello", absolute="/hello.txt", sig=etag),
  )
  assert_true(
    decode_read_file_reply(encode_json_bytes({ "kind": "oversized" }), None)
    is Oversized,
  )
  assert_true(
    decode_read_file_reply(encode_json_bytes({ "kind": "binary" }), None)
    is Binary,
  )
  let binary = decode_read_file_reply(
    encode_json_bytes({
      "kind": "binary_content",
      "data_base64": "AA==",
      "media_type": "image/png",
      "sig": "wire",
    }),
    Some(etag),
  )
  assert_eq(
    binary,
    @protocol.BinaryContent(
      data_base64="AA==",
      media_type="image/png",
      sig=etag,
    ),
  )
  for etag in [None, Some("")] {
    for
      payload in [
        encode_json_bytes({
          "kind": "content",
          "content": "hello",
          "absolute": "/hello.txt",
          "sig": "wire",
        }),
        encode_json_bytes({
          "kind": "binary_content",
          "data_base64": "AA==",
          "media_type": "image/png",
          "sig": "wire",
        }),
      ] {
      let malformed = try {
        ignore(decode_read_file_reply(payload, etag))
        false
      } catch {
        RequestError(Malformed) => true
        _ => false
      }
      assert_true(malformed)
    }
  }
}

///|
test "decode_read_file_reply rejects invalid UTF-8, non-object roots, and bad field types" {
  let etag = Some("W/\"etag\"")
  let invalid_inputs : Array[Bytes] = [
    // Invalid UTF-8 continuation / overlong bytes
    Bytes::from_array([b'\xFF', b'\xFE']),
    Bytes::from_array([b'\xC0', b'\xAF']),
    // Empty and non-JSON payloads
    b"",
    @utf8.encode("not json"),
    // Non-object JSON roots
    @utf8.encode("null"),
    @utf8.encode("[]"),
    @utf8.encode("\"content\""),
    @utf8.encode("42"),
    // Unknown kind / missing or wrong-type fields
    encode_json_bytes({ "kind": "unknown" }),
    encode_json_bytes({ "kind": "content", "content": "hi", "absolute": "/a" }),
    encode_json_bytes({
      "kind": "content",
      "content": 123,
      "absolute": "/a",
      "sig": "s",
    }),
    encode_json_bytes({
      "kind": "content",
      "content": "hi",
      "absolute": null,
      "sig": "s",
    }),
    encode_json_bytes({
      "kind": "binary_content",
      "data_base64": "AA==",
      "media_type": "image/png",
    }),
    encode_json_bytes({
      "kind": "binary_content",
      "data_base64": 42,
      "media_type": "image/png",
      "sig": "s",
    }),
  ]
  for bytes in invalid_inputs {
    let rejected = try {
      ignore(decode_read_file_reply(bytes, etag))
      false
    } catch {
      RequestError(Malformed) => true
      _ => false
    }
    assert_true(rejected)
  }
}

///|
/// MoonBit runs `async test` blocks concurrently within the same JS process, so
/// tests that patch `globalThis.fetch` must serialize access to avoid clobbering
/// each other's mock handlers.
// language = javascript
extern "js" fn acquire_fetch_mock_lock() -> @js_async.Promise[() -> Unit] =
  #| () => {
  #|   const tail = globalThis.__cloudClientFetchMockLock || Promise.resolve();
  #|   let release;
  #|   const next = new Promise(resolve => { release = resolve; });
  #|   globalThis.__cloudClientFetchMockLock = tail.then(() => next);
  #|   return tail.then(() => () => release());
  #| }

///|
// language = javascript
extern "js" fn mock_streaming_fetch(
  mode : String,
  on_cancel : () -> Unit,
  on_signal_abort : () -> Unit,
) -> () -> Unit =
  #| (mode, onCancel, onSignalAbort) => {
  #|   const previous = globalThis.fetch;
  #|   globalThis.fetch = (url, options) => {
  #|     const signal = options && options.signal;
  #|     if (mode === "abort") {
  #|       return new Promise((_resolve, reject) => {
  #|         const fail = () => {
  #|           onSignalAbort();
  #|           reject(Object.assign(new Error("aborted"), { name: "AbortError" }));
  #|         };
  #|         if (signal && signal.aborted) { fail(); return; }
  #|         if (signal) signal.addEventListener("abort", fail, { once: true });
  #|       });
  #|     }
  #|     if (mode === "non2xx") {
  #|       const body = new ReadableStream({
  #|         start(controller) {
  #|           controller.enqueue(new TextEncoder().encode("error body"));
  #|         },
  #|         cancel() { onCancel(); },
  #|       });
  #|       return Promise.resolve(new Response(body, { status: 503 }));
  #|     }
  #|     if (mode === "content_length_oversized") {
  #|       const body = new ReadableStream({
  #|         start(controller) {
  #|           controller.enqueue(new TextEncoder().encode("{\"kind\":\"content\"}"));
  #|         },
  #|         cancel() { onCancel(); },
  #|       });
  #|       return Promise.resolve(new Response(body, {
  #|         status: 200,
  #|         headers: { "Content-Length": "4096", ETag: "\"etag-1\"" },
  #|       }));
  #|     }
  #|     if (mode === "stream_oversized") {
  #|       let emitted = 0;
  #|       const body = new ReadableStream({
  #|         pull(controller) {
  #|           emitted += 1;
  #|           controller.enqueue(new Uint8Array(600).fill(65));
  #|           if (emitted >= 5) controller.close();
  #|         },
  #|         cancel() { onCancel(); },
  #|       });
  #|       return Promise.resolve(new Response(body, {
  #|         status: 200,
  #|         headers: { ETag: "\"etag-2\"" },
  #|       }));
  #|     }
  #|     const payload = JSON.stringify({
  #|       kind: "content",
  #|       content: "ok",
  #|       absolute: "/ok.html",
  #|       sig: "raw",
  #|     });
  #|     const encoded = new TextEncoder().encode(payload);
  #|     const half = Math.floor(encoded.length / 2);
  #|     const body = new ReadableStream({
  #|       start(controller) {
  #|         controller.enqueue(encoded.slice(0, half));
  #|         controller.enqueue(encoded.slice(half));
  #|         controller.close();
  #|       },
  #|     });
  #|     return Promise.resolve(new Response(body, {
  #|       status: 200,
  #|       headers: { ETag: "\"etag-ok\"" },
  #|     }));
  #|   };
  #|   return () => { globalThis.fetch = previous; };
  #| }

///|
async test "read_file enforces streaming max_wire_bytes, cancels non-2xx bodies, and propagates cancellation" {
  let unlock = acquire_fetch_mock_lock().wait()
  defer unlock()
  // 1. Streaming read within max_wire_bytes reassembles multi-chunk body cleanly.
  {
    let restore = mock_streaming_fetch("ok", () => (), () => ())
    defer restore()
    let reply = read_file(
      "tok",
      "sess",
      "ok.html",
      allow_large=true,
      max_wire_bytes=4096,
    )
    assert_eq(
      reply,
      @protocol.Content(content="ok", absolute="/ok.html", sig="\"etag-ok\""),
    )
  }
  // 2. Non-2xx response cancels the unread response body and reports Http(status).
  {
    let cancelled = Ref(false)
    let restore = mock_streaming_fetch("non2xx", () => cancelled.val = true, () => {
      ()
    })
    defer restore()
    let status = try {
      ignore(
        read_file(
          "tok",
          "sess",
          "err.html",
          allow_large=true,
          max_wire_bytes=1024,
        ),
      )
      0
    } catch {
      RequestError(Http(code)) => code
      _ => -1
    }
    assert_eq(status, 503)
    assert_true(cancelled.val)
  }
  // 3. Oversized Content-Length cancels the body immediately and returns Oversized.
  {
    let cancelled = Ref(false)
    let restore = mock_streaming_fetch(
      "content_length_oversized",
      () => cancelled.val = true,
      () => (),
    )
    defer restore()
    let reply = read_file(
      "tok",
      "sess",
      "huge.html",
      allow_large=true,
      max_wire_bytes=1024,
    )
    assert_eq(reply, @protocol.Oversized)
    assert_true(cancelled.val)
  }
  // 4. Streaming body exceeding max_wire_bytes without Content-Length cancels reader and returns Oversized.
  {
    let cancelled = Ref(false)
    let restore = mock_streaming_fetch(
      "stream_oversized",
      () => cancelled.val = true,
      () => (),
    )
    defer restore()
    let reply = read_file(
      "tok",
      "sess",
      "stream.html",
      allow_large=true,
      max_wire_bytes=1024,
    )
    assert_eq(reply, @protocol.Oversized)
    assert_true(cancelled.val)
  }
  // 5. Aborting a read_file task propagates cancellation instead of swallowing it as Unreachable.
  let signal_aborted = Ref(false)
  let caught_request_error = Ref(false)
  let completed = Ref(false)
  let observed_cancelled = Ref(false)
  let restore = mock_streaming_fetch("abort", () => (), () => {
    signal_aborted.val = true
  })
  defer restore()
  let controller = @js_async.AbortController::new()
  let promise = @js_async.Promise::from_async(
    () => {
      defer {
        observed_cancelled.val = @async.is_being_cancelled()
      }
      try {
        ignore(
          read_file(
            "tok",
            "sess",
            "slow.html",
            allow_large=true,
            max_wire_bytes=1024,
          ),
        )
        completed.val = true
      } catch {
        RequestError(_) => caught_request_error.val = true
        err => raise err
      }
    },
    abort_signal=controller.signal(),
  )
  controller.abort()
  let rejected = try {
    promise.wait()
    false
  } catch {
    _ => true
  }
  assert_true(rejected)
  assert_true(signal_aborted.val)
  assert_false(completed.val)
  assert_false(caught_request_error.val)
  assert_true(observed_cancelled.val)
}

///|
test "file_content_path includes scope=artifact only for session artifact reads" {
  assert_eq(
    file_content_path("sess", "reports/demo.html", false),
    "/v1/sessions/sess/files/content?path=reports%2Fdemo.html",
  )
  assert_eq(
    file_content_path("sess", "reports/demo.html", true, scope=Workspace),
    "/v1/sessions/sess/files/content?path=reports%2Fdemo.html&allow_large=true",
  )
  assert_eq(
    file_content_path("sess", "speedup-v1.html", true, scope=Artifact),
    "/v1/sessions/sess/files/content?path=speedup-v1.html&allow_large=true&scope=artifact",
  )
}

///|
// language = javascript
extern "js" fn mock_head_fetch(
  status : Int32,
  etag_header_name : String,
  etag_value : String,
  on_request : (String, String, String) -> Unit,
) -> () -> Unit =
  #| (status, etagHeaderName, etagValue, onRequest) => {
  #|   const previous = globalThis.fetch;
  #|   globalThis.fetch = (url, options = {}) => {
  #|     const headers = options.headers || {};
  #|     const getHeader = name => {
  #|       if (headers instanceof Headers) return headers.get(name) || "";
  #|       const key = Object.keys(headers).find(k => k.toLowerCase() === name.toLowerCase());
  #|       return key ? String(headers[key]) : "";
  #|     };
  #|     onRequest(String(url), String(options.method || "GET"), getHeader("If-None-Match"));
  #|     const replyHeaders = {};
  #|     if (etagHeaderName) replyHeaders[etagHeaderName] = etagValue;
  #|     return Promise.resolve(new Response(null, { status, headers: replyHeaders }));
  #|   };
  #|   return () => { globalThis.fetch = previous; };
  #| }

///|
async test "file_signature and file_unchanged handle 304, 200 ETag variants, oversized HEAD, and errors" {
  let unlock = acquire_fetch_mock_lock().wait()
  defer unlock()
  let cached = "W/\"content-v1-abc\""

  // 1. 304 Not Modified preserves cached signature and reports unchanged.
  {
    let seen = Ref(("", "", ""))
    let restore = mock_head_fetch(304, "", "", (u, m, inm) => {
      seen.val = (u, m, inm)
    })
    defer restore()
    assert_eq(
      file_signature("tok", "s1", "demo.html", cached~, scope=Artifact),
      @protocol.Present(cached),
    )
    assert_true(seen.val.0.contains("scope=artifact"))
    assert_eq(seen.val.1, "HEAD")
    assert_eq(seen.val.2, cached)
    assert_true(
      file_unchanged("tok", "s1", "demo.html", cached, scope=Artifact),
    )
  }

  // 2. 200 OK with lowercase `etag` header matches cached validator cleanly.
  {
    let restore = mock_head_fetch(200, "etag", cached, (_, _, _) => ())
    defer restore()
    assert_eq(
      file_signature("tok", "s1", "demo.html", cached~),
      @protocol.Present(cached),
    )
    assert_true(file_unchanged("tok", "s1", "demo.html", cached))
  }

  // 3. 200 OK with oversized weak validator (`W/"oversized-v1-..."`) does not match `content-v1`.
  {
    let oversized_etag = "W/\"oversized-v1-1-2-67108865-0-0\""
    let restore = mock_head_fetch(200, "ETag", oversized_etag, (_, _, _) => ())
    defer restore()
    assert_eq(
      file_signature("tok", "s1", "big.log", cached~),
      @protocol.Present(oversized_etag),
    )
    assert_false(file_unchanged("tok", "s1", "big.log", cached))
  }

  // 4. 200 OK without ETag (legacy oversized HEAD) returns Present("") and false instead of Malformed.
  {
    let restore = mock_head_fetch(200, "", "", (_, _, _) => ())
    defer restore()
    assert_eq(
      file_signature("tok", "s1", "big.log", cached~),
      @protocol.Present(""),
    )
    assert_false(file_unchanged("tok", "s1", "big.log", cached))
  }

  // 5. 404 returns Missing from file_signature and Http(404) from file_unchanged.
  {
    let restore = mock_head_fetch(404, "", "", (_, _, _) => ())
    defer restore()
    assert_eq(file_signature("tok", "s1", "gone.html"), @protocol.Missing)
    let status = try {
      ignore(file_unchanged("tok", "s1", "gone.html", cached))
      0
    } catch {
      RequestError(Http(code)) => code
      _ => -1
    }
    assert_eq(status, 404)
  }

  // 6. 401, 409, 413, and 503 map cleanly to Unauthorized, Busy, Http(413), Http(503).
  for
    (code, expected) in [
      (401, Unauthorized),
      (409, Busy),
      (413, Http(413)),
      (503, Http(503)),
    ] {
    let restore = mock_head_fetch(code, "", "", (_, _, _) => ())
    defer restore()
    let sig_err = try {
      ignore(file_signature("tok", "s1", "err.html"))
      None
    } catch {
      RequestError(failure) => Some(failure)
      _ => None
    }
    assert_true(sig_err == Some(expected))
    let unchanged_err = try {
      ignore(file_unchanged("tok", "s1", "err.html", cached))
      None
    } catch {
      RequestError(failure) => Some(failure)
      _ => None
    }
    assert_true(unchanged_err == Some(expected))
  }
}
