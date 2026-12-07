///|
async fn read_text(path : String) -> (String, String) {
  guard @files.read_file({ path, root: None, max_bytes: None, })
    is Content(content~, sig~, ..) else {
    fail("expected text content for \{path}")
  }
  (content, sig)
}

///|
async fn signature(path : String) -> @protocol.FileSignature {
  guard @files.stat_files({ paths: [path], }).stats is [stat] &&
    stat.path == path else {
    fail("expected one stat result for \{path}")
  }
  stat.signature
}

///|
async test "file signatures detect atomic replacement with preserved mtime" {
  let dir = @pathx.Path(@fs.tmpdir(prefix="openseek-file-signature-")).resolve()
  defer @fs.remove(dir.to_string(), recursive=true)
  let document = dir.join("document.txt")
  let path = document.to_string()
  @fs.write_text(path, "original", create_mode=CreateOrTruncate)
  let replacement = dir.join("replacement").to_string()
  @fs.write_text(replacement, "changed contents", create_mode=CreateOrTruncate)
  // A shared whole-second timestamp avoids rounding one file's native mtime through Node.
  let result = @processx.collect_output_no_stdin("node", [
    "-e", "const { utimesSync } = require('node:fs'); for (const file of process.argv.slice(1)) utimesSync(file, 1700000000, 1700000000)",
    path, replacement,
  ])
  assert_eq(result.exit_code, 0, msg=result.stderr_text())
  let resource = document.resource_path()
  let original_signature = signature(resource)
  let original_mtime = @fs.mtime(path)
  @fs.rename(replacement, path, replace=true)

  assert_eq(@fs.mtime(path), original_mtime)
  let changed_signature = signature(resource)
  assert_true(changed_signature != original_signature)
  let (content, read_signature) = read_text(resource)
  assert_eq(content, "changed contents")
  assert_eq(changed_signature, Present(read_signature))
}

///|
#cfg(not(platform="windows"))
async test "read and stat signatures follow the same symlink target" {
  let dir = @fs.tmpdir(prefix="openseek-file-signature-")
  defer @fs.remove(dir, recursive=true)
  let target = "\{dir}/document.txt"
  let link = "\{dir}/link"
  @fs.write_text(target, "target contents", create_mode=CreateOrTruncate)
  @fs.symlink(link, target~)

  let (target_content, target_signature) = read_text(target)
  let (linked_content, linked_signature) = read_text(link)
  assert_eq(linked_content, target_content)
  assert_eq(linked_signature, target_signature)
  assert_eq(signature(target), Present(target_signature))
  assert_eq(signature(link), Present(target_signature))
}
