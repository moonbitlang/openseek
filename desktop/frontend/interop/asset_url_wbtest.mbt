///|
test "resolve_asset_url_with_base applies safe same-origin release prefixes only" {
  let default_url = "/assets/vendor/pdfjs/build/pdf.js"
  assert_eq(resolve_asset_url_with_base(default_url, ""), default_url)
  assert_eq(
    resolve_asset_url_with_base(default_url, "/console/releases/2026.01.01"),
    "/console/releases/2026.01.01/assets/vendor/pdfjs/build/pdf.js",
  )
  assert_eq(
    resolve_asset_url_with_base(default_url, "/console/releases/2026.01.01/"),
    "/console/releases/2026.01.01/assets/vendor/pdfjs/build/pdf.js",
  )
  // Reject cross-origin, protocol-relative, traversal, query/hash, backslash, and whitespace/control bases.
  for
    bad_base in [
      "https://evil.example/console", "//evil.example/console", "/console/../evil",
      "/console?x=1", "/console#frag", "relative/path", "/", "///", "/console\\evil",
      "/console /evil", "/console\t/evil", "/console\n/evil", "/console\r/evil",
    ] {
    assert_eq(resolve_asset_url_with_base(default_url, bad_base), default_url)
  }
  // Custom non-/assets/ URLs pass through untouched.
  assert_eq(
    resolve_asset_url_with_base(
      "/custom/pdf.js", "/console/releases/2026.01.01",
    ),
    "/custom/pdf.js",
  )
  // Sibling runtime URLs (PDF viewer, page thumbnails, Mermaid) resolve uniformly.
  assert_eq(
    resolve_asset_url_with_base(
      "/assets/pdf-runtime.js", "/console/releases/2026.01.01",
    ),
    "/console/releases/2026.01.01/assets/pdf-runtime.js",
  )
  assert_eq(
    resolve_asset_url_with_base(
      "/assets/page-thumbnails.js", "/console/releases/2026.01.01",
    ),
    "/console/releases/2026.01.01/assets/page-thumbnails.js",
  )
  assert_eq(
    resolve_asset_url_with_base(
      "/assets/mermaid/mermaid.esm.min.mjs", "/console/releases/2026.01.01",
    ),
    "/console/releases/2026.01.01/assets/mermaid/mermaid.esm.min.mjs",
  )
}
