///|
test "windows path normalization handles case, trailing dots/spaces, and drive-relative paths" {
  let win_root = "C:\\work\\.openseek\\sessions\\s1\\artifacts"
  assert_true(
    path_is_under_root(
      win_root,
      "c:/work/.openseek/sessions/s1/ARTIFACTS/pwn.html",
      windows=true,
      case_insensitive=true,
    ),
  )
  assert_true(
    path_is_under_root(
      win_root,
      "C:\\work\\.openseek\\sessions\\s1\\artifacts.\\pwn.html",
      windows=true,
      case_insensitive=true,
    ),
  )
  assert_true(
    path_is_under_root(
      win_root,
      "C:\\work\\.openseek\\sessions\\s1\\artifacts .\\pwn.html",
      windows=true,
      case_insensitive=true,
    ),
  )
  assert_false(
    path_is_under_root(
      win_root,
      "C:\\work\\.openseek\\sessions\\s1\\artifacts2\\ok.html",
      windows=true,
      case_insensitive=true,
    ),
  )
  // Drive-relative on same drive resolves against cwd; different drive fails closed (None).
  assert_eq(
    split_anchor_and_segments(
      "C:\\work",
      "C:.openseek\\sessions\\s1\\artifacts\\x.html",
      windows=true,
    ),
    Some(("C:/work", [".openseek", "sessions", "s1", "artifacts", "x.html"])),
  )
  assert_eq(
    split_anchor_and_segments("C:\\work", "D:foo\\bar.html", windows=true),
    None,
  )
  // UNC paths keep //server/share as their root anchor.
  assert_eq(
    split_anchor_and_segments("C:\\work", "\\\\srv\\share\\a\\b", windows=true),
    Some(("//srv/share", ["a", "b"])),
  )
  assert_eq(parent_step("//srv/share", windows=true), "//srv/share")
  assert_eq(parent_step("//srv/share/a", windows=true), "//srv/share")
  // Win32 extended-length (`\\?\`), device (`\\.\`), and UNC extended paths unwrap
  // to standard drive/UNC roots so they match protected roots; raw device namespaces
  // and NTFS Alternate Data Streams (`::`) fail closed (`None`).
  assert_eq(
    split_anchor_and_segments(
      "C:\\work",
      "\\\\?\\C:\\work\\.openseek\\sessions\\s1\\artifacts\\pwn.html",
      windows=true,
    ),
    Some(
      ("C:/", ["work", ".openseek", "sessions", "s1", "artifacts", "pwn.html"]),
    ),
  )
  assert_eq(
    split_anchor_and_segments(
      "C:\\work",
      "\\\\.\\C:\\work\\.openseek\\sessions\\s1\\artifacts\\pwn.html",
      windows=true,
    ),
    Some(
      ("C:/", ["work", ".openseek", "sessions", "s1", "artifacts", "pwn.html"]),
    ),
  )
  assert_eq(
    split_anchor_and_segments(
      "C:\\work",
      "\\\\?\\UNC\\srv\\share\\artifacts\\pwn.html",
      windows=true,
    ),
    Some(("//srv/share", ["artifacts", "pwn.html"])),
  )
  assert_true(
    path_is_under_root(
      win_root,
      "\\\\?\\C:\\work\\.openseek\\sessions\\s1\\artifacts\\pwn.html",
      windows=true,
      case_insensitive=true,
    ),
  )
  assert_true(
    path_is_under_root(
      win_root,
      "\\\\.\\C:\\work\\.openseek\\sessions\\s1\\artifacts\\pwn.html",
      windows=true,
      case_insensitive=true,
    ),
  )
  assert_eq(
    split_anchor_and_segments(
      "C:\\work",
      "\\\\?\\Volume{01234567-89ab-cdef-0123-456789abcdef}\\work\\artifacts\\pwn.html",
      windows=true,
    ),
    None,
  )
  assert_eq(
    split_anchor_and_segments(
      "C:\\work",
      "\\\\?\\GLOBALROOT\\Device\\HarddiskVolume1\\work\\artifacts\\pwn.html",
      windows=true,
    ),
    None,
  )
  assert_eq(
    split_anchor_and_segments(
      "C:\\work",
      "\\\\?\\C:artifacts\\pwn.html",
      windows=true,
    ),
    None,
  )
  assert_eq(
    split_anchor_and_segments(
      "C:\\work",
      "C:\\work\\.openseek\\sessions\\s1\\artifacts::$INDEX_ALLOCATION\\pwn.html",
      windows=true,
    ),
    None,
  )
  assert_eq(
    split_anchor_and_segments(
      "C:\\work",
      "C:\\work\\.openseek\\sessions\\s1\\artifacts:stream",
      windows=true,
    ),
    None,
  )
  // Embedded NUL bytes fail closed on both Windows and POSIX.
  assert_eq(
    split_anchor_and_segments(
      "C:\\work",
      "C:\\work\\artifacts\\poison\u{0}\\..\\..\\escape.txt",
      windows=true,
    ),
    None,
  )
  assert_eq(
    split_anchor_and_segments(
      "/work",
      "/work/artifacts/poison\u{0}/../../escape.txt",
      windows=false,
    ),
    None,
  )
}

///|
test "posix case-sensitive vs macOS case-insensitive matching" {
  let root = "/work/.openseek/sessions/s1/artifacts"
  assert_true(
    path_is_under_root(
      root,
      "/work/.openseek/sessions/s1/ARTIFACTS/pwn.html",
      windows=false,
      case_insensitive=true,
    ),
  )
  assert_false(
    path_is_under_root(
      root,
      "/work/.openseek/sessions/s1/ARTIFACTS/pwn.html",
      windows=false,
      case_insensitive=false,
    ),
  )
  // On POSIX, literal backslashes are filename chars, not path separators.
  assert_false(
    path_is_under_root(
      root,
      "/work/.openseek/sessions/s1/artifacts\\pwn.html",
      windows=false,
      case_insensitive=false,
    ),
  )
}
