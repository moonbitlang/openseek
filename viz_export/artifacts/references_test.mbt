///|
test "inline references preserve viewer keys and exclude files outside the session" {
  let events =
    // language = jsonl
    #|{"sequence":1,"ts":1,"item":{"kind":"user","payload":{"content":"~~~openseek-file artifact\nartifact/user.html\n~~~"}}}
    #|{"sequence":2,"ts":2,"item":{"kind":"assistant","payload":{"content":"~~~openseek-file artifact\nreports/chart.html\n~~~\n~~~openseek-file artifact\n./artifact/chart.html\n~~~\n~~~openseek-file\nartifact/report.csv\n~~~","tool_calls":[]}}}
    #|{"sequence":3,"ts":3,"item":{"kind":"terminal","payload":{"kind":"finished","message":"~~~openseek-file artifact\n./artifact/chart.html\n~~~\n~~~openseek-file artifact\nscratch/artifact/sub/a.svg\n~~~"}}}
  let refs = @artifacts.inline_references(events, limit=10)
  assert_eq(refs, [
    ("./artifact/chart.html", SessionArtifact("chart.html")),
    ("scratch/artifact/sub/a.svg", LegacyScratchArtifact("sub/a.svg")),
  ])
  assert_eq(@artifacts.inline_references(events, limit=1), [refs[0]])
}

///|
test "inline references exclude openseek-file view excerpts from artifact bundling" {
  let events =
    // language = jsonl
    #|{"sequence":1,"ts":1,"item":{"kind":"assistant","payload":{"content":"```openseek-file view\npath: artifact/report.docx\nstart: heading: Summary\n```\n```openseek-file view\npath: artifact/chart.html\nstart: L1-L5\n```","tool_calls":[]}}}
    #|{"sequence":2,"ts":2,"item":{"kind":"terminal","payload":{"kind":"finished","message":"```openseek-file view\npath: artifact/sales.xlsx\nstart: Sheet1!A1:B2\n```"}}}
  assert_eq(@artifacts.inline_references(events, limit=10), [])
}
