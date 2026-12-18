///|
test "editor wire coordinates respect the CLI position convention" {
  let fields : Map[String, Json] = {
    "session": "s",
    "root": "/w",
    "path": "a.mbt",
    "line": 0,
    "character": 0,
  }
  let _ : @types.LspHoverPayload = @json.from_json(Json::object(fields))
  for key in ["line", "character"] {
    for n in [-1, 2147483647] {
      fields[key] = Json::number(n.to_double())
      try {
        let _ : @types.LspHoverPayload = @json.from_json(Json::object(fields))
      } catch {
        _ => ()
      } noraise {
        _ => fail("invalid hover position accepted")
      }
    }
    fields[key] = 0
  }
  fields["column"] = 1
  try {
    let _ : @types.MoonIdeNavigationPayload = @json.from_json(
      Json::object(fields),
    )
  } catch {
    _ => ()
  } noraise {
    _ => fail("zero navigation line accepted")
  }
  fields["line"] = 1
  let _ : @types.MoonIdeNavigationPayload = @json.from_json(
    Json::object(fields),
  )
}
