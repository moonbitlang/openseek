///|
/// Preserve the bounded normalized fetch result for programs. Optional fields
/// are omitted, never replaced with empty-string sentinels.
fn FetchOutcome::to_data(self : FetchOutcome) -> Json {
  let fields : Map[String, Json] = {
    "url": Json(self.url),
    "content": Json(self.content),
    "truncated": Json(self.truncated),
  }
  if self.title is Some(value) {
    fields["title"] = Json(value)
  }
  Json::object(fields)
}

///|
test "structured fetch preserves optional title and truncation" {
  let without_title : FetchOutcome = {
    url: "https://example.com/doc",
    title: None,
    content: "# Doc\n\nBody",
    truncated: true,
  }
  json_inspect(without_title.to_data(), content={
    "url": "https://example.com/doc",
    "content": "# Doc\n\nBody",
    "truncated": true,
  })
  let with_title : FetchOutcome = {
    url: "https://example.com/doc",
    title: Some("Doc Title"),
    content: "# Doc",
    truncated: false,
  }
  json_inspect(with_title.to_data(), content={
    "url": "https://example.com/doc",
    "content": "# Doc",
    "truncated": false,
    "title": "Doc Title",
  })
}
