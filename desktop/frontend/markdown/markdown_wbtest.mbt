// Structural tests for the markdown renderer. Rabbita's Html is opaque, so
// the tests assert on the number of block-level nodes a document produces and
// on the pure text helpers.

///|
test "workspace file fences become cards only after the fence closes" {
  inspect(
    markdown_nodes(
      "intro\n\n```openseek-file\nreports/matrix.xlsx\n```\n\noutro",
    ).length(),
    content="3",
  )
  inspect(
    markdown_nodes("```openseek-file\nreports/matrix.xlsx").length(),
    content="1",
  )
  // Invalid references stay ordinary code so a model cannot make the
  // renderer hide a path that does not satisfy the portable-reference rules.
  inspect(
    markdown_nodes("```openseek-file\n../matrix.xlsx\n```").length(),
    content="1",
  )
}

///|
fn first_paragraph(block : @cmark.Block) -> @cmark.BlockParagraph? {
  match block {
    Paragraph(node) => Some(node.v)
    Blocks(node) => {
      for child in node.v.iter() {
        if first_paragraph(child) is Some(para) {
          return Some(para)
        }
      }
      None
    }
    _ => None
  }
}

///|
test "plain text flattens inline trees" {
  let doc = @cmark.Doc::from_string("some **bold** and `code`", strict=false)
  guard first_paragraph(doc.block) is Some(para) else {
    fail("expected a paragraph")
  }
  inspect(plain_text(para.inline), content="some bold and code")
}

///|
test "file-path shapes are recognized" {
  // Slash-bearing relative and absolute paths.
  assert_true(is_file_path("frontend/view.mbt"))
  assert_true(is_file_path("/Users/me/Documents/OpenSeek/s1/main.mbt"))
  assert_true(is_file_path("./src/lib.rs"))
  // Bare filenames with a known extension.
  assert_true(is_file_path("README.md"))
  assert_true(is_file_path("moon.pkg"))
  assert_true(is_file_path("config.json"))
  // Position suffixes do not become part of the extension. The raw link is
  // still preserved for the host's exact-file-first existence check.
  assert_true(
    is_file_path(
      "/Users/me/Documents/OpenSeek/desktop/frontend/update.mbt:2738",
    ),
  )
  assert_true(is_file_path("frontend/update.mbt:12345"))
  assert_true(is_file_path("frontend/update.mbt:2738:17"))
  assert_true(is_file_path("frontend/update.mbt#L2738"))
  // Stray surrounding whitespace in a destination is tolerated.
  assert_true(is_file_path(" view.mbt "))
}

///|
test "bare filenames and slash paths alike are clickable" {
  // Exactly the tokens from a real transcript: bare `.mbt` names and
  // slash-bearing paths both qualify; a directory and a bare word do not.
  assert_true(is_file_path("array_nonjs.mbt"))
  assert_true(is_file_path("core/builtin/array_nonjs_test.mbt"))
  assert_true(is_file_path("core/builtin/arraycore_nonjs.mbt"))
  assert_true(is_file_path("array.mbt"))
  assert_true(is_file_path("view.mbt"))
  assert_true(is_file_path("array_test.mbt"))
  assert_false(is_file_path("core"))
  assert_false(is_file_path("core/array/"))
  assert_false(is_file_path("_nonjs"))
}

///|
test "slash paths accept any extension; bare names need a known one" {
  // A `/` makes it a path: any plausible extension lights up, even ones the
  // bare-name allowlist omits.
  assert_true(is_file_path("~/Documents/openseek-deck/dist/openseek.pptx"))
  assert_true(is_file_path("pages/*.page.toml"))
  assert_true(is_file_path("build/out/report.xyz"))
  // A bare name still needs a recognized type.
  assert_true(is_file_path("slides.pptx"))
  assert_true(is_file_path("diagram.png"))
  assert_false(is_file_path("report.xyz"))
  // A trailing slash is a directory.
  assert_false(is_file_path("~/Documents/openseek-deck/"))
}

///|
test "non-paths are left alone" {
  // Identifiers and prose, not files.
  assert_false(is_file_path("OpenFile"))
  assert_false(is_file_path("self.value"))
  assert_false(is_file_path("a.b"))
  assert_false(is_file_path("moon check --target js"))
  assert_false(is_file_path(""))
  // URLs and fragments stay as ordinary links/text.
  assert_false(is_file_path("https://example.com/readme.md"))
  assert_false(is_file_path("mailto:me@example.com"))
  assert_false(is_file_path("#section"))
  // Dotfiles have an empty stem, so they are not treated as an extension.
  assert_false(is_file_path(".gitignore"))
}

///|
test "only a completed explicitly marked file invokes the interactive renderer" {
  let rendered : Array[String] = []
  let render = (file : @workspace_file_ref.WorkspaceFileRef) => {
    rendered.push(file.path)
    @html.nothing
  }
  for
    (info, closed, deferred) in [
      ("openseek-file", true, false),
      ("openseek-file artifact", false, false),
      ("openseek-file artifact", true, true),
    ] {
    let closing = if closed { "\n```" } else { "" }
    ignore(
      markdown_nodes(
        "```\{info}\nscratch/artifact/page.html\{closing}",
        artifact_view=render,
        defer_artifacts=deferred,
      ),
    )
  }
  assert_true(rendered.is_empty())
  ignore(
    markdown_nodes(
      "```openseek-file artifact\nscratch/artifact/page.html\n```",
      artifact_view=render,
    ),
  )
  assert_eq(rendered, ["scratch/artifact/page.html"])
}

///|
test "only a closed valid openseek-file view invokes the excerpt renderer and respects deferral" {
  let rendered : Array[String] = []
  let render = (excerpt : @workspace_file_ref.FileExcerptRef) => {
    rendered.push(excerpt.file.path)
    @html.nothing
  }
  for
    (source, deferred) in [
      (
        "```openseek-file view\npath: artifact/proposal.docx\nstart: p[2]", false,
      ),
      (
        "```openseek-file view\npath: artifact/proposal.docx\nstart: p[2]\n```",
        true,
      ),
      ("```openseek-file view\npath: ../escape.docx\n```", false),
    ] {
    ignore(markdown_nodes(source, excerpt_view=render, defer_excerpts=deferred))
  }
  assert_true(rendered.is_empty())
  ignore(
    markdown_nodes(
      "```openseek-file view\npath: artifact/proposal.docx\nstart: p[2]\n```",
      excerpt_view=render,
    ),
  )
  assert_eq(rendered, ["artifact/proposal.docx"])
}
