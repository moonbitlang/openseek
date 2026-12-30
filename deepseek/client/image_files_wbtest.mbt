///|
/// Exercise the production route selection, then direct its traffic to localhost.
async test "Flash uses expiring MoonBit 365 file IDs for replayed user and tool images" {
  @async.with_task_group() <| group => {
    let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
    group.add_defer(() => server.close())
    let root = "http://127.0.0.1:\{server.addr.port()}/v1/deepseek"
    let endpoint = "\{root}/chat/completions"
    fn client(origin : String, key : String) -> Client {
      let configured = Client(
        api_key=key,
        model=Deepseek(V4Flash),
        api_url="\{origin}/v1/deepseek/chat/completions",
      )
      { ..configured, api_url: endpoint, }
    }
    let image = b"GIF89a"
    let url = "data:image/gif;base64,\{@base64.encode(image)}"
    let uploads : Array[String] = []
    let chats : Array[Json] = []
    let mut reject_upload = false
    group.spawn_bg(no_wait=true) <| () => {
      server.run_forever((request, body, conn) => {
        let data = body.read_all().binary()
        if request.path == "/v1/deepseek/files" {
          uploads.push(request.headers.get("Authorization").unwrap())
          assert_true(data.find(image) is Some(_))
          assert_true(data.find(b"expires_after[seconds]") is Some(_))
          if reject_upload {
            conn.send_response(429, "Busy")
            conn.write("busy")
            return
          }
          let now = @env.now().reinterpret_as_int64() / 1000
          conn.send_response(200, "OK")
          conn.write(
            (
              {
                "id": "file-\{uploads.length()}",
                "object": "file",
                "purpose": "user_data",
                "filename": "image.gif",
                "bytes": image.length(),
                "created_at": now.to_double(),
                "expires_at": (now + 3600).to_double(),
              } : Json).stringify(),
          )
        } else {
          let chat = @json.parse(@utf8.decode(data))
          chats.push(chat)
          if chat is { "stream": true, .. } {
            conn.send_response(200, "OK", extra_headers={
              "Content-Type": "text/event-stream",
            })
            conn.write(
              "data: {\"choices\":[{\"delta\":{\"content\":\"ok\"}}]}\n\ndata: [DONE]\n\n",
            )
          } else {
            conn.send_response(200, "OK")
            conn.write(
              "{\"choices\":[{\"message\":{\"role\":\"assistant\",\"content\":\"ok\"}}]}",
            )
          }
        }
      })
    }
    let history : Array[@deepseek.ChatMessage] = [
      ChatMessage(User, content=[Text("before"), ImageUrl(url~), Text("after")]),
      ChatMessage(Assistant, content=[], tool_calls=[
        ToolCall(id="1", name="image", arguments="{}"),
      ]),
      ChatMessage(Tool("1"), content=[
        ImageUrl(url~),
        ImageUrl(url="https://example.org/photo"),
        File(file_id="existing"),
      ]),
    ]
    let flash = client("https://moonbit365.com", "first")
    ignore(flash.chat(history, stream=StreamHandler(on_content_delta=_ => ())))
    ignore(flash.with_options(thinking=Low).chat(history))
    assert_eq(uploads, ["Bearer first"])
    for chat in chats {
      assert_true(
        chat
        is {
          "messages": [
            {
              "content": [
                { "text": "before", .. },
                { "type": "file", "file_id": "file-1", .. },
                { "text": "after", .. },
              ],
              ..
            },
            _,
            {
              "role": "tool",
              "content": [
                { "type": "file", "file_id": "file-1", .. },
                { "image_url": { "url": "https://example.org/photo", .. }, .. },
                { "file_id": "existing", .. },
              ],
              ..
            },
          ],
          ..
        },
      )
    }
    let cn = client("https://moonbit365.cn", "second")
    ignore(cn.chat(history))
    assert_eq(uploads, ["Bearer first", "Bearer second"])
    assert_true(chats[2].stringify().contains("file-2"))
    ignore(client("https://example.org", "other").chat(history))
    assert_true(chats[3].stringify().contains(url))
    assert_eq(uploads.length(), 2)
    // Simulate time passing without waiting an hour or changing the host clock.
    let files = cn.image_files.unwrap().files
    let (key, file) = files.iter().next().unwrap()
    files[key] = { ..file, expires_at: Some(1L), }
    ignore(cn.chat(history))
    assert_eq(uploads, ["Bearer first", "Bearer second", "Bearer second"])
    assert_true(chats[4].stringify().contains("file-3"))
    reject_upload = true
    try client("https://moonbit365.com", "third").chat(history) catch {
      HttpStatus(429, "busy") => ()
      error => raise error
    } noraise {
      _ => fail("expected upload failure")
    }
    assert_eq(uploads.length(), 4)
    assert_eq(chats.length(), 5)
  }
}
