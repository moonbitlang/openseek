///|
test "push_scrub_variants covers escaped Windows and quoted/backslash POSIX OsError paths" {
  // Windows OsError formats backslashes via path.escape() (`\\`).
  let win_dir = "C:\\Users\\alice\\.openseek\\sessions\\s1\\artifacts\\"
  let win_candidates : Array[String] = []
  push_scrub_variants(win_candidates, win_dir, windows=true)
  win_candidates.sort_by((a, b) => b.length().compare(a.length()))
  let mut win_msg = "@fs.open(): \"C:\\\\Users\\\\alice\\\\.openseek\\\\sessions\\\\s1\\\\artifacts/.openseek-write-1\": Permission denied"
  for needle in win_candidates {
    win_msg = win_msg.replace_all(old=needle, new="<artifacts>")
  }
  assert_eq(
    win_msg, "@fs.open(): \"<artifacts>/.openseek-write-1\": Permission denied",
  )

  // POSIX OsError escapes embedded quotes (`\"`) and backslashes (`\\`).
  let posix_dir = "/srv/secret\"host\\box/artifacts"
  let posix_candidates : Array[String] = []
  push_scrub_variants(posix_candidates, posix_dir, windows=false)
  posix_candidates.sort_by((a, b) => b.length().compare(a.length()))
  let escaped_target = (posix_dir + "/a.html").escape()
  let mut posix_msg = "@fs.open(): \{escaped_target}: Permission denied"
  for needle in posix_candidates {
    posix_msg = posix_msg.replace_all(old=needle, new="<artifacts>")
  }
  assert_eq(posix_msg, "@fs.open(): \"<artifacts>/a.html\": Permission denied")

  // Bare root separators are never added as scrub needles.
  let root_candidates : Array[String] = []
  push_scrub_variants(root_candidates, "/", windows=false)
  push_scrub_variants(root_candidates, "\\", windows=true)
  assert_eq(root_candidates, [])
}
