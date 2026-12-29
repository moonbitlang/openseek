///|
test "encode without chips passes the task through untouched" {
  assert_eq(@mention_context.encode([], "plain prompt"), "plain prompt")
  assert_eq(@mention_context.encode([], "  padded  "), "padded")
}

///|
test "encode lays out the task first, then the tagged mention block" {
  let content = @mention_context.encode(
    [
      Skill(name="review-pr"),
      File(path="src/main.mbt"),
      Symbol(name="parse_hover", file="src/hover.mbt", line=5),
      Symbol(name="unplaced", file="", line=0),
      Annotation(
        file="src/hover.mbt",
        start_line=12,
        end_line=13,
        quote="fn parse_hover() {\n  ...\n}",
        comment="this looks wrong",
        side=@mention_context.WorkingRevision,
      ),
    ],
    "look at this",
  )
  inspect(
    content,
    content=(
      #|look at this
      #|
      #|<user_mentions>
      #|<skill name="review-pr"/>
      #|<file path="src/main.mbt"/>
      #|<symbol name="parse_hover" file="src/hover.mbt" line="5"/>
      #|<symbol name="unplaced"/>
      #|<annotation file="src/hover.mbt" lines="12-13">
      #|<quote>
      #|fn parse_hover() {
      #|  ...
      #|}
      #|</quote>
      #|<user_comment>
      #|this looks wrong
      #|</user_comment>
      #|</annotation>
      #|</user_mentions>
    ),
  )
}

///|
test "semantic search mentions round-trip as one aggregate reference" {
  let reference : @mention_context.SemanticSearchReference = {
    id: "search-1",
    root: "/work",
    patterns: ["inspect($(x:arg))", "match($x)"],
    include_glob: "src/**",
    exclude_glob: "src/generated/**",
    matches: [
      {
        rule_id: "inspect-rule",
        description: None,
        file: "src/main.mbt",
        start_line: 4,
        start_column: 1,
        end_line: 4,
        end_column: 12,
        matched_source: "inspect(x)",
      },
      {
        rule_id: "match-rule",
        description: Some("match expressions"),
        file: "src/other.mbt",
        start_line: 9,
        start_column: 1,
        end_line: 10,
        end_column: 8,
        matched_source: "match(value)",
      },
    ],
  }
  let mention = @mention_context.SemanticSearch(reference)
  let encoded = @mention_context.encode([mention], "Explain these matches")
  assert_true(
    encoded.contains(
      "<match file=\"src/main.mbt\" lines=\"4-4\" columns=\"1-12\" rule=\"inspect-rule\">\ninspect(x)\n</match>",
    ),
  )
  assert_false(encoded.contains("<matched_source>"))
  assert_false(encoded.contains("pattern=\"inspect($(x:arg))\""))
  let parsed = @mention_context.parse(encoded).unwrap()
  assert_eq(parsed.task, "Explain these matches")
  assert_eq(parsed.mentions, [mention])
  assert_true(@mention_context.label(mention).contains("2 patterns"))
  assert_true(@mention_context.target(mention) is None)
}

///|
test "large semantic searches round-trip as a JSONL file reference" {
  let mention = @mention_context.SemanticSearchArtifact({
    path: ".openseek/agent-context/semantic-search/semantic-search-4-2.jsonl",
    pattern_count: 2,
    match_count: 812,
  })
  let encoded = @mention_context.encode([mention], "Inspect this selection")
  assert_true(encoded.contains("<semantic_search_file"))
  guard @mention_context.parse(encoded) is Some(parsed) else {
    fail("expected semantic search file reference")
  }
  assert_eq(parsed.mentions, [mention])
  assert_eq(parsed.task, "Inspect this selection")
}

///|
test "Office selections preserve materialized JSON in the prompt envelope" {
  let materialized = "{\"schema\":\"office.selection.materialized.v1\",\"selection\":{\"file\":\"report.docx\",\"text\":\"A < B & C\\nnext\"}}"
  let mention = @mention_context.OfficeSelection(materialized~)
  let encoded = @mention_context.encode([mention], "Explain this")
  assert_true(encoded.contains("<office_selection>\n"))
  assert_true(encoded.contains("office.selection.materialized.v1"))
  guard @mention_context.parse(encoded) is Some(parsed) else {
    fail("Office selection should round-trip")
  }
  @debug.assert_eq(parsed.mentions, [mention])
  assert_eq(@mention_context.label(mention), "Office selection")
  assert_true(@mention_context.target(mention) is None)
}

///|
test "encode of chips alone omits the task block" {
  inspect(
    @mention_context.encode([Skill(name="review-pr")], "  "),
    content=(
      #|<user_mentions>
      #|<skill name="review-pr"/>
      #|</user_mentions>
    ),
  )
}

///|
test "parse round-trips what encode wrote" {
  let mentions : Array[@mention_context.MentionRef] = [
    Skill(name="review-pr"),
    File(path="src/main.mbt"),
    Symbol(name="parse_hover", file="src/hover.mbt", line=5),
    Symbol(name="unplaced", file="", line=0),
    Annotation(
      file="src/hover.mbt",
      start_line=12,
      end_line=13,
      quote="fn parse_hover() {\n  ...\n}",
      comment="this looks wrong",
      side=@mention_context.WorkingRevision,
    ),
  ]
  let task = "look at this\nand this"
  guard @mention_context.parse(@mention_context.encode(mentions, task))
    is Some(parsed) else {
    fail("round trip failed")
  }
  assert_eq(parsed.task, task)
  @debug.assert_eq(parsed.mentions, mentions)
}

///|
test "attribute escaping preserves structural filename characters" {
  let mentions : Array[@mention_context.MentionRef] = [
    File(path="src/report\"old&amp;.mbt"),
    Symbol(name="render<preview>", file="src/line\nbreak.mbt", line=7),
  ]
  let encoded = @mention_context.encode(mentions, "inspect these")
  assert_true(
    encoded.contains("<file path=\"src/report&quot;old&amp;amp;.mbt\"/>"),
  )
  assert_true(encoded.contains("file=\"src/line&#10;break.mbt\""))
  guard @mention_context.parse(encoded) is Some(parsed) else {
    fail("escaped attributes should remain a well-formed envelope")
  }
  @debug.assert_eq(parsed.mentions, mentions)
}

///|
test "parse round-trips an annotation with empty bodies" {
  let mentions : Array[@mention_context.MentionRef] = [
    Annotation(
      file="a.mbt",
      start_line=3,
      end_line=3,
      quote="",
      comment="",
      side=@mention_context.WorkingRevision,
    ),
  ]
  guard @mention_context.parse(@mention_context.encode(mentions, ""))
    is Some(parsed) else {
    fail("round trip failed")
  }
  @debug.assert_eq(parsed.mentions, mentions)
}

///|
test "original-revision annotation side survives the prompt round trip" {
  let mentions : Array[@mention_context.MentionRef] = [
    Annotation(
      file="src/removed.mbt",
      start_line=4,
      end_line=4,
      quote="obsolete()",
      comment="good removal",
      side=@mention_context.OriginalRevision,
    ),
  ]
  let encoded = @mention_context.encode(mentions, "review this")
  assert_true(
    encoded.contains(
      "<annotation file=\"src/removed.mbt\" lines=\"4-4\" side=\"original\">",
    ),
  )
  guard @mention_context.parse(encoded) is Some(parsed) else {
    fail("round trip failed")
  }
  @debug.assert_eq(parsed.mentions, mentions)
}

///|
test "parse tolerates a trailing newline and CRLF line ends" {
  let content = "task\r\n\r\n<user_mentions>\r\n<skill name=\"review-pr\"/>\r\n</user_mentions>\r\n"
  guard @mention_context.parse(content) is Some(parsed) else {
    fail("expected envelope")
  }
  assert_eq(parsed.task, "task")
  @debug.assert_eq(parsed.mentions, [Skill(name="review-pr")])
}

///|
test "parse accepts a symbol carrying a body of truncated source" {
  let content =
    #|<user_mentions>
    #|<symbol name="parse_hover" file="src/hover.mbt" line="5">
    #|fn parse_hover() {
    #|  ...
    #|</symbol>
    #|</user_mentions>
  guard @mention_context.parse(content) is Some(parsed) else {
    fail("expected envelope")
  }
  // The body was context for the model; the chip renders from the attributes.
  @debug.assert_eq(parsed.mentions, [
    Symbol(name="parse_hover", file="src/hover.mbt", line=5),
  ])
}

///|
test "parse rejects everything that is not a well-formed envelope" {
  // An ordinary message.
  assert_true(@mention_context.parse("just a prompt") is None)
  // Tags mentioned mid-text, not as the trailing block.
  assert_true(
    @mention_context.parse("the </user_mentions> tag closes it") is None,
  )
  // A closing tag with no opener.
  assert_true(@mention_context.parse("task\n</user_mentions>") is None)
  // An empty mention block.
  assert_true(
    @mention_context.parse("<user_mentions>\n</user_mentions>") is None,
  )
  // A line that is not a mention element.
  assert_true(
    @mention_context.parse("<user_mentions>\nnot a mention\n</user_mentions>")
    is None,
  )
  // A skill with no name.
  assert_true(
    @mention_context.parse(
      "<user_mentions>\n<skill name=\"\"/>\n</user_mentions>",
    )
    is None,
  )
  // A symbol with a body but no closing tag.
  assert_true(
    @mention_context.parse(
      "<user_mentions>\n<symbol name=\"x\">\nbody\n</user_mentions>",
    )
    is None,
  )
  // An annotation missing its comment block.
  assert_true(
    @mention_context.parse(
      (
        #|<user_mentions>
        #|<annotation file="a.mbt" lines="1-2">
        #|<quote>
        #|q
        #|</quote>
        #|</annotation>
        #|</user_mentions>
      ),
    )
    is None,
  )
}

///|
test "parse takes the last opener when the task text spells one" {
  let content = @mention_context.encode(
    [Skill(name="review-pr")],
    "quoting the marker:\n<user_mentions>",
  )
  guard @mention_context.parse(content) is Some(parsed) else {
    fail("expected envelope")
  }
  // The quoted opener stays in the task; only the real block parses as chips.
  assert_eq(parsed.task, "quoting the marker:\n<user_mentions>")
  @debug.assert_eq(parsed.mentions, [Skill(name="review-pr")])
}

///|
test "pdf_manual_edits coalesce consecutive updates, cancel on undo, round-trip special text, and stay invisible to parse" {
  let e1 : @mention_context.PdfManualEdit = {
    pdf: "slides/deck.pdf",
    block_id: Some("title"),
    typst_sources: ["slides/deck.typ"],
    page: 2,
    original: "Draft \"v1\" & <tag>",
    updated: "Draft v2\n</pdf_manual_edits>",
  }
  let e2 : @mention_context.PdfManualEdit = {
    ..e1,
    original: "Draft v2\n</pdf_manual_edits>",
    updated: "Final 2026 title",
  }
  let merged = @mention_context.compose_pdf_manual_edits([], [e1, e2])
  assert_eq(merged, [{ ..e1, updated: "Final 2026 title", }])
  let reverted = @mention_context.compose_pdf_manual_edit(merged, {
    ..e1,
    original: "Final 2026 title",
    updated: "Draft \"v1\" & <tag>",
  })
  assert_eq(reverted, [])

  // Prepend onto an outgoing prompt that also carries `<user_mentions>` chips.
  let base_prompt = @mention_context.encode(
    [File(path="slides/deck.typ")],
    "Add a summary slide",
  )
  let outgoing = @mention_context.prepend_pdf_manual_edits(merged, base_prompt)
  assert_true(outgoing.has_prefix("<pdf_manual_edits>\n"))
  let (split_edits, stripped) = @mention_context.split_pdf_manual_edits(
    outgoing,
  )
  assert_eq(split_edits, merged)
  assert_eq(stripped, base_prompt)
  guard @mention_context.parse(outgoing) is Some(parsed) else {
    fail("expected mention envelope to parse with leading pdf_manual_edits")
  }
  assert_eq(parsed.task, "Add a summary slide")
  @debug.assert_eq(parsed.mentions, [File(path="slides/deck.typ")])

  // Plain prompts without `<user_mentions>` also strip cleanly without false positives.
  let plain_outgoing = @mention_context.prepend_pdf_manual_edits(
    merged, "Check page 2",
  )
  assert_eq(
    @mention_context.strip_pdf_manual_edits(plain_outgoing),
    "Check page 2",
  )
  let user_prose = "<pdf_manual_edits>\nNot a real system header\n</pdf_manual_edits>\n\nHello"
  assert_eq(@mention_context.strip_pdf_manual_edits(user_prose), user_prose)
}

///|
test "PDF edits without sources on different blocks cannot cancel each other" {
  let first : @mention_context.PdfManualEdit = {
    pdf: "report.pdf",
    page: 1,
    block_id: Some("left"),
    typst_sources: [],
    original: "A",
    updated: "B",
  }
  let second = {
    ..first,
    block_id: Some("right"),
    original: "B",
    updated: "A",
  }
  let edits = @mention_context.compose_pdf_manual_edit([first], second)
  assert_eq(edits, [first, second])
  let prompt = @mention_context.prepend_pdf_manual_edits(edits, "Continue")
  assert_false(prompt.contains("typst="))
  assert_eq(
    @mention_context.split_pdf_manual_edits(prompt),
    (edits, "Continue"),
  )
}

///|
test "earlier PDF edit envelopes remain hidden and recoverable" {
  let prompt =
    #|<pdf_manual_edits>
    #|The user manually modified text directly in the PDF preview panel, and these edits could not be written back to the Typst source automatically. Before editing or recompiling the Typst source, incorporate these text updates so they are not overwritten:
    #|<pdf_edit pdf="deck.pdf" typst="deck.typ" page="1" original="Old" updated="New"/>
    #|</pdf_manual_edits>
    #|
    #|Continue
  let (edits, task) = @mention_context.split_pdf_manual_edits(prompt)
  assert_eq(task, "Continue")
  assert_eq(edits.length(), 1)
  assert_eq(edits[0].typst_sources, ["deck.typ"])
  assert_eq(edits[0].block_id, None)
}
