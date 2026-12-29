///|
/// Update the pending edits for this exact PDF revision. An empty header
/// retires the last edit without needing a separate delete operation.
pub fn update_record(
  pdf : String,
  previous : Bytes?,
  before~ : String,
  after~ : String,
  change~ : @protocol.PdfTextChange,
  synced~ : Bool,
) -> Bytes? raise {
  let edits : Array[@protocol.PdfTextChange] = []
  if previous is Some(bytes) {
    let lines = @utf8.decode(bytes).split("\n")
    guard lines.next() is Some(first) else { fail("Missing PDF edit header") }
    let header : @pdf_edits.Header = @json.from_json(@json.parse(first))
    guard header.pdf == pdf else { fail("Mismatched PDF edit record") }
    if header.sha256 == before {
      for line in lines {
        if !line.is_empty() {
          edits.push(@json.from_json(@json.parse(line)))
        }
      }
      guard edits.length() == header.count else {
        fail("Incomplete PDF edit record")
      }
    }
  }
  let mut edit = change
  for i = edits.length() - 1; i >= 0; i = i - 1 {
    let prior = edits[i]
    if prior.page == edit.page &&
      prior.block_id == edit.block_id &&
      prior.updated == edit.original {
      ignore(edits.remove(i))
      edit = {
        ..edit,
        original: prior.original,
        typst_sources: if edit.typst_sources.is_empty() {
          prior.typst_sources
        } else {
          edit.typst_sources
        },
      }
      break
    }
  }
  if !synced && edit.original != edit.updated {
    edits.push(edit)
  }
  if edits.is_empty() && previous is None {
    return None
  }
  let header : @pdf_edits.Header = {
    pdf,
    sha256: after,
    count: edits.length(),
  }
  let out = StringBuilder()
  out <+ "\{ToJson::to_json(header).stringify()}\n"
  for edit in edits {
    out <+ "\{ToJson::to_json(edit).stringify()}\n"
  }
  Some(@utf8.encode(out.to_string()))
}

///|
test "pending changes compose by block, undo, and retire independently on source sync" {
  let a : @protocol.PdfTextChange = {
    page: 1,
    block_id: "a",
    original: "A",
    updated: "B",
    typst_sources: ["deck.typ"],
  }
  let b = { ..a, block_id: "b", }
  let mut previous = None
  fn apply(
    change : @protocol.PdfTextChange,
    synced : Bool,
    before : String,
  ) -> Array[@protocol.PdfTextChange] raise {
    previous = update_record(
      "deck.pdf",
      previous,
      before~,
      after="v",
      change~,
      synced~,
    )
    guard previous is Some(data) else { return [] }
    let lines = @utf8.decode(data).split("\n")
    ignore(lines.next())
    let changes = []
    for line in lines {
      if !line.is_empty() {
        changes.push(@json.from_json(@json.parse(line)))
      }
    }
    changes
  }
  assert_eq(apply(a, true, "v"), [])
  assert_true(previous is None)
  assert_eq(apply(a, false, "v"), [a])
  assert_eq(apply(b, false, "v"), [a, b])
  let c = { ..a, original: "B", updated: "C\nD", typst_sources: [], }
  assert_eq(apply(c, false, "v"), [b, { ..a, updated: c.updated, }])
  assert_eq(apply({ ..c, original: c.updated, updated: "B", }, false, "v"), [
    b, a,
  ])
  assert_eq(apply(c, true, "v"), [b])
  assert_eq(apply({ ..b, original: "B", updated: "A", }, false, "v"), [])
  assert_eq(apply(b, false, "v"), [b])
  assert_eq(apply(a, false, "other"), [a])
}
