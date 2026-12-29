// End-to-end black-box tests against a local stand-in for mooncakes.io: a real
// HTTP server serving the catalog, the per-skill API, and skill archives, with
// a temporary directory as the skills library.

///|
/// The SKILL.md inside every v1 fake archive.
let skill_body : Bytes = b"---\nname: widget\ndescription: Build widgets fast.\n---\n\nUse moon runwasm acme/widget.\n"

///|
/// A distinct upgrade body lets the concurrent-install test verify that the
/// installed instructions and provenance came from the same request.
let skill_body_v2 : Bytes = b"---\nname: widget\ndescription: Build widgets better.\n---\n\nUse moon run acme/widget.\n"

///|
/// A supporting file installed beside the SKILL.md.
let reference_body : Bytes = b"Extra reference notes.\n"

///|
/// Test-only barrier that holds version-specific archive responses until every
/// expected entry is simultaneously in flight at the fake registry.
struct ArchiveBarrier {
  expected : Array[String]
  in_flight : Map[String, Int32]
  changed : @async.Cond
  mut completed : Bool
  mut released : Bool
}

///|
struct ArchiveGate {
  arrived : @async.Queue[Unit]
  release : @async.Queue[Unit]
}

///|
fn ArchiveBarrier::ArchiveBarrier(expected : Array[String]) -> ArchiveBarrier {
  {
    expected,
    in_flight: Map([]),
    changed: Cond(),
    completed: false,
    released: false,
  }
}

///|
fn ArchiveBarrier::all_in_flight(self : ArchiveBarrier) -> Bool {
  self.expected.iter().all(entry => self.in_flight.contains(entry))
}

///|
fn ArchiveBarrier::missing(self : ArchiveBarrier) -> Array[String] {
  self.expected.filter(entry => !self.in_flight.contains(entry))
}

///|
fn ArchiveBarrier::release(self : ArchiveBarrier) -> Unit {
  if !self.released {
    self.released = true
    self.changed.broadcast()
  }
}

///|
/// Record an expected archive request as in flight and wait until every
/// expected version has reached the registry together. Returns `false` when
/// released early after a timeout or test failure so the handler can exit.
async fn ArchiveBarrier::arrive(self : ArchiveBarrier, entry : String) -> Bool {
  if !self.expected.contains(entry) || self.completed {
    return true
  }
  if self.released {
    return false
  }
  self.in_flight[entry] = self.in_flight.get(entry).unwrap_or(0) + 1
  defer {
    let remaining = self.in_flight.get(entry).unwrap_or(1) - 1
    if remaining <= 0 {
      self.in_flight.remove(entry)
    } else {
      self.in_flight[entry] = remaining
    }
  }
  if self.all_in_flight() {
    self.completed = true
    self.changed.broadcast()
    return true
  }
  while !self.completed && !self.released {
    self.changed.wait()
  }
  self.completed
}

///|
/// Wait up to `timeout_ms` for all expected archive requests to overlap at the
/// registry. On timeout, releases pending handlers and fails naming whichever
/// expected requests never arrived.
async fn ArchiveBarrier::wait_all(
  self : ArchiveBarrier,
  timeout_ms~ : Int32,
) -> Unit {
  let arrived = @async.with_timeout_opt(timeout_ms, () => {
    while !self.completed && !self.released {
      self.changed.wait()
    }
    self.completed
  })
  guard arrived is Some(true) else {
    let missing = self.missing()
    self.release()
    let missing_list = missing.join(", ")
    fail(
      "timed out waiting for concurrent archive requests; missing: \{missing_list}",
    )
  }
}

///|
/// Wire bytes of a zip archive holding `files`.
fn zip_of(files : Array[(String, Bytes)]) -> Bytes raise {
  let archive = @zip.Archive::Archive()
  for file in files {
    archive.insert(file.0, file.1)
  }
  @zip.write(archive)
}

///|
/// The plain hexadecimal SHA-256 the standalone registry declares.
fn digest_of(bytes : Bytes) -> String {
  @crypto.bytes_to_hex_string(@crypto.sha256(bytes))
}

///|
/// One fake registry entry: the archive its download URL serves (`None`
/// 404s the download) and the digest its API declares.
struct FakeSkill {
  archive : Bytes?
  digest : String
}

///|
fn skill_record(base : String, entry : String, digest : String) -> Json raise {
  guard entry.split_once("/") is Some((owner, rest)) &&
    rest.split_once("@") is Some((name, version)) else {
    fail("invalid fixture reference: \{entry}")
  }
  {
    "owner": owner.to_owned(),
    "name": name.to_owned(),
    "version": version.to_owned(),
    "author_avatar": "",
    "description": "Build widgets fast.",
    "detail_url": "/skills/\{entry}",
    "archive_url": "\{base}/download/\{entry}/skills.zip",
    "archive_digest": digest,
    "created_at": "2026-10-30T00:00:00Z",
  }
}

///|
fn skill_entry_body(
  base : String,
  entry : String,
  digest : String,
  readme : String,
) -> String raise {
  guard skill_record(base, entry, digest) is Object(fields) else {
    fail("expected a skill record")
  }
  fields["readme"] = Json::string(readme)
  fields["versions"] = ["1.0.0", "2.0.0", "3.0.0"]
  Json::object(fields).stringify()
}

///|
const SkillsPrefix = "/api/v0/skills/"

///|
const DownloadPrefix = "/download/"

///|
const BlobPrefix = "/blob/"

///|
const ZipSuffix = "/skills.zip"

///|
/// The one fake entry whose download redirects to itself forever.
const LoopEntry = "acme/loop@1.0.0"

///|
/// A local mooncakes.io stand-in. Returns its base URL, or None when the
/// sandbox forbids binding a local TCP port. `acme/widget` publishes real
/// archives; the other entries cover each way an install must fail;
/// everything else is not a skill.
async fn fake_registry(
  group : @async.TaskGroup,
  archive_barrier? : ArchiveBarrier,
  archive_gate? : ArchiveGate,
  requests? : Array[String],
  catalog_response? : Json,
  preview? : String,
  include_builtins~ : Bool = false,
) -> String? {
  let server = @http.Server(@socket.Addr::parse("127.0.0.1:0")) catch {
    error if "\{error}".contains("Operation not permitted") => {
      println("local TCP bind unavailable; skipping test: \{error}")
      return None
    }
    error => raise error
  }
  let base = "http://127.0.0.1:\{server.local_addr().port}"
  let widget_v1 = zip_of([
    ("SKILL.md", skill_body),
    ("reference/usage.md", reference_body),
  ])
  let widget_v2 = zip_of([("SKILL.md", skill_body_v2)])
  let wrapped = zip_of([("widget/SKILL.md", skill_body)])
  let no_md = zip_of([("README.md", b"no instructions here\n")])
  let slip = zip_of([("SKILL.md", skill_body), ("../evil.md", b"escape\n")])
  let not_text = zip_of([("SKILL.md", b"\xff\xfe\xfd")])
  let skills : Map[String, FakeSkill] = {
    "acme/widget@1.0.0": {
      archive: Some(widget_v1),
      digest: digest_of(widget_v1),
    },
    "acme/widget@2.0.0": {
      archive: Some(widget_v2),
      digest: digest_of(widget_v2),
    },
    "acme/widget@3.0.0": {
      archive: Some(widget_v2),
      digest: digest_of(widget_v2),
    },
    "acme/noarchive@1.0.0": { archive: None, digest: digest_of(b""), },
    "acme/badsum@1.0.0": { archive: Some(widget_v1), digest: "deadbeef", },
    "acme/nomd@1.0.0": { archive: Some(no_md), digest: digest_of(no_md), },
    "acme/wrapped@1.0.0": {
      archive: Some(wrapped),
      digest: digest_of(wrapped),
    },
    "acme/slip@1.0.0": { archive: Some(slip), digest: digest_of(slip), },
    "acme/binary@1.0.0": {
      archive: Some(not_text),
      digest: digest_of(not_text),
    },
    "acme/mismatch@1.0.0": {
      archive: Some(widget_v1),
      digest: digest_of(widget_v1),
    },
    "acme/loop@1.0.0": {
      archive: Some(widget_v1),
      digest: digest_of(widget_v1),
    },
  }
  let catalog : Array[Json] = [
    skill_record(base, "acme/widget@1.0.0", digest_of(widget_v1)),
  ]
  for
    (entry, name) in [
      ("moonbitlang/typst@1.0.0", "typst"),
      ("moonbitlang/office-cli@1.0.0", "office-cli"),
      ("moonbit-community/proton@0.1.0", "proton"),
    ] {
    let bytes = zip_of([
      (
        "SKILL.md",
        @utf8.encode(
          "---\nname: \{name}\ndescription: Built-in skill\n---\nInstructions",
        ),
      ),
    ])
    let digest = digest_of(bytes)
    skills[entry] = { archive: Some(bytes), digest, }
    if include_builtins {
      catalog.push(skill_record(base, entry, digest))
    }
  }
  group.spawn_bg(no_wait=true) <| () => {
    defer server.close()
    defer (if archive_barrier is Some(barrier) { barrier.release() })
    let json_headers : @http.Headers = { "Content-Type": "application/json" }
    server.run_forever(
      (request, conn) => {
        let _ = conn.read_all()
        if requests is Some(requests) {
          requests.push(request.path)
        }
        let path = request.path.replace_all(old="%40", new="@")
        if path == "/api/v0/skills" {
          conn.send_response(200, "OK", extra_headers=json_headers)
          conn.text.write(
            catalog_response.unwrap_or(Json::array(catalog)).stringify(),
          )
        } else if path == "/api/v0/skills/acme/bare@1.0.0" {
          // Missing required release coordinates are a malformed response.
          conn.send_response(200, "OK", extra_headers=json_headers)
          conn.text.write("{\"module\":\"acme/bare\"}")
        } else if path == "/api/v0/skills/acme/malformed@1.0.0" {
          // Empty-string coordinates: registry corruption, not absence.
          conn.send_response(200, "OK", extra_headers=json_headers)
          conn.text.write("{\"archive_url\":\"\",\"archive_digest\":\"\"}")
        } else if path.strip_prefix(SkillsPrefix) is Some(entry) &&
          skills.get(entry.to_owned()) is Some(skill) {
          conn.send_response(200, "OK", extra_headers=json_headers)
          conn.text.write(
            skill_entry_body(
              base,
              entry.to_owned(),
              skill.digest,
              preview.unwrap_or(
                @utf8.decode(
                  if entry == "acme/widget@2.0.0" {
                    skill_body_v2
                  } else {
                    skill_body
                  },
                ),
              ),
            ),
          )
        } else if path.strip_prefix(DownloadPrefix) is Some(download) &&
          download.strip_suffix(ZipSuffix) is Some(entry) &&
          skills.get(entry.to_owned()) is Some(skill) &&
          skill.archive is Some(_) {
          // The real registry's download host hands the archive to its
          // object store through a redirect; mirror that, including one
          // entry that loops forever.
          let location = if entry == LoopEntry {
            path
          } else {
            "\{BlobPrefix}\{entry}\{ZipSuffix}"
          }
          let redirect_headers : @http.Headers = { "Location": location }
          conn.send_response(302, "Found", extra_headers=redirect_headers)
        } else if path.strip_prefix(BlobPrefix) is Some(blob) &&
          blob.strip_suffix(ZipSuffix) is Some(entry) &&
          skills.get(entry.to_owned()) is Some(skill) &&
          skill.archive is Some(archive) {
          let entry = entry.to_owned()
          if entry == "acme/widget@2.0.0" && archive_gate is Some(gate) {
            gate.arrived.put(())
            gate.release.get()
          }
          if archive_barrier is Some(barrier) && !barrier.arrive(entry) {
            conn.send_response(503, "Service Unavailable")
            return
          }
          conn.send_response(200, "OK")
          conn.write(archive)
        } else {
          conn.send_response(404, "Not Found", extra_headers=json_headers)
          conn.text.write("{\"detail\":\"Skill not found\"}")
        }
      },
      max_connections=16,
    )
  }
  Some(base)
}

///|
/// Run an install that must fail and return its user-facing message.
async fn install_failure(
  base : String,
  lib : String,
  module_name : String,
) -> String {
  try
    @skill_library.SkillLibrary(root=lib).install(
      module_name~,
      version="1.0.0",
      registry=base,
    )
  catch {
    error => "\{error}"
  } noraise {
    _ => fail("install of \{module_name} should have failed")
  }
}

///|
/// Run an uninstall that must fail and return its user-facing message.
async fn uninstall_failure(lib : String, id : String) -> String {
  try @skill_library.SkillLibrary(root=lib).uninstall(id) catch {
    error => "\{error}"
  } noraise {
    _ => fail("uninstall of \{id} should have failed")
  }
}

///|
async test "the catalog projects standalone skill records into the host payload" {
  @async.with_task_group() <| group => {
    guard fake_registry(group) is Some(base) else { return }
    let skills = @skill_library.fetch_catalog(registry=base)
    guard skills is [skill] else { fail("expected one installable skill") }
    assert_eq(skill.module_name, "acme/widget")
    assert_eq(skill.author, "acme")
    assert_eq(skill.repository, None)
    assert_eq(skill.name, "widget")
    assert_eq(skill.version, "1.0.0")
    assert_eq(skill.description, "Build widgets fast.")
  }
}

///|
async test "install verifies the archive and writes every file it holds" {
  @async.with_task_group() <| group => {
    guard fake_registry(group) is Some(base) else { return }
    let lib = @fs.tmpdir(prefix="skillmarket-")
    let library = @skill_library.SkillLibrary(root=lib)
    let installed = library.install(
      module_name="acme/widget",
      version="1.0.0",
      registry=base,
    )
    assert_eq(installed.id, "acme-widget")
    assert_eq(installed.name, "widget")
    assert_eq(installed.description, "Build widgets fast.")
    assert_eq(installed.source, Some("acme/widget@1.0.0"))
    // The exact archive bytes landed on disk where the engine discovers them,
    // supporting files included.
    assert_eq(@fs.read_binary("\{lib}/acme-widget/SKILL.md"), skill_body)
    assert_eq(
      @fs.read_binary("\{lib}/acme-widget/reference/usage.md"),
      reference_body,
    )
    guard library.installed() is [listed] else {
      fail("expected one installed skill")
    }
    assert_eq(listed.id, "acme-widget")
    assert_eq(listed.source, Some("acme/widget@1.0.0"))
    // Reinstalling over our own entry is an upgrade, not a conflict.
    let again = library.install(
      module_name="acme/widget",
      version="1.0.0",
      registry=base,
    )
    assert_eq(again.id, "acme-widget")
  }
}

///|
async test "an archive that wraps its files in a directory is refused" {
  @async.with_task_group() <| group => {
    guard fake_registry(group) is Some(base) else { return }
    let lib = @fs.tmpdir(prefix="skillmarket-")
    let message = install_failure(base, lib, "acme/wrapped")
    assert_true(message.contains("Archive must contain SKILL.md at its root"))
    assert_false(@fs.exists("\{lib}/acme-wrapped"))
  }
}

///|
async test "a redirect loop on the archive download is refused" {
  @async.with_task_group() <| group => {
    guard fake_registry(group) is Some(base) else { return }
    let lib = @fs.tmpdir(prefix="skillmarket-")
    let message = install_failure(base, lib, "acme/loop")
    assert_true(message.contains("Too many HTTP redirects"))
    assert_false(@fs.exists("\{lib}/acme-loop"))
  }
}

///|
async test "preview reads the versioned detail API without downloading archives" {
  @async.with_task_group() <| group => {
    let requests : Array[String] = []
    guard fake_registry(group, requests~) is Some(base) else { return }
    let content = @skill_library.fetch_skill_content(
      module_name="acme/widget",
      version="2.0.0",
      registry=base,
    )
    assert_eq(content, @utf8.decode(skill_body_v2))
    assert_eq(requests, ["/api/v0/skills/acme/widget%402.0.0"])
  }
}

///|
async test "catalog errors preserve registry context and the client diagnosis" {
  @async.with_task_group() <| group => {
    guard fake_registry(group) is Some(base) else { return }
    try @skill_library.fetch_catalog(registry="\{base}/missing") catch {
      error => {
        let message = "\{error}"
        assert_true(message.contains(base))
        assert_true(message.contains("HTTP 404: Skill not found"))
      }
    } noraise {
      _ => fail("expected a catalog HTTP error")
    }
    for response in [Json::null(), { "all": [] }, [{ "owner": "acme" }]] {
      guard fake_registry(group, catalog_response=response) is Some(malformed) else {
        fail("expected local registry")
      }
      try @skill_library.fetch_catalog(registry=malformed) catch {
        error => assert_true("\{error}".contains("skill catalog from"))
      } noraise {
        _ => fail("malformed catalog must not become an empty success")
      }
    }
    guard fake_registry(group, catalog_response=[]) is Some(empty) else {
      fail("expected local registry")
    }
    assert_eq(@skill_library.fetch_catalog(registry=empty).length(), 0)
  }
}

///|
async test "preview reports missing skills and bounds readme bytes" {
  @async.with_task_group() <| group => {
    guard fake_registry(group) is Some(base) else { return }
    try
      @skill_library.fetch_skill_content(
        module_name="acme/missing",
        version="1.0.0",
        registry=base,
      )
    catch {
      error => assert_true("\{error}".contains("HTTP 404"))
    } noraise {
      _ => fail("missing skill must fail")
    }
    guard fake_registry(group, preview="界".repeat(180000)) is Some(large) else {
      fail("expected local registry")
    }
    try
      @skill_library.fetch_skill_content(
        module_name="acme/widget",
        version="1.0.0",
        registry=large,
      )
    catch {
      error => assert_eq("\{error}", "SKILL.md is too large to preview")
    } noraise {
      _ => fail("oversized preview must fail")
    }
  }
}

///|
async test "concurrent upgrades of one slug are serialized" {
  let lib = @fs.tmpdir(prefix="skillmarket-")
  defer @fs.remove(lib, recursive=true)
  @async.with_task_group() <| group => {
    let barrier = ArchiveBarrier(["acme/widget@1.0.0", "acme/widget@2.0.0"])
    defer barrier.release()
    guard fake_registry(group, archive_barrier=barrier) is Some(base) else {
      return
    }
    let library = @skill_library.SkillLibrary(root=lib)
    let installs = ["1.0.0", "2.0.0"].map(version => {
      group.spawn(() => {
        library.install(module_name="acme/widget", version~, registry=base)
      })
    })
    // Registry work is deliberately outside the library lock, so both
    // version-specific archive requests reach the registry together before
    // either response is released. Only recovery, staging, and the
    // live-directory switch are serialized.
    barrier.wait_all(timeout_ms=10_000)
    for install in installs {
      ignore(install.wait())
    }
    let content = @fs.read_binary("\{lib}/acme-widget/SKILL.md")
    let sidecar = @fs.read_text("\{lib}/acme-widget/.mooncakes.json")
    guard @json.parse(sidecar) is { "version": String(version), .. } else {
      fail("installed provenance is malformed")
    }
    if version == "1.0.0" {
      assert_eq(content, skill_body)
    } else if version == "2.0.0" {
      assert_eq(content, skill_body_v2)
    } else {
      fail("unexpected installed version \{version}")
    }
  }
}

///|
async test "archive barrier reports missing requests and unblocks pending handlers on timeout" {
  @async.with_task_group() <| group => {
    let barrier = ArchiveBarrier(["acme/widget@1.0.0", "acme/widget@2.0.0"])
    defer barrier.release()
    let arrived : @async.Queue[Unit] = Queue(kind=Blocking(1))
    let pending = group.spawn(() => {
      arrived.put(())
      barrier.arrive("acme/widget@1.0.0")
    })
    arrived.get()
    // Ensure the pending task is parked at the barrier before timing out.
    @async.pause()
    let message = try {
      barrier.wait_all(timeout_ms=20)
      ""
    } catch {
      error => "\{error}"
    }
    assert_true(
      message.contains("acme/widget@2.0.0"),
      msg="expected missing version in error: \{message}",
    )
    assert_false(
      message.contains("acme/widget@1.0.0"),
      msg="arrived version must not be reported missing: \{message}",
    )
    assert_false(pending.wait())
  }
}

///|
async test "install never overwrites a hand-written skill" {
  @async.with_task_group() <| group => {
    guard fake_registry(group) is Some(base) else { return }
    let lib = @fs.tmpdir(prefix="skillmarket-")
    @fs.mkdir("\{lib}/acme-widget", recursive=true)
    @fs.write_text(
      "\{lib}/acme-widget/SKILL.md",
      "my own playbook",
      create_mode=CreateOrTruncate,
    )
    let message = install_failure(base, lib, "acme/widget")
    assert_true(message.contains("already exists"))
    assert_eq(@fs.read_text("\{lib}/acme-widget/SKILL.md"), "my own playbook")
  }
}

///|
async test "uninstall removes registry installs and nothing else" {
  @async.with_task_group() <| group => {
    guard fake_registry(group) is Some(base) else { return }
    let lib = @fs.tmpdir(prefix="skillmarket-")
    let library = @skill_library.SkillLibrary(root=lib)
    let mut changes = 0
    let _ = library.install(
      module_name="acme/widget",
      version="1.0.0",
      registry=base,
      on_committed=_ => changes += 1,
    )
    library.uninstall("acme-widget", on_committed=() => changes += 1)
    assert_eq(changes, 2)
    assert_false(@fs.exists("\{lib}/acme-widget"))
    let message = uninstall_failure(lib, "acme-widget")
    assert_true(message.contains("no skill named"))
    // A hand-written skill (no sidecar) is the user's file, not ours.
    @fs.mkdir("\{lib}/handmade", recursive=true)
    @fs.write_text(
      "\{lib}/handmade/SKILL.md",
      "mine",
      create_mode=CreateOrTruncate,
    )
    let message = uninstall_failure(lib, "handmade")
    assert_true(message.contains("remove it by hand"))
    assert_true(@fs.exists("\{lib}/handmade/SKILL.md"))
  }
}

///|
async test "listing recovers interrupted local skill changes" {
  let lib = @fs.tmpdir(prefix="skillmarket-")
  // An interrupted upgrade parked the previous complete entry but never made
  // its staged replacement live. Listing must restore the backup before it
  // takes a directory snapshot.
  @fs.mkdir("\{lib}/.backup/acme-widget", recursive=true)
  @fs.write_text(
    "\{lib}/.backup/acme-widget/SKILL.md",
    "---\nname: widget\ndescription: recovered\n---\nold",
    create_mode=CreateOrTruncate,
  )
  @fs.write_text(
    "\{lib}/.backup/acme-widget/.mooncakes.json",
    (
      {
        "kind": "standalone",
        "module": "acme/widget",
        "version": "1.0.0",
        "digest": "sha256:old",
      } : Json).stringify(),
    create_mode=CreateOrTruncate,
  )
  @fs.mkdir("\{lib}/.staging/acme-widget", recursive=true)
  @fs.write_text(
    "\{lib}/.staging/acme-widget/SKILL.md",
    "incomplete replacement",
    create_mode=CreateOrTruncate,
  )
  @fs.mkdir("\{lib}/.trash/removed-skill", recursive=true)
  @fs.write_text(
    "\{lib}/.trash/removed-skill/SKILL.md",
    "already uninstalled",
    create_mode=CreateOrTruncate,
  )
  let library = @skill_library.SkillLibrary(root=lib)
  guard library.installed() is [recovered] else {
    fail("the parked skill was not restored")
  }
  assert_eq(recovered.id, "acme-widget")
  assert_eq(recovered.description, "recovered")
  assert_eq(recovered.source, Some("acme/widget@1.0.0"))
  assert_true(@fs.exists("\{lib}/acme-widget/SKILL.md"))
  assert_false(@fs.exists("\{lib}/.backup/acme-widget"))
  assert_false(@fs.exists("\{lib}/.staging/acme-widget"))
  assert_false(@fs.exists("\{lib}/.trash/removed-skill"))

  // If both target and backup exist, the new target was already activated;
  // recovery keeps it and only removes the obsolete backup.
  @fs.mkdir("\{lib}/.backup/acme-widget", recursive=true)
  @fs.write_text(
    "\{lib}/.backup/acme-widget/SKILL.md",
    "obsolete backup",
    create_mode=CreateOrTruncate,
  )
  ignore(library.installed())
  assert_true(@fs.exists("\{lib}/acme-widget/SKILL.md"))
  assert_false(@fs.exists("\{lib}/.backup/acme-widget"))
}

///|
async test "a non-skill module is refused" {
  @async.with_task_group() <| group => {
    guard fake_registry(group) is Some(base) else { return }
    let message = install_failure(
      base,
      @fs.tmpdir(prefix="skillmarket-"),
      "acme/nothing",
    )
    assert_true(message.contains("HTTP 404: Skill not found"))
  }
}

///|
/// Every bad registry fixture is refused with the phrase its own message
/// carries, and a refusal leaves no directory behind in the library. Each row
/// still names the scenario it stands for — that label rides the assertion, so
/// a failure says which refusal broke rather than only which line.
async test "install refuses every bad fixture and leaves no library directory" {
  @async.with_task_group() <| group => {
    guard fake_registry(group) is Some(base) else { return }
    for
      (scenario, module_name, reason, directory) in [
        (
          "archive metadata must match the release", "acme/mismatch", "Archive name does not match",
          "acme-mismatch",
        ),
        (
          "legacy module records cannot install standalone skills", "acme/bare",
          "Invalid skill response", "acme-bare",
        ),
        (
          "an incomplete detail response is a registry error", "acme/malformed",
          "Invalid skill response", "acme-malformed",
        ),
        (
          "a skill whose archive is missing reports it plainly", "acme/noarchive",
          "HTTP 404", "acme-noarchive",
        ),
        (
          "an archive that fails its digest check is refused", "acme/badsum", "Archive SHA-256 mismatch",
          "acme-badsum",
        ),
        (
          "an archive without a SKILL.md is refused at install", "acme/nomd", "Archive must contain SKILL.md at its root",
          "acme-nomd",
        ),
        (
          "an archive whose SKILL.md is not text is refused", "acme/binary", "SKILL.md must be valid UTF-8",
          "acme-binary",
        ),
        (
          "a path-escaping archive is refused", "acme/slip", "Invalid archive path",
          "acme-slip",
        ),
      ] {
      let lib = @fs.tmpdir(prefix="skillmarket-")
      let message = install_failure(base, lib, module_name)
      assert_true(message.contains(reason), msg="case: \{scenario}: \{message}")
      assert_false(@fs.exists("\{lib}/\{directory}"), msg="case: \{scenario}")
    }
  }
}

///|
/// Regression test: the listing used to surface raw readdir order, which is
/// platform-defined (insertion order on some filesystems, name hash on
/// others) — the suite passed on macOS and failed on Linux ext4. The listing
/// must be name-sorted like the engine's own discovery.
async test "listing is name-sorted regardless of creation order" {
  let lib = @fs.tmpdir(prefix="skillmarket-")
  for name in ["ddd", "aaa", "eee", "bbb", "ccc"] {
    @fs.mkdir("\{lib}/\{name}", recursive=true)
    @fs.write_text(
      "\{lib}/\{name}/SKILL.md",
      "---\nname: \{name}\ndescription: d\n---\nbody",
      create_mode=CreateOrTruncate,
    )
  }
  let ids = @skill_library.SkillLibrary(root=lib)
    .installed()
    .map(skill => skill.id)
  assert_eq(ids, ["aaa", "bbb", "ccc", "ddd", "eee"])
}

///|
async test "listing mirrors the engine's discovery for hand-written skills" {
  let lib = @fs.tmpdir(prefix="skillmarket-")
  @fs.mkdir("\{lib}/local", recursive=true)
  @fs.write_text(
    "\{lib}/local/SKILL.md",
    "no frontmatter",
    create_mode=CreateOrTruncate,
  )
  let skills = @skill_library.SkillLibrary(root=lib).installed()
  guard skills is [dir_skill] else {
    fail("expected one library entry, got \{skills.length()}")
  }
  assert_eq(dir_skill.id, "local")
  assert_eq(dir_skill.name, "local")
  assert_eq(dir_skill.source, None)
  // A missing library is an empty one.
  assert_eq(
    @skill_library.SkillLibrary(root="\{lib}/does-not-exist")
    .installed()
    .length(),
    0,
  )
}

///|
async test "disabled registry skills retain their content, update state and uninstall support" {
  @async.with_task_group() <| group => {
    guard fake_registry(group) is Some(base) else { return }
    let lib = @fs.tmpdir(prefix="skillmarket-disabled-")
    let library = @skill_library.SkillLibrary(root=lib)
    let first = library.install(
      module_name="acme/widget",
      version="1.0.0",
      registry=base,
    )
    assert_true(first.enabled)
    let mut changes = 0
    library.set_enabled("acme-widget", enabled=false, on_committed=() => {
      changes += 1
    })
    // Repeating the desired state is harmless and makes no second move.
    library.set_enabled("acme-widget", enabled=false, on_committed=() => {
      changes += 1
    })
    assert_eq(changes, 1)
    assert_false(@fs.exists("\{lib}/acme-widget"))
    assert_eq(
      @fs.read_binary("\{lib}/.disabled/acme-widget/reference/usage.md"),
      reference_body,
    )
    guard library.installed() is [disabled] else {
      fail("disabled skill must remain in the installed library")
    }
    assert_false(disabled.enabled)
    assert_eq(disabled.source, first.source)
    assert_eq(library.read_content("acme-widget"), @utf8.decode(skill_body))
    let commits = []
    let updated = library.install(
      module_name="acme/widget",
      version="2.0.0",
      registry=base,
      on_committed=skill => commits.push(skill),
    )
    assert_true(
      commits
      is [
        {
          id: "acme-widget",
          source: Some("acme/widget@2.0.0"),
          enabled: false,
          ..
        },
      ],
    )
    assert_false(updated.enabled)
    assert_false(@fs.exists("\{lib}/acme-widget"))
    assert_eq(
      @fs.read_binary("\{lib}/.disabled/acme-widget/SKILL.md"),
      skill_body_v2,
    )
    assert_false(@fs.exists("\{lib}/.disabled/acme-widget/reference/usage.md"))
    library.set_enabled("acme-widget", enabled=true)
    assert_eq(@fs.read_binary("\{lib}/acme-widget/SKILL.md"), skill_body_v2)
    assert_false(@fs.exists("\{lib}/.disabled/acme-widget"))
    library.set_enabled("acme-widget", enabled=false)
    library.uninstall("acme-widget")
    assert_true(library.installed().is_empty())
    assert_false(@fs.exists("\{lib}/.disabled/acme-widget"))
  }
}

///|
async test "hand-written directory skills can move without rewriting their files" {
  let lib = @fs.tmpdir(prefix="skillmarket-handwritten-")
  let library = @skill_library.SkillLibrary(root=lib)
  @fs.mkdir("\{lib}/node.js/reference", recursive=true)
  @fs.write_text(
    "\{lib}/node.js/SKILL.md",
    "Directory skill",
    create_mode=CreateOrTruncate,
  )
  @fs.write_text(
    "\{lib}/node.js/reference/notes.txt",
    "Companion",
    create_mode=CreateOrTruncate,
  )
  @fs.mkdir("\{lib}/My notes", recursive=true)
  @fs.write_text(
    "\{lib}/My notes/SKILL.md",
    "Spaced skill",
    create_mode=CreateOrTruncate,
  )
  for
    (id, text) in [("node.js", "Directory skill"), ("My notes", "Spaced skill")] {
    library.set_enabled(id, enabled=false)
    assert_eq(library.read_content(id), text)
  }
  let disabled = library.installed()
  assert_eq(disabled.length(), 2)
  assert_true(
    disabled.iter().all(skill => !skill.enabled && skill.registry is None),
  )
  assert_eq(
    @fs.read_text("\{lib}/.disabled/node.js/reference/notes.txt"),
    "Companion",
  )
  for id in ["node.js", "My notes"] {
    library.set_enabled(id, enabled=true)
  }
  assert_eq(@fs.read_text("\{lib}/My notes/SKILL.md"), "Spaced skill")
  assert_eq(@fs.read_text("\{lib}/node.js/SKILL.md"), "Directory skill")
}

///|
async test "an interrupted disabled update recovers inside the disabled library" {
  let lib = @fs.tmpdir(prefix="skillmarket-recover-disabled-")
  @fs.mkdir("\{lib}/.disabled/.backup/widget", recursive=true)
  @fs.write_text(
    "\{lib}/.disabled/.backup/widget/SKILL.md",
    "Previous version",
    create_mode=CreateOrTruncate,
  )
  @fs.mkdir("\{lib}/.disabled/.staging/widget", recursive=true)
  @fs.write_text(
    "\{lib}/.disabled/.staging/widget/SKILL.md",
    "Incomplete",
    create_mode=CreateOrTruncate,
  )
  guard @skill_library.SkillLibrary(root=lib).installed() is [skill] else {
    fail("the disabled backup must be restored")
  }
  assert_false(skill.enabled)
  assert_false(@fs.exists("\{lib}/widget"))
  assert_eq(
    @fs.read_text("\{lib}/.disabled/widget/SKILL.md"),
    "Previous version",
  )
  assert_false(@fs.exists("\{lib}/.disabled/.backup/widget"))
  assert_false(@fs.exists("\{lib}/.disabled/.staging/widget"))
}

///|
async test "an update commits to the current location after an in-flight enablement change" {
  @async.with_task_group() <| group => {
    for initially_enabled in [true, false] {
      let gate : ArchiveGate = {
        arrived: Queue(kind=Blocking(1)),
        release: Queue(kind=Blocking(1)),
      }
      guard fake_registry(group, archive_gate=gate) is Some(base) else {
        return
      }
      let lib = @fs.tmpdir(prefix="skillmarket-update-switch-")
      let library = @skill_library.SkillLibrary(root=lib)
      ignore(
        library.install(
          module_name="acme/widget",
          version="1.0.0",
          registry=base,
        ),
      )
      library.set_enabled("acme-widget", enabled=initially_enabled)
      let finished : @async.Queue[@skill_library.InstalledSkill] = Queue(
        kind=Blocking(1),
      )
      group.spawn_bg() <| () => {
        finished.put(
          library.install(
            module_name="acme/widget",
            version="2.0.0",
            registry=base,
          ),
        )
      }
      gate.arrived.get()
      let expected_enabled = !initially_enabled
      library.set_enabled("acme-widget", enabled=expected_enabled)
      gate.release.put(())
      let updated = finished.get()
      assert_eq(updated.enabled, expected_enabled)
      let active = "\{lib}/acme-widget"
      let disabled = "\{lib}/.disabled/acme-widget"
      let (current, other) = {
        guard expected_enabled else { (disabled, active) }
        (active, disabled)
      }
      assert_eq(@fs.read_binary("\{current}/SKILL.md"), skill_body_v2)
      assert_false(@fs.exists(other))
      assert_eq(library.installed().length(), 1)
    }
  }
}

///|
async test "set_skill_enabled only moves discoverable skill entries" {
  let lib = @fs.tmpdir(prefix="skillmarket-toggle-filter-")
  defer @fs.remove(lib, recursive=true)
  // Unrelated directory with no SKILL.md.
  @fs.mkdir("\{lib}/scripts", recursive=true)
  @fs.write_text(
    "\{lib}/scripts/run.sh",
    "#!/bin/sh\n",
    create_mode=CreateOrTruncate,
  )
  // Unrelated directories and reserved control directories are rejected.
  let library = @skill_library.SkillLibrary(root=lib)
  for bad in ["scripts", ".staging", ".lock"] {
    let failed = try {
      library.set_enabled(bad, enabled=false)
      false
    } catch {
      _ => true
    }
    assert_true(failed)
  }
  assert_true(@fs.exists("\{lib}/scripts/run.sh"))
}

///|
async test "unreadable skill directories surface inspection errors instead of misrouting or hiding upgrades" {
  // TODO: Once `SkillsError` is refactored into structured variants, match the
  // corresponding suberror variants directly instead of asserting on error
  // message substrings.
  // Plain file at the target path is still refused as already existing.
  @async.with_task_group() <| group => {
    guard fake_registry(group) is Some(base) else { return }
    let file_lib = @fs.tmpdir(prefix="skillmarket-plain-file-")
    defer @fs.remove(file_lib, recursive=true)
    @fs.write_text(
      "\{file_lib}/acme-widget",
      "not a directory",
      create_mode=CreateOrTruncate,
    )
    let file_message = install_failure(base, file_lib, "acme/widget")
    assert_true(file_message.contains("already exists"), msg=file_message)

    // POSIX directory traversal permissions are not enforced by chmod on Windows.
    if @async.platform is Windows {
      return
    }
    let disabled_lib = @fs.tmpdir(prefix="skillmarket-disabled-perm-")
    defer @fs.remove(disabled_lib, recursive=true)
    let locked_disabled = "\{disabled_lib}/.disabled/acme-widget"
    @fs.mkdir(locked_disabled, recursive=true)
    @fs.write_text(
      "\{locked_disabled}/SKILL.md",
      "disabled skill",
      create_mode=CreateOrTruncate,
    )
    @fs.chmod(locked_disabled, 0o000)
    defer @async.protect_from_cancel(() => {
      @fs.chmod(locked_disabled, 0o700) catch {
        _ => ()
      }
    })
    // Skip when running with privileges (e.g. root) that bypass mode 0000.
    let denied = try {
      ignore(@fs.exists("\{locked_disabled}/SKILL.md"))
      false
    } catch {
      @os_error.OsError(AccessDenied, ..) => true
      _ => false
    }
    guard denied else { return }
    let disabled_message = install_failure(base, disabled_lib, "acme/widget")
    assert_true(
      disabled_message.contains("cannot inspect skill acme-widget"),
      msg=disabled_message,
    )
    assert_false(@fs.exists("\{disabled_lib}/acme-widget"))

    let upgrade_lib = @fs.tmpdir(prefix="skillmarket-upgrade-perm-")
    defer @fs.remove(upgrade_lib, recursive=true)
    let upgrade_library = @skill_library.SkillLibrary(root=upgrade_lib)
    ignore(
      upgrade_library.install(
        module_name="acme/widget",
        version="1.0.0",
        registry=base,
      ),
    )
    let locked_live = "\{upgrade_lib}/acme-widget"
    @fs.chmod(locked_live, 0o000)
    defer @async.protect_from_cancel(() => {
      @fs.chmod(locked_live, 0o700) catch {
        _ => ()
      }
    })
    let upgrade_message = install_failure(base, upgrade_lib, "acme/widget")
    assert_true(
      upgrade_message.contains("cannot inspect skill acme-widget"),
      msg=upgrade_message,
    )
    assert_false(
      upgrade_message.contains("already exists"),
      msg=upgrade_message,
    )
    let preview_message = try {
      ignore(upgrade_library.read_content("acme-widget"))
      ""
    } catch {
      error => "\{error}"
    }
    assert_true(
      preview_message.contains("cannot read SKILL.md for acme-widget"),
      msg=preview_message,
    )
    assert_false(
      preview_message.contains("has no readable SKILL.md"),
      msg=preview_message,
    )
  }
}
