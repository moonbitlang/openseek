///|
async test "semantic selections materialize as bounded JSONL below the checkout" {
  let dir = @fs.tmpdir(prefix="openseek-semantic-selection-")
  defer @fs.remove(dir, recursive=true)
  let root = @pathx.Path(@fs.realpath(dir))
    .to_absolute()
    .unwrap()
    .to_uri_path()
    .unwrap()
  let reply = materialize_semantic_selection({
    root,
    artifact_id: "semantic-search-8-3",
    patterns: ["inspect($(x:arg))"],
    include_glob: "src/**",
    exclude_glob: "generated/**",
    matches: [
      {
        rule_id: "inspect",
        description: Some("inspection"),
        file: "src/main.mbt",
        start_line: 4,
        start_column: 1,
        end_line: 4,
        end_column: 12,
        matched_source: "inspect(value)",
      },
    ],
  })
  assert_eq(
    reply.path,
    ".openseek/agent-context/semantic-search/semantic-search-8-3.jsonl",
  )
  assert_eq(reply.match_count, 1)
  assert_eq(reply.file_count, 1)
  let written = @fs.read_text(@pathx.Path(dir).join(reply.path).to_string())
  assert_true(written.contains("\"kind\":\"semantic-search-selection\""))
  assert_true(written.contains("inspect(value)"))
}

///|
async test "semantic selection accepts an existing artifact directory" {
  let dir = @fs.tmpdir(prefix="openseek-semantic-selection-existing-")
  defer @fs.remove(dir, recursive=true)
  let root = @pathx.Path(@fs.realpath(dir))
    .to_absolute()
    .unwrap()
    .to_uri_path()
    .unwrap()
  let artifact_dir = @pathx.Path(dir).join(
    ".openseek/agent-context/semantic-search",
  )
  @fs.mkdir(artifact_dir.to_string(), recursive=true)
  @fs.write_text(
    artifact_dir.join("previous.jsonl").to_string(),
    "old snapshot\n",
    create_mode=CreateNew,
  )
  let reply = materialize_semantic_selection({
    root,
    artifact_id: "semantic-search-existing",
    patterns: ["inspect($(x:arg))"],
    include_glob: "",
    exclude_glob: "",
    matches: [],
  })
  assert_true(reply.path.contains("semantic-search-existing"))
  assert_true(@fs.exists(@pathx.Path(dir).join(reply.path).to_string()))
  assert_eq(
    @fs.read_text(artifact_dir.join("previous.jsonl").to_string()),
    "old snapshot\n",
  )
}

///|
async test "semantic selection materialization rejects path-shaped ids" {
  let dir = @fs.tmpdir(prefix="openseek-semantic-selection-invalid-")
  defer @fs.remove(dir, recursive=true)
  let root = @pathx.Path(@fs.realpath(dir))
    .to_absolute()
    .unwrap()
    .to_uri_path()
    .unwrap()
  let mut rejected = false
  ignore(
    materialize_semantic_selection({
      root,
      artifact_id: "../escape",
      patterns: [],
      include_glob: "",
      exclude_glob: "",
      matches: [],
    }),
  ) catch {
    InvalidRequest(_) => rejected = true
    error => raise error
  }
  assert_true(rejected)
}

///|
async test "semantic selection materialization never replaces an old snapshot" {
  let dir = @fs.tmpdir(prefix="openseek-semantic-selection-retry-")
  defer @fs.remove(dir, recursive=true)
  let root = @pathx.Path(@fs.realpath(dir))
    .to_absolute()
    .unwrap()
    .to_uri_path()
    .unwrap()
  let payload : @protocol.MaterializeSemanticSelectionPayload = {
    root,
    artifact_id: "semantic-search-1-1",
    patterns: ["inspect($(x:arg))"],
    include_glob: "",
    exclude_glob: "",
    matches: [
      {
        rule_id: "inspect",
        description: Some("first"),
        file: "src/first.mbt",
        start_line: 1,
        start_column: 1,
        end_line: 1,
        end_column: 12,
        matched_source: "inspect(first)",
      },
    ],
  }
  let first = materialize_semantic_selection(payload)
  let first_path = @pathx.Path(dir).join(first.path).to_string()
  let first_content = @fs.read_text(first_path)
  let second = materialize_semantic_selection({
    ..payload,
    matches: [
      {
        ..payload.matches[0],
        description: Some("second"),
        matched_source: "inspect(second)",
      },
    ],
  })
  assert_true(second.path != first.path)
  assert_eq(@fs.read_text(first_path), first_content)
  let second_path = @pathx.Path(dir).join(second.path).to_string()
  assert_true(@fs.read_text(second_path).contains("inspect(second)"))
}

///|
async test "PDF reads preserve bytes and use the document limit with or without an extension" {
  let dir = @fs.tmpdir(prefix="openseek-read-pdf-")
  defer @fs.remove(dir, recursive=true)
  let bytes = @utf8.encode("%PDF-1.7\n" + "x".repeat(MaxEditorFileBytes + 1))
  for name in ["report.PDF", "report-without-extension"] {
    let file = "\{dir}/\{name}"
    @fs.write_binary(file, bytes, create_mode=CreateOrTruncate)
    let absolute = @pathx.Path(@fs.realpath(file))
      .to_absolute()
      .unwrap()
      .to_uri_path()
      .unwrap()
    match read_file({ max_bytes: None, path: absolute, root: None, }) {
      BinaryContent(data_base64~, media_type~, sig~) => {
        assert_eq(media_type, "application/pdf")
        assert_eq(@base64.decode(data_base64), bytes)
        assert_true(!sig.is_empty())
      }
      _ => fail("PDF reads must retain the original binary payload")
    }
    @fs.write_text(
      file,
      "%PDF-1.7\n" + "x".repeat(MaxOfficeFileBytes),
      create_mode=TruncateExisting,
    )
    assert_eq(
      read_file({ max_bytes: None, path: absolute, root: None, }),
      Oversized,
    )
  }
}

///|
async test "binary file reads expose only recognized raster signatures" {
  let dir = "_build/host-read-file-image-test"
  if @fs.exists(dir) {
    @fs.remove(dir, recursive=true)
  }
  @fs.mkdir(dir, recursive=true)
  let image = "\{dir}/image.png"
  @fs.write_binary(
    image,
    b"\x89PNG\r\n\x1a\nsmall",
    create_mode=CreateOrTruncate,
  )
  let absolute = @pathx.Path(@fs.realpath(image))
    .to_absolute()
    .unwrap()
    .to_uri_path()
    .unwrap()
  assert_true(
    read_file({ max_bytes: None, path: absolute, root: None, })
    is BinaryContent(
      data_base64="iVBORw0KGgpzbWFsbA==",
      media_type="image/png",
      sig=_,
    ),
  )
  let root = @pathx.Path(@fs.realpath(dir))
    .to_absolute()
    .unwrap()
    .to_uri_path()
    .unwrap()
  assert_true(
    read_file({ max_bytes: None, path: "image.png", root: Some(root), })
    is BinaryContent(
      data_base64="iVBORw0KGgpzbWFsbA==",
      media_type="image/png",
      sig=_,
    ),
  )
  let disguised = "\{dir}/not-an-image.png"
  @fs.write_binary(disguised, b"\xffnot an image", create_mode=CreateOrTruncate)
  let disguised_absolute = @pathx.Path(@fs.realpath(disguised))
    .to_absolute()
    .unwrap()
    .to_uri_path()
    .unwrap()
  assert_eq(
    read_file({ max_bytes: None, path: disguised_absolute, root: None, }),
    Binary,
  )
  @fs.remove(dir, recursive=true)
}

///|
async test "Office file reads return original package bytes and media type" {
  let dir = "_build/host-read-file-office-test"
  if @fs.exists(dir) {
    @fs.remove(dir, recursive=true)
  }
  @fs.mkdir(dir, recursive=true)
  let xlsx = "\{dir}/example.xlsx"
  let package_bytes = b"PK\x03\x04office fixture"
  @fs.write_binary(xlsx, package_bytes, create_mode=CreateOrTruncate)
  let absolute = @pathx.Path(@fs.realpath(xlsx))
    .to_absolute()
    .unwrap()
    .to_uri_path()
    .unwrap()
  match read_file({ max_bytes: None, path: absolute, root: None, }) {
    BinaryContent(data_base64~, media_type~, sig~) => {
      assert_eq(
        media_type, "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
      )
      assert_eq(data_base64, @base64.encode(package_bytes))
      assert_true(!sig.is_empty())
    }
    _ => fail("an .xlsx read must preserve its original package bytes")
  }
  @fs.remove(dir, recursive=true)
}

///|
#cfg(not(platform="windows"))
async test "read_utf8_capped rejects escaping symlinks and enforces exact read limits" {
  let outer = @fs.tmpdir(prefix="openseek-read-capped-")
  defer @fs.remove(outer, recursive=true)
  let secret = "\{outer}/secret.txt"
  @fs.write_text(secret, "top-secret", create_mode=CreateOrTruncate)
  let workspace = "\{outer}/workspace"
  @fs.mkdir(workspace, recursive=true)
  @fs.symlink(target=secret, "\{workspace}/escape.html")
  @fs.write_text(
    "\{workspace}/ok.html",
    "<h1>ok</h1>",
    create_mode=CreateOrTruncate,
  )
  @fs.write_binary(
    "\{workspace}/bin.html",
    b"\xff\xfe\x00bad",
    create_mode=CreateOrTruncate,
  )
  let root = @pathx.Path(workspace).resolve().resource_path()
  assert_eq(read_utf8_capped(root, "escape.html", 1024), (None, 0L))
  assert_eq(read_utf8_capped(root, "ok.html", 11), (Some("<h1>ok</h1>"), 11L))
  assert_eq(read_utf8_capped(root, "ok.html", 10), (None, 0L))
  assert_eq(read_utf8_capped(root, "bin.html", 1024), (None, 6L))
}
