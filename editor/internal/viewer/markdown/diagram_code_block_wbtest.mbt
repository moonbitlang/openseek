///|
test "exact diago fence renders wrapped SVG before the caller override" {
  let override_called = Ref(false)
  let rendered = render_markdown(
    (
      #|```diago extra
      #|a -> b
      #|```
    ),
    render_diago_svg=_ => Some("<svg/>"),
    code_block_renderer=fn(_, _) {
      override_called.val = true
      "<pre data-fallback=\"caller\">fallback</pre>"
    },
  )
  assert_false(override_called.val)
  assert_true(
    rendered.html.contains(
      "class=\"moonbit-viewer-markdown-diagram\" data-diagram-language=\"diago\"",
    ),
  )
  assert_true(rendered.html.contains("<svg/>"))
  assert_false(rendered.html.contains("data-fallback=\"caller\""))
  assert_true(rendered.has_code_block)
}

///|
test "exact d2 alias renders through the same Diago adapter" {
  let rendered = render_markdown(
    (
      #|```d2
      #|source -> viewer
      #|```
    ),
    render_diago_svg=_ => Some("<svg/>"),
  )
  assert_true(
    rendered.html.contains(
      "class=\"moonbit-viewer-markdown-diagram\" data-diagram-language=\"diago\"",
    ),
  )
  assert_true(rendered.html.contains("<svg/>"))
  assert_true(rendered.has_code_block)
}

///|
test "exact uml and plantuml fences wrap the supplied SVG before the caller override" {
  for language in ["uml", "plantuml"] {
    let override_called = Ref(false)
    let rendered = render_markdown(
      "```\{language}\nAlice -> Bob\n```",
      render_uml_svg=_ => Some("<svg/>"),
      code_block_renderer=fn(_, _) {
        override_called.val = true
        "<pre data-fallback=\"caller\">fallback</pre>"
      },
    )
    assert_false(override_called.val)
    assert_true(
      rendered.html.contains(
        "class=\"moonbit-viewer-markdown-diagram\" data-diagram-language=\"uml\"",
      ),
    )
    assert_true(rendered.html.contains("<svg/>"))
    assert_false(rendered.html.contains("data-fallback=\"caller\""))
    assert_true(rendered.has_code_block)
  }
}

///|
test "a declined UML render falls through to the supplied tokenized renderer" {
  let rendered = render_markdown(
    (
      #|```uml
      #|@@@
      #|```
    ),
    render_uml_svg=_ => None,
    code_block_renderer=render_tokenized_code_block,
  )
  assert_true(rendered.html.contains("monaco-tokenized-source"))
  assert_true(rendered.html.contains("@@@"))
  assert_false(rendered.html.contains("moonbit-viewer-markdown-diagram"))
  assert_true(rendered.has_code_block)
}

///|
test "invalid diago falls through to the supplied tokenized renderer" {
  let rendered = render_markdown(
    (
      #|```diago
      #|a ->
      #|```
    ),
    render_diago_svg=_ => None,
    code_block_renderer=render_tokenized_code_block,
  )
  assert_true(rendered.html.contains("monaco-tokenized-source"))
  assert_true(rendered.html.contains("a"))
  assert_false(rendered.html.contains("moonbit-viewer-markdown-diagram"))
  assert_true(rendered.has_code_block)
}

///|
test "invalid diago without an override falls through to cmark code HTML" {
  let rendered = render_markdown(
    (
      #|```diago
      #|a ->
      #|```
    ),
    render_diago_svg=_ => None,
  )
  assert_true(rendered.html.contains("<pre><code class=\"language-diago\">"))
  assert_true(rendered.html.contains("a -&gt;"))
  assert_false(rendered.html.contains("moonbit-viewer-markdown-diagram"))
  assert_true(rendered.has_code_block)
}

///|
test "deferred diagrams wrap escaped source fallbacks before caller override" {
  let override_called = Ref(false)
  let rendered = render_markdown(
    (
      #|```d2
      #|a -> <b/>
      #|```
      #|
      #|```plantuml
      #|Alice -> Bob
      #|```
    ),
    defer_diagrams=true,
    code_block_renderer=fn(_, _) {
      override_called.val = true
      "<pre data-fallback=\"caller\">fallback</pre>"
    },
  )
  assert_false(override_called.val)
  assert_true(
    rendered.html.contains(
      "class=\"moonbit-viewer-markdown-diagram\" data-diagram-language=\"diago\" data-diagram-state=\"fallback\"",
    ),
  )
  assert_true(
    rendered.html.contains(
      "<pre><code class=\"language-d2\">a -&gt; &lt;b/&gt;",
    ),
  )
  assert_true(
    rendered.html.contains(
      "class=\"moonbit-viewer-markdown-diagram\" data-diagram-language=\"uml\" data-diagram-state=\"fallback\"",
    ),
  )
  assert_true(rendered.html.contains("<code class=\"language-plantuml\">"))
}

///|
test "unsupported and differently cased fences remain ordinary cmark code" {
  let unknown = render_markdown(
    (
      #|```graph
      #|a -> b
      #|```
    ),
  )
  assert_true(unknown.html.contains("<pre><code class=\"language-graph\">"))
  assert_false(unknown.html.contains("moonbit-viewer-markdown-diagram"))
  assert_true(unknown.has_code_block)

  let differently_cased_uml = render_markdown(
    (
      #|```PlantUML
      #|Alice -> Bob
      #|```
    ),
    render_uml_svg=_ => Some("<svg/>"),
  )
  assert_true(
    differently_cased_uml.html.contains(
      "<pre><code class=\"language-PlantUML\">",
    ),
  )
  assert_false(
    differently_cased_uml.html.contains("moonbit-viewer-markdown-diagram"),
  )
  assert_true(differently_cased_uml.has_code_block)

  let differently_cased = render_markdown(
    (
      #|```Diago
      #|a -> b
      #|```
    ),
  )
  assert_true(
    differently_cased.html.contains("<pre><code class=\"language-Diago\">"),
  )
  assert_false(
    differently_cased.html.contains("moonbit-viewer-markdown-diagram"),
  )
  assert_true(differently_cased.has_code_block)
}

///|
test "active diago language does not turn unlabelled or indented code into diagrams" {
  let unlabelled = render_markdown(
    (
      #|```
      #|a -> b
      #|```
    ),
    language_id="diago",
    code_block_renderer=render_tokenized_code_block,
  )
  assert_true(unlabelled.html.contains("monaco-tokenized-source"))
  assert_false(unlabelled.html.contains("moonbit-viewer-markdown-diagram"))
  assert_true(unlabelled.has_code_block)

  let indented = render_markdown(
    "    a -> b",
    language_id="diago",
    code_block_renderer=render_tokenized_code_block,
  )
  assert_true(indented.html.contains("monaco-tokenized-source"))
  assert_false(indented.html.contains("moonbit-viewer-markdown-diagram"))
  assert_true(indented.has_code_block)
}
