import assert from "node:assert/strict";
import { mkdir, mkdtemp, readFile, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import test from "node:test";
import { ShareHashFile, stageDesktopShare, stageResources, stageWebAssetTree } from "./resources.mjs";
import { Build } from "./build.mjs";

test("release web assets omit nested source maps and keep runtime files and PDF CMaps", async t => {
  const temp = await mkdtemp(join(tmpdir(), "openseek-web-assets-"));
  t.after(() => rm(temp, { recursive: true, force: true }));
  const source = join(temp, "source");
  const runtime = ["chunks/diagram.mjs", "web/pdf_viewer.mjs", "cmaps/sample.bcmap", "LICENSE"];
  const maps = ["chunks/diagram.mjs.map", "web/pdf_viewer.mjs.map"];
  for (const dir of ["chunks", "web", "cmaps"]) await mkdir(join(source, dir), { recursive: true });
  for (const name of [...runtime, ...maps]) await writeFile(join(source, name), name);

  const release = join(temp, "release");
  const debug = join(temp, "debug");
  await stageWebAssetTree(source, release, "release");
  await stageWebAssetTree(source, debug, "debug");
  for (const name of runtime) assert.equal(await readFile(join(release, name), "utf8"), name);
  for (const name of maps) {
    await assert.rejects(readFile(join(release, name)), { code: "ENOENT" });
    assert.equal(await readFile(join(debug, name), "utf8"), name);
  }
});

test("package checked-in docs and workflows; edits change the resource snapshot", async () => {
  const temp = await mkdtemp(join(tmpdir(), "openseek-resources-"));
  try {
    const source = fileURLToPath(new URL("../../share/", import.meta.url));
    const staged = join(temp, "share");
    const hash = await stageResources(source, staged);
    for (const path of [
      "doc/moonbit/index.md",
      "doc/moonbit.commit",
      "workflow/read.mbtx",
      "workflow/review.mbtx",
      "skills/moonbitlang-typst/SKILL.md",
      "skills/moonbitlang-typst/.mooncakes.json",
      "skills/moonbitlang-office-cli/SKILL.md",
      "skills/moonbitlang-office-cli/references/office-pdf.md",
      "skills/moonbitlang-office-cli/references/office-pptx.md",
      "skills/moonbitlang-office-cli/.mooncakes.json",
      "skills/moonbit-community-proton/SKILL.md",
      "skills/moonbit-community-proton/.mooncakes.json",
      "skills/moonbit-community-three/SKILL.md",
      "skills/moonbit-community-three/.mooncakes.json",
    ]) {
      assert.deepEqual(await readFile(join(staged, path)), await readFile(join(source, path)));
    }
    assert.equal(hash, await stageResources(staged, join(temp, "copy")));
    await writeFile(join(staged, "doc/moonbit/index.md"), "updated docs");
    const docsHash = await stageResources(staged, join(temp, "updated-docs"));
    assert.notEqual(docsHash, hash);
    await writeFile(join(staged, "workflow/read.mbtx"), "updated workflow");
    const workflowHash = await stageResources(staged, join(temp, "updated-workflow"));
    assert.notEqual(workflowHash, docsHash);
    await writeFile(join(staged, "skills/moonbitlang-typst/SKILL.md"), "updated typst skill");
    assert.notEqual(await stageResources(staged, join(temp, "updated-skill")), workflowHash);

    await writeFile(join(staged, "skills/moonbitlang-typst/mcp.json"), "{}");
    await assert.rejects(stageResources(staged, join(temp, "extra-mcp")), /Unexpected file/);
    await rm(join(staged, "skills/moonbitlang-typst/mcp.json"));

    const originalSidecar = await readFile(join(staged, "skills/moonbitlang-typst/.mooncakes.json"));
    await writeFile(join(staged, "skills/moonbitlang-typst/.mooncakes.json"), "{broken");
    await assert.rejects(stageResources(staged, join(temp, "bad-sidecar")), /Invalid JSON/);
    await writeFile(
      join(staged, "skills/moonbitlang-typst/.mooncakes.json"),
      JSON.stringify({ kind: "standalone", module: "other/typst", version: "0.1.18" }),
    );
    await assert.rejects(stageResources(staged, join(temp, "wrong-sidecar")), /Unexpected metadata/);
    await writeFile(join(staged, "skills/moonbitlang-typst/.mooncakes.json"), originalSidecar);

    await rm(join(staged, "skills/moonbitlang-office-cli/references/office-pdf.md"));
    await assert.rejects(stageResources(staged, join(temp, "missing-ref")), { code: "ENOENT" });

    await rm(join(staged, "doc/moonbit/index.md"));
    await assert.rejects(stageResources(staged, join(temp, "incomplete")), { code: "ENOENT" });
  } finally {
    await rm(temp, { recursive: true, force: true });
  }
});

test("stageDesktopShare stamps hash and bundles OpenSeek-LICENSE", async () => {
  const temp = await mkdtemp(join(tmpdir(), "openseek-desktop-share-"));
  try {
    const source = fileURLToPath(new URL("../../share/", import.meta.url));
    const license = fileURLToPath(new URL("../../LICENSE", import.meta.url));
    const staged = join(temp, "share");
    const hash = await stageDesktopShare(source, license, staged);
    assert.match(hash, /^[0-9a-f]{64}$/);
    assert.equal((await readFile(join(staged, ShareHashFile), "utf8")).trim(), hash);
    assert.deepEqual(
      await readFile(join(staged, "licenses/OpenSeek-LICENSE")),
      await readFile(license),
    );
    const altLicense = join(temp, "ALT-LICENSE");
    await writeFile(altLicense, "different license");
    const altHash = await stageDesktopShare(source, altLicense, join(temp, "share-alt"));
    assert.notEqual(altHash, hash);
  } finally {
    await rm(temp, { recursive: true, force: true });
  }
});

test("Windows build parser accepts --sign and desktop stage enables frontend minification for release", async t => {
  const winParsed = new Build("windows", ["--release", "--target", "installer", "--sign"]).parse();
  assert.equal(winParsed.release, true);
  assert.equal(winParsed.sign, true);
  assert.deepEqual(winParsed.targets, ["installer"]);

  const macParsed = new Build("macos", ["--release", "--target", "dmg", "--sign", "Developer ID Application: Example"]).parse();
  assert.equal(macParsed.sign, "Developer ID Application: Example");

  const temp = await mkdtemp(join(tmpdir(), "openseek-build-stage-"));
  t.after(() => rm(temp, { recursive: true, force: true }));
  const desktopDir = join(temp, "desktop");
  const repoDir = temp;
  await mkdir(join(desktopDir, "skills"), { recursive: true });
  await mkdir(join(repoDir, "web"), { recursive: true });
  await writeFile(join(repoDir, "web/index.html"), "<!doctype html>");
  await writeFile(join(repoDir, "LICENSE"), "Apache-2.0\n");
  for (const profile of ["debug", "release"]) {
    const vizDir = join(repoDir, `_build/js/${profile}/build/moonbitlang/openseek-viz-app`);
    await mkdir(vizDir, { recursive: true });
    await writeFile(join(vizDir, "openseek-viz-app.js"), "// viz");
  }
  const enginePath = join(temp, "engine-fixture.bin");
  // Minimal valid PE header stub so Windows GUI subsystem patching succeeds on win32 too.
  const peStub = Buffer.alloc(256, 0);
  peStub[0] = 0x4d;
  peStub[1] = 0x5a;
  peStub.writeUInt32LE(0x80, 0x3c);
  peStub.write("PE\0\0", 0x80, "ascii");
  peStub.writeUInt16LE(0xe0, 0x80 + 20);
  peStub.writeUInt16LE(3, 0x80 + 24 + 68);
  await writeFile(enginePath, peStub);
  const seedDir = join(temp, "seed");
  await mkdir(seedDir, { recursive: true });

  const realShare = fileURLToPath(new URL("../../share/", import.meta.url));
  // Link or copy real share into temp repoDir so stageDesktopShare runs cleanly.
  const { cp } = await import("node:fs/promises");
  await cp(realShare, join(repoDir, "share"), {
    recursive: true,
    filter: p => !p.split(/[\\/]/).includes("_build"),
  });

  const stageCalls = [];
  for (const profile of ["debug", "release"]) {
    const builder = new Build("linux", []);
    builder.desktop = desktopDir;
    builder.repo = repoDir;
    builder.command = "windows";
    builder.host = { command: "windows", platform: "windows-x64", moonbit: "windows-x86_64" };
    builder.stageFrontend = async (output, prof, minify = false) => {
      stageCalls.push({ profile: prof, minify });
      await mkdir(output, { recursive: true });
    };
    await builder.stage(profile, enginePath, { seed: seedDir });
  }
  assert.deepEqual(stageCalls, [
    { profile: "debug", minify: false },
    { profile: "release", minify: true },
  ]);
  const patched = await readFile(join(desktopDir, "seekmoon/bin/openseek.exe"));
  assert.equal(patched.readUInt16LE(0x80 + 24 + 68), 2);
});
