///|
async fn write_share_seed(
  seed : String,
  hash : String,
  doc_content : String,
) -> Unit {
  @fs.mkdir("\{seed}/doc/moonbit", recursive=true, allow_existing=true)
  @fs.write_text(
    "\{seed}/doc/moonbit/index.md",
    doc_content,
    create_mode=CreateOrTruncate,
  )
  @fs.write_text("\{seed}/.hash", "\{hash}\n", create_mode=CreateOrTruncate)
}

///|
async test "sync_share installs once, preserves edits for same hash, updates on new hash, and self-heals" {
  let root = @fs.tmpdir(prefix="openseek-share-sync-")
  defer @fs.remove(root, recursive=true)
  let seed_v1 = "\{root}/seed-v1"
  let seed_v2 = "\{root}/seed-v2"
  let target = "\{root}/home/.openseek/share"
  write_share_seed(seed_v1, "hash-v1", "doc v1")
  write_share_seed(seed_v2, "hash-v2", "doc v2")

  assert_true(@installation.sync_share(source=seed_v1, target~))
  assert_eq(@fs.read_text("\{target}/doc/moonbit/index.md"), "doc v1")
  assert_eq(@fs.read_text("\{target}/.hash").trim().to_owned(), "hash-v1")

  // User edits survive restarts of the same seed hash.
  @fs.write_text(
    "\{target}/doc/moonbit/index.md",
    "user custom doc",
    create_mode=CreateOrTruncate,
  )
  @fs.write_text(
    "\{target}/custom.txt",
    "keep me",
    create_mode=CreateOrTruncate,
  )
  assert_false(@installation.sync_share(source=seed_v1, target~))
  assert_eq(@fs.read_text("\{target}/doc/moonbit/index.md"), "user custom doc")
  assert_eq(@fs.read_text("\{target}/custom.txt"), "keep me")

  // Upgrading to a new seed hash replaces target cleanly.
  assert_true(@installation.sync_share(source=seed_v2, target~))
  assert_eq(@fs.read_text("\{target}/doc/moonbit/index.md"), "doc v2")
  assert_false(@fs.exists("\{target}/custom.txt"))
  assert_eq(@fs.read_text("\{target}/.hash").trim().to_owned(), "hash-v2")

  // Deleting target triggers self-healing.
  @fs.remove(target, recursive=true)
  assert_true(@installation.sync_share(source=seed_v2, target~))
  assert_eq(@fs.read_text("\{target}/doc/moonbit/index.md"), "doc v2")
}

///|
async test "sync_share waits for cross-process share.lock" {
  let root = @fs.tmpdir(prefix="openseek-share-lock-")
  defer @fs.remove(root, recursive=true)
  let seed = "\{root}/seed"
  let target = "\{root}/home/.openseek/share"
  write_share_seed(seed, "hash-v1", "seed doc")

  @fs.mkdir("\{root}/home/.openseek", recursive=true, allow_existing=true)
  let lock = @fs.open(
    "\{root}/home/.openseek/share.lock",
    mode=ReadWrite,
    create_mode=CreateNew,
    permission=0o600,
  )
  lock.lock(Exclusive)
  let order : Array[String] = []
  @async.with_task_group(group => {
    group.spawn_bg(() => {
      assert_true(@installation.sync_share(source=seed, target~))
      order.push("desktop synced")
    })
    @async.sleep(100)
    order.push("cli finished")
    lock.unlock()
    lock.close()
  })
  assert_eq(order, ["cli finished", "desktop synced"])
  assert_eq(@fs.read_text("\{target}/doc/moonbit/index.md"), "seed doc")

  // Once synced with the same hash, fast-path returns false without waiting on share.lock.
  let held = @fs.open(
    "\{root}/home/.openseek/share.lock",
    mode=ReadWrite,
    create_mode=OpenExisting,
  )
  defer held.close()
  held.lock(Exclusive)
  assert_false(@installation.sync_share(source=seed, target~))
}

///|
async test "sync_share replaces a dangling share symlink" {
  if @async.platform is Windows {
    return
  }
  let root = @fs.tmpdir(prefix="openseek-share-dangling-")
  defer @fs.remove(root, recursive=true)
  let seed = "\{root}/seed"
  let target = "\{root}/home/.openseek/share"
  write_share_seed(seed, "hash-v1", "seed doc")
  @fs.mkdir("\{root}/home/.openseek", recursive=true, allow_existing=true)
  @fs.symlink(target="\{root}/missing-target", target)
  assert_true(@installation.sync_share(source=seed, target~))
  assert_eq(@fs.read_text("\{target}/doc/moonbit/index.md"), "seed doc")
}

///|
async test "install_share stamps deterministic .hash matching stageDesktopShare so sync_share skips redundant copy" {
  let root = @fs.tmpdir(prefix="openseek-install-share-hash-")
  defer @fs.remove(root, recursive=true)
  let cli_share = "\{root}/cli-dist/share"
  let desktop_seed = "\{root}/desktop-seed/share"
  let target = "\{root}/home/.openseek/share"

  for dir in [cli_share, desktop_seed] {
    @fs.mkdir("\{dir}/doc/moonbit", recursive=true, allow_existing=true)
    @fs.mkdir("\{dir}/licenses", recursive=true, allow_existing=true)
    @fs.mkdir("\{dir}/_build/leftover", recursive=true, allow_existing=true)
    @fs.write_text(
      "\{dir}/doc/moonbit/index.md",
      "# MoonBit Docs\n",
      create_mode=CreateOrTruncate,
    )
    @fs.write_text(
      "\{dir}/licenses/OpenSeek-LICENSE",
      "Apache-2.0\n",
      create_mode=CreateOrTruncate,
    )
    @fs.write_text(
      "\{dir}/_build/leftover/junk.txt",
      "ignored",
      create_mode=CreateOrTruncate,
    )
  }

  // CLI distribution carries no `.hash`; install_share computes and stamps it.
  @installation.install_share(source=cli_share, target~)
  assert_false(@fs.exists("\{target}/_build"))
  let stamped_hash = @fs.read_text("\{target}/.hash").trim().to_owned()
  assert_eq(stamped_hash.length(), 64)

  // Desktop seed built from the same content carries the identical `.hash`, so
  // sync_share immediately hits the fast path without rewriting `target`.
  @fs.write_text(
    "\{desktop_seed}/.hash",
    "\{stamped_hash}\n",
    create_mode=CreateOrTruncate,
  )
  assert_false(@installation.sync_share(source=desktop_seed, target~))
}
