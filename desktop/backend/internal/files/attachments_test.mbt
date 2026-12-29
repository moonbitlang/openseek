///|
async fn attachment_test_workspace(session : String) -> @pathx.Absolute {
  let root = @pathx.Path(
    @fs.realpath(@fs.tmpdir(prefix="openseek-attachments-")),
  ).resolve()
  @work_dir.authorize_host_workspace(session, root.to_string())
  root
}

///|
async test "workspace files of any format or size become references without creating an upload" {
  let session = "attachment-inside"
  let root = attachment_test_workspace(session)
  defer @fs.remove(root.to_string(), recursive=true)
  defer @async.protect_from_cancel(() => {
    @work_dir.revoke_host_workspace(session)
  })
  for
    entry in [
      ("report.pdf", b"%PDF-1.7\noriginal document"),
      ("notes.md", b"# Design\n\nUnified file links."),
      ("empty.txt", b""),
      ("diagram.png", b"\x89PNG\r\n\x1a\npixels"),
    ] {
    let (name, bytes) = entry
    let source = root.join(name)
    @fs.write_binary(source.to_string(), bytes)
    let payload : @protocol.PrepareAttachmentPayload = {
      session,
      workspace: root.resource_path(),
      source: AttachmentPath(source.resource_path()),
    }
    assert_eq(
      @files.prepare_attachment(payload),
      WorkspaceAttachment(path=name),
    )
    assert_eq(@files.import_attachment(payload), ImportedAttachment(path=name))
    assert_eq(@fs.read_binary(source.to_string()), bytes)
  }
  assert_false(@fs.exists(root.join(".openseek").to_string()))
}

///|
async test "external imports require preparation and preserve original bytes and names" {
  let session = "attachment-outside"
  let root = attachment_test_workspace(session)
  let outside = @fs.tmpdir(prefix="openseek-attachment-original-")
  defer @fs.remove(root.to_string(), recursive=true)
  defer @fs.remove(outside, recursive=true)
  defer @async.protect_from_cancel(() => {
    @work_dir.revoke_host_workspace(session)
  })
  let original = "\{outside}/下载-5-1.pdf"
  let bytes = b"%PDF-1.7\noriginal bytes"
  @fs.write_binary(original, bytes)
  let payload : @protocol.PrepareAttachmentPayload = {
    session,
    workspace: root.resource_path(),
    source: AttachmentPath(original),
  }
  assert_eq(
    @files.prepare_attachment(payload),
    AttachmentUploadRequired(name="下载-5-1.pdf"),
  )
  assert_false(@fs.exists(root.join(".openseek").to_string()))
  guard @files.import_attachment(payload) is ImportedAttachment(path=first) else {
    fail("expected first import to succeed")
  }
  guard @files.import_attachment(payload) is ImportedAttachment(path=second) else {
    fail("expected second import to succeed")
  }
  assert_true(first != second)
  assert_true(first.has_suffix("/下载-5-1.pdf"))
  for imported in [first, second] {
    let file = root.join((imported : @pathx.Relative))
    assert_eq(@fs.read_binary(file.to_string()), bytes)
    assert_eq(@fs.readdir(file.to_path().dirname().to_string()), [
      "下载-5-1.pdf",
    ])
  }
  assert_eq(@fs.read_binary(original), bytes)
}

///|
async test "browser attachment bytes of any format import one original file and reject traversal" {
  let session = "attachment-browser"
  let root = attachment_test_workspace(session)
  defer @fs.remove(root.to_string(), recursive=true)
  defer @async.protect_from_cancel(() => {
    @work_dir.revoke_host_workspace(session)
  })
  let bytes = b"raw attachment bytes"
  for
    name in [
      "README.md", "guide.markdown", "two-colors.png", "Report.DOCX", "table.xlsx",
      "slides.PPTX", "archive.tar.gz", "Makefile",
    ] {
    let payload : @protocol.PrepareAttachmentPayload = {
      session,
      workspace: root.resource_path(),
      source: AttachmentBytes(name~, data_base64=@base64.encode(bytes)),
    }
    assert_eq(
      @files.prepare_attachment(payload),
      AttachmentUploadRequired(name~),
    )
    guard @files.import_attachment(payload) is ImportedAttachment(path~) else {
      fail("expected browser attachment import to succeed")
    }
    assert_eq(
      @fs.read_binary(root.join((path : @pathx.Relative)).to_string()),
      bytes,
    )
  }
  assert_eq(
    @files.import_attachment({
      session,
      workspace: root.resource_path(),
      source: AttachmentBytes(
        name="../outside.pdf",
        data_base64=@base64.encode(bytes),
      ),
    }),
    ImportAttachmentRefused(InvalidFileName),
  )
}

///|
async test "attachment imports reject escaping directory links before writing" {
  let session = "attachment-link"
  let root = attachment_test_workspace(session)
  let outside = @fs.tmpdir(prefix="openseek-attachment-link-")
  defer @fs.remove(root.to_string(), recursive=true)
  defer @fs.remove(outside, recursive=true)
  defer @async.protect_from_cancel(() => {
    @work_dir.revoke_host_workspace(session)
  })
  @fs.symlink(target=outside, root.join(".openseek").to_string())
  assert_eq(
    @files.import_attachment({
      session,
      workspace: root.resource_path(),
      source: AttachmentBytes(
        name="report.pdf",
        data_base64=@base64.encode(b"%PDF-original"),
      ),
    }),
    ImportAttachmentRefused(WorkspacePathEscapes),
  )
  assert_true(@fs.readdir(outside).is_empty())
}

///|
async test "attachment preparation rejects unavailable workspace empty and oversized files" {
  let session = "attachment-limits"
  let root = attachment_test_workspace(session)
  defer @fs.remove(root.to_string(), recursive=true)
  defer @async.protect_from_cancel(() => {
    @work_dir.revoke_host_workspace(session)
  })
  assert_eq(
    @files.prepare_attachment({
      session: "attachment-unbound",
      workspace: root.resource_path(),
      source: AttachmentBytes(name="report.pdf", data_base64="JVBERg=="),
    }),
    AttachmentRefused(WorkspaceUnavailable),
  )
  assert_eq(
    @files.prepare_attachment({
      session,
      workspace: root.resource_path(),
      source: AttachmentBytes(
        name="report.pdf",
        data_base64=@base64.encode(b""),
      ),
    }),
    AttachmentRefused(EmptyFile),
  )
  assert_eq(
    @files.prepare_attachment({
      session,
      workspace: root.resource_path(),
      source: AttachmentBytes(
        name="report.pdf",
        data_base64=@base64.encode(
          Bytes::make(@files.MaxOfficeFileBytes + 1, b'0'),
        ),
      ),
    }),
    AttachmentRefused(FileTooLarge),
  )
  assert_eq(
    @files.prepare_attachment({
      session,
      workspace: root.resource_path(),
      source: AttachmentPath(root.join("missing.pdf").resource_path()),
    }),
    AttachmentRefused(NotFound),
  )
  assert_false(@fs.exists(root.join(".openseek").to_string()))
}

///|
async test "imported originals reach a newly bound worktree and remain available on retry" {
  let session = "attachment-worktree"
  let source = attachment_test_workspace(session)
  let checkout = @pathx.Path(
    @fs.realpath(@fs.tmpdir(prefix="openseek-attachment-worktree-")),
  ).resolve()
  defer @fs.remove(source.to_string(), recursive=true)
  defer @fs.remove(checkout.to_string(), recursive=true)
  defer @async.protect_from_cancel(() => {
    @work_dir.revoke_host_workspace(session)
  })
  let bytes = b"# Worktree markdown original\n"
  guard @files.import_attachment({
      session,
      workspace: source.resource_path(),
      source: AttachmentBytes(
        name="notes.md",
        data_base64=@base64.encode(bytes),
      ),
    })
    is ImportedAttachment(path=imported_path) else {
    fail("expected worktree attachment import to succeed")
  }
  @work_dir.authorize_host_workspace(session, checkout.to_string())
  let payload : @protocol.StageAttachmentsPayload = {
    session,
    workspace: checkout.resource_path(),
    source_root: source.resource_path(),
    paths: [imported_path],
  }
  ignore(@files.stage_attachments(payload))
  let target = checkout.join((imported_path : @pathx.Relative))
  assert_eq(@fs.read_binary(target.to_string()), bytes)
  assert_eq(@fs.readdir(target.to_path().dirname().to_string()), ["notes.md"])
  assert_eq(
    @fs.read_binary(source.join((imported_path : @pathx.Relative)).to_string()),
    bytes,
  )
  // A user's later edit is retained when the same pending message is retried.
  @fs.write_binary(target.to_string(), b"# User edit\n")
  ignore(@files.stage_attachments(payload))
  assert_eq(@fs.read_binary(target.to_string()), b"# User edit\n")
}

///|
async test "attachment staging rejects non-imported paths and escaping source links" {
  let session = "attachment-stage-link"
  let root = attachment_test_workspace(session)
  let source = @pathx.Path(
    @fs.realpath(@fs.tmpdir(prefix="openseek-attachment-stage-source-")),
  ).resolve()
  let outside = @fs.tmpdir(prefix="openseek-attachment-stage-link-")
  defer @fs.remove(root.to_string(), recursive=true)
  defer @fs.remove(source.to_string(), recursive=true)
  defer @fs.remove(outside, recursive=true)
  defer @async.protect_from_cancel(() => {
    @work_dir.revoke_host_workspace(session)
  })
  @fs.mkdir(source.join(".openseek/attachments/id").to_string(), recursive=true)
  @fs.write_binary("\{outside}/report.pdf", b"%PDF-outside")
  @fs.symlink(
    target="\{outside}/report.pdf",
    source.join(".openseek/attachments/id/report.pdf").to_string(),
  )
  for
    path in [
      "report.pdf", ".openseek/attachments/../report.pdf", ".openseek/attachments/id/report.pdf",
    ] {
    let rejected = try {
      ignore(
        @files.stage_attachments({
          session,
          workspace: root.resource_path(),
          source_root: source.resource_path(),
          paths: [path],
        }),
      )
      false
    } catch {
      _ => true
    }
    assert_true(rejected)
  }
  assert_false(@fs.exists(root.join(".openseek").to_string()))
}

///|
async test "prepare_attachment forwards explicit workspaces registry authorization" {
  let home = @pathx.Path(
    @fs.realpath(@fs.tmpdir(prefix="openseek-attachment-home-")),
  )
  let root = @pathx.Path(
    @fs.realpath(@fs.tmpdir(prefix="openseek-attachment-ws-")),
  ).resolve()
  defer @fs.remove(home.to_string(), recursive=true)
  defer @fs.remove(root.to_string(), recursive=true)
  let workspaces = @workspaces.Registry(home~, documents_dir=home)
  ignore(workspaces.add(root.to_string(), _ => ()))
  let source = root.join("deck.pptx")
  @fs.write_binary(source.to_string(), b"PK\x03\x04pptx")
  let payload : @protocol.PrepareAttachmentPayload = {
    session: "attachment-registry-session",
    workspace: root.resource_path(),
    source: AttachmentPath(source.resource_path()),
  }
  assert_eq(
    @files.prepare_attachment(payload, workspaces~),
    WorkspaceAttachment(path="deck.pptx"),
  )
}
