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
  restoring~ : Bool,
) -> Bytes? raise {
  let edits : Array[Json] = []
  if previous is Some(bytes) {
    let lines = @utf8.decode(bytes).split("\n")
    guard lines.next() is Some(first) else { fail("Missing PDF edit header") }
    let header : @pdf_edits.Header = @json.from_json(@json.parse(first))
    guard header.pdf == pdf else { fail("Mismatched PDF edit record") }
    if header.sha256 == before {
      for line in lines {
        if !line.is_empty() {
          let row = @json.parse(line)
          let _ : @protocol.PdfTextChange = @json.from_json(row)
          edits.push(row)
        }
      }
      guard edits.length() == header.count else {
        fail("Incomplete PDF edit record")
      }
    }
  }
  // A source patch covers only the current delta. Only a history restore
  // reversing the exact last pending revision can cancel that entry.
  if restoring &&
    edits.last()
    is Some({ "before_sha256": String(from), "after_sha256": String(to), .. }) &&
    from == after &&
    to == before {
    ignore(edits.pop())
  } else if !synced && change.original != change.updated {
    let row = ToJson::to_json(change)
    guard row is Object(fields) else { fail("Invalid PDF text change") }
    fields["before_sha256"] = Json(before)
    fields["after_sha256"] = Json(after)
    edits.push(row)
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
    out <+ "\{edit.stringify()}\n"
  }
  Some(@utf8.encode(out.to_string()))
}

///|
test "a later source sync preserves earlier pending edits in order" {
  let a : @protocol.PdfTextChange = {
    page: 1,
    block_id: "a",
    original: "A",
    updated: "B",
    typst_sources: ["deck.typ"],
  }
  let b = { ..a, original: "B", updated: "C", }
  let mut previous = None
  fn apply(
    change : @protocol.PdfTextChange,
    synced : Bool,
    before : String,
    after : String,
    restoring : Bool,
  ) -> Array[@protocol.PdfTextChange] raise {
    previous = update_record(
      "deck.pdf",
      previous,
      before~,
      after~,
      restoring~,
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
  assert_eq(apply(a, true, "v0", "v1", false), [])
  assert_true(previous is None)
  assert_eq(apply(a, false, "v0", "v1", false), [a])
  assert_eq(apply(b, true, "v1", "v2", false), [a])
  let c = { ..a, original: "C", updated: "D", }
  let inverse = { ..c, original: "D", updated: "C", }
  assert_eq(apply(c, false, "v2", "v3", false), [a, c])
  assert_eq(apply(inverse, false, "v3", "v2", true), [a])
  assert_eq(apply(c, false, "v2", "v3", true), [a, c])
  assert_eq(apply(inverse, false, "v3", "v2", false), [a, c, inverse])
  assert_eq(apply(c, false, "v2", "different", true), [a, c, inverse, c])
  assert_eq(apply(a, false, "other", "v4", false), [a])
}
