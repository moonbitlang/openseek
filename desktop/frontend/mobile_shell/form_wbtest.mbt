///|
test "form actions only resolve enabled controls of the right kind" {
  let form : Form[String] = Form::new()
  form.field("search", "Search", "", value => "query=" + value)
  form.field("locked", "Query", "", value => value, enabled=false)
  form.button("save", "Save", "saved")
  form.button("remove", "Remove", "removed", enabled=false)
  form.picker("choice", "Choice", "one", [("one", "One")], value => value)
  let mapped = form.map(value => "/" + value)
  assert_eq(mapped.resolve("search", Some("")), Some("/query="))
  assert_eq(mapped.resolve("search", None), None)
  assert_eq(mapped.resolve("locked", Some("new")), None)
  assert_eq(mapped.resolve("save", None), Some("/saved"))
  assert_eq(mapped.resolve("save", Some("extra")), None)
  assert_eq(mapped.resolve("remove", None), None)
  assert_eq(mapped.resolve("choice:one", None), Some("/one"))
  assert_eq(mapped.resolve("choice:two", None), None)
}

///|
test "password fields report resets without echoing the draft" {
  let form : Form[String] = Form::new()
  form.field("key", "Key", "draft-secret", value => value, input="password")
  form.field("empty", "Callback", "", value => value, input="password")
  assert_false(ToJson::to_json(form.items).stringify().contains("draft-secret"))
  assert_true(form.items[0] is { "hasValue": true, .. })
  assert_true(form.items[1] is { "hasValue": false, .. })
  assert_eq(form.resolve("key", Some("new")), Some("new"))
}

///|
test "a native edit distinguishes an empty draft from an action" {
  for
    endpoint in [
      skills_content, settings_data, settings_engine, schedules, transfers, api_setup,
      project_picker,
    ] {
    let decode = endpoint.decode
    assert_true(
      decode("field", { "token": "a", "value": "" })
      is Some({ value: Some(""), .. }),
    )
    assert_true(decode("button", { "token": "a" }) is Some({ value: None, .. }))
    assert_true(decode("field", { "token": "a", "value": false }) is None)
    assert_true(decode("field", { "value": "x" }) is None)
  }
}
