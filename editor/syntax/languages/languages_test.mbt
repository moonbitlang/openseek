///|
test "every editor language id resolves to an engine tokenizer" {
  let names : Array[(String, String?)] = [
    for id in @languages.editor_language_ids => {
      (id, @languages.create_tokenizer(id).map(tokenizer => tokenizer.name))
    }
  ]
  debug_inspect(
    names,
    content=(
      #|[
      #|  ("moonbit", Some("moonbit")),
      #|  ("javascript", Some("javascript")),
      #|  ("typescript", Some("typescript")),
      #|  ("json", Some("json")),
      #|  ("markdown", Some("markdown")),
      #|  ("moonbit-config", Some("moon_config")),
      #|  ("css", Some("css")),
      #|  ("scss", Some("scss")),
      #|  ("less", Some("less")),
      #|  ("html", Some("htmlmixed")),
      #|  ("sql", Some("sql")),
      #|  ("toml", Some("toml")),
      #|  ("yaml", Some("yaml")),
      #|]
    ),
  )
}

///|
test "fence names and aliases resolve, unknown names do not" {
  let resolved = [
    "mbt", "mbtx", "js", "ts", "md", "moon.pkg", "JSON", "yml", "htm", "postgresql",
    "python",
  ].map(name => {
    (name, @languages.create_tokenizer(name).map(tokenizer => tokenizer.name))
  })
  debug_inspect(
    resolved,
    content=(
      #|[
      #|  ("mbt", Some("moonbit")),
      #|  ("mbtx", Some("moonbit")),
      #|  ("js", Some("javascript")),
      #|  ("ts", Some("typescript")),
      #|  ("md", Some("markdown")),
      #|  ("moon.pkg", Some("moon_config")),
      #|  ("JSON", Some("json")),
      #|  ("yml", Some("yaml")),
      #|  ("htm", Some("htmlmixed")),
      #|  ("postgresql", Some("postgres")),
      #|  ("python", None),
      #|]
    ),
  )
}

///|
test "each lookup builds an independent tokenizer" {
  guard @languages.create_tokenizer("moonbit") is Some(first) else {
    fail("no moonbit")
  }
  guard @languages.create_tokenizer("moonbit") is Some(second) else {
    fail("no moonbit")
  }
  // A language directive moves the first tokenizer to a new state; the
  // second, built separately, has interned only its initial state.
  let sink = @highlight.TokenSink::new(Abort)
  let next = first.tokenize_line(
    "// language = javascript",
    first.initial,
    sink,
  )
  assert_true(next != first.initial)
  assert_eq(first.state_count(), 2)
  assert_eq(second.state_count(), 1)
}

///|
test "registration offers a fresh tokenizer factory per editor language" {
  let registered : Array[(String, Int32)] = []
  @languages.register_editor_languages((id, create) => {
    let a = create()
    let _ = a.tokenize_line(
      "// language = javascript",
      a.initial,
      @highlight.TokenSink::new(Repair),
    )
    registered.push((id, create().state_count()))
  })
  // Whatever one factory call's tokenizer interned, the next starts fresh.
  assert_eq(
    registered,
    @languages.editor_language_ids.iter().map(id => (id, 1)).collect(),
  )
}

///|
test "factories exist only for highlighted names" {
  assert_true(@languages.tokenizer_factory("moonbit-config") is Some(_))
  assert_true(@languages.tokenizer_factory("MBT") is Some(_))
  assert_true(@languages.tokenizer_factory("python") is None)
  guard @languages.tokenizer_factory("ts") is Some(create) else {
    fail("no typescript")
  }
  assert_eq(create().name, "typescript")
}

///|
test "html highlights its script and style bodies with the registered languages" {
  guard @languages.create_tokenizer("html") is Some(tokenizer) else {
    fail("no html tokenizer")
  }
  let sink = @highlight.TokenSink::new(Abort)
  let source = "<style>p { color: red }</style><script>let x = 1</script>"
  ignore(tokenizer.tokenize_line(source, tokenizer.initial, sink))
  let tokens = [
    for token in sink.tokens() => {
      (source[token.start:token.end].to_owned(), token.tag.to_string())
    }
  ]
  // CSS properties and JavaScript keywords only appear if the embedded
  // languages resolved through the registry.
  assert_true(tokens.contains(("color", "property")))
  assert_true(tokens.contains(("let", "keyword")))
}
