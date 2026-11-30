// The embedding host owns the socket pair. Each line names a session and
// operation. One MoonBit runtime owns the question services for all sessions.

///|
#export_name("seekmoon_questions_run")
pub fn run(fd : @types.Fd) -> Unit {
  @async.run_async_main(() => {
    let stream = @raw_fd.RawFdStream(fd)
    defer stream.close()
    let services : Map[String, @user_questions.Service] = Map([])
    let output : @async.Queue[Json] = Queue(kind=Unbounded)
    @async.with_task_group(group => {
      group.spawn_bg(no_wait=true, () => {
        while true {
          stream.write(@utf8.encode(output.get().stringify() + "\n"))
        }
      })
      while stream.read_until(b"\n") is Some(line) {
        let frame = @json.parse(@utf8.decode(line))
        guard frame
          is { "id": id, "session": String(session), "op": String(op), .. } else {
          fail("invalid host frame")
        }
        if op == "forget" || op == "detach" {
          if services.get(session) is Some(service) {
            service.detach(session)
            if op == "forget" {
              services.remove(session)
            }
          }
          continue
        }
        let service = services.get_or_init(session, () => {
          @user_questions.Service()
        })
        fn changed() -> Unit {
          ignore(
            output.try_put({
              "id": id,
              "snapshot": service.snapshot().to_json(),
            }) catch {
              _ => false
            },
          )
        }
        group.spawn_bg(() => {
          let reply : Json = try {
            match frame {
              { "op": "dispatch", "body": message, .. } => {
                let dispatcher = @mcp.Dispatcher(
                  [service.tool(_ => (), changed)],
                  version="1",
                )
                dispatcher.dispatch(message, session~).unwrap_or(null)
              }
              { "op": "answer", "body": body, .. } => {
                let answer : @protocol.UserQuestionAnswer = @json.from_json(
                  body,
                )
                guard answer.session == session else {
                  fail("question belongs to another session")
                }
                service.answer(answer)
                {
                  "snapshot": service.snapshot().to_json(),
                  "inputs": Json(
                    service
                    .take_inputs()
                    .map(input => {
                      let (_, text, id) = input
                      ({ "text": Json(text), "id": Json(id) } : Json)
                    }),
                  ),
                }
              }
              _ => fail("unknown question operation")
            }
          } catch {
            error => {
              output.put({ "id": id, "error": error.to_string() })
              return
            }
          }
          output.put({ "id": id, "reply": reply })
        })
      }
    })
  })
}
