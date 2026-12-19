///|
/// A stateless engine tokenizer factory for registry tests.
fn toy_engine_tokenizer() -> @highlight.Tokenizer {
  @highlight.Mode::new("toy", initial=(), tokenize_line=(_, state, _) => state).tokenizer()
}

///|
test "registry lookup resolves registered languages only" {
  let registry = @syntax.TokenizationRegistry()
  assert_true(registry.create_tokenizer("toy") is None)
  registry.register("toy", toy_engine_tokenizer) |> ignore
  assert_true(registry.create_tokenizer("toy") is Some(_))
  assert_true(registry.create_tokenizer("unknown") is None)
}

///|
test "registry handle_change preserves language order and subscriptions" {
  let registry = @syntax.TokenizationRegistry()
  let first_languages : Array[Array[String]] = []
  let first_color_flags : Array[Bool] = []
  let second_languages : Array[Array[String]] = []
  let first_subscription = registry.on_did_change(event => {
    first_languages.push(event.changed_languages)
    first_color_flags.push(event.changed_color_map)
  })
  registry.on_did_change(event => second_languages.push(event.changed_languages))
  |> ignore

  registry.handle_change(["outer", "embedded", "template"])
  assert_eq(first_languages.length(), 1)
  assert_eq(first_languages[0].join(","), "outer,embedded,template")
  assert_false(first_color_flags[0])
  assert_eq(second_languages[0].join(","), "outer,embedded,template")

  first_subscription.dispose()
  registry.handle_change(["remaining"])
  assert_eq(first_languages.length(), 1)
  assert_eq(second_languages.length(), 2)
  assert_eq(second_languages[1].join(","), "remaining")
}

///|
test "registry replacement makes stale dispose inert and active dispose notifies" {
  let registry = @syntax.TokenizationRegistry()
  let changed_languages : Array[Array[String]] = []
  let color_flags : Array[Bool] = []
  let mut support_visible_when_registered = false
  registry.on_did_change(event => {
    changed_languages.push(event.changed_languages)
    color_flags.push(event.changed_color_map)
    if changed_languages.length() == 1 {
      support_visible_when_registered = registry.create_tokenizer("toy")
        is Some(_)
    }
  })
  |> ignore

  let stale = registry.register("toy", toy_engine_tokenizer)
  let active = registry.register("toy", toy_engine_tokenizer)
  assert_true(support_visible_when_registered)
  assert_eq(changed_languages.length(), 2)
  assert_false(color_flags[0])
  assert_false(color_flags[1])

  stale.dispose()
  assert_eq(changed_languages.length(), 2)
  assert_true(registry.create_tokenizer("toy") is Some(_))

  active.dispose()
  assert_eq(changed_languages.length(), 3)
  assert_eq(changed_languages[2].join(","), "toy")
  assert_false(color_flags[2])
  assert_true(registry.create_tokenizer("toy") is None)
}

///|
test "registry is_resolved is true without lazy factory state" {
  let registry = @syntax.TokenizationRegistry()
  assert_true(registry.is_resolved("missing"))
  registry.register("toy", toy_engine_tokenizer) |> ignore
  assert_true(registry.is_resolved("toy"))
}

///|
test "registry color map retains CSS values and emits active languages" {
  let registry = @syntax.TokenizationRegistry()
  assert_true(registry.get_color_map() is None)
  let changed_languages : Array[Array[String]] = []
  let color_flags : Array[Bool] = []
  registry.on_did_change(event => {
    changed_languages.push(event.changed_languages)
    color_flags.push(event.changed_color_map)
  })
  |> ignore
  registry.register("moonbit", toy_engine_tokenizer) |> ignore
  registry.register("javascript", toy_engine_tokenizer) |> ignore
  changed_languages.clear()
  color_flags.clear()

  let colors = ["transparent", "rgb(1 2 3)", "var(--editor-bg)"]
  registry.set_color_map(colors)
  assert_eq(changed_languages.length(), 1)
  assert_eq(changed_languages[0].join(","), "moonbit,javascript")
  assert_true(color_flags[0])
  guard registry.get_color_map() is Some(retained) else {
    fail("expected retained color map")
  }
  assert_eq(retained.join("|"), "transparent|rgb(1 2 3)|var(--editor-bg)")

  // The source stores the supplied array directly. Mutating it proves this
  // adaptation neither parses nor copies CSS expressions.
  colors[0] = "color(display-p3 1 0 0)"
  guard registry.get_color_map() is Some(same_colors) else {
    fail("expected retained color map")
  }
  assert_eq(same_colors[0], "color(display-p3 1 0 0)")
}

///|
test "registry default background requires color index two" {
  let registry = @syntax.TokenizationRegistry()
  assert_true(registry.get_default_background() is None)
  registry.set_color_map([])
  assert_true(registry.get_default_background() is None)
  registry.set_color_map(["zero", "one"])
  assert_true(registry.get_default_background() is None)
  registry.set_color_map(["zero", "one", "two"])
  assert_true(registry.get_default_background() == Some("two"))
}

///|
test "registry creates a fresh tokenizer on every lookup" {
  let registry = @syntax.TokenizationRegistry()
  let created = Ref(0)
  registry.register("toy", () => {
    created.val += 1
    toy_engine_tokenizer()
  })
  |> ignore
  assert_eq(created.val, 0)
  assert_true(registry.create_tokenizer("toy") is Some(_))
  assert_true(registry.create_tokenizer("toy") is Some(_))
  assert_eq(created.val, 2)
  assert_true(registry.create_tokenizer("missing") is None)
}
