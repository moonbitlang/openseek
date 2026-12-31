import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";
import { Build, Hosts, parseGitVersion } from "./build.mjs";

test("windows defaults to the unpacked app target", () => {
  assert.deepEqual(new Build("windows", []).parse().targets, ["app"]);
  assert.deepEqual(new Build("windows", ["--release"]).parse().targets, ["app"]);
});

test("windows accepts explicit distribution targets", () => {
  assert.deepEqual(
    new Build("windows", ["--release", "--target", "installer"]).parse().targets,
    ["installer"],
  );
  assert.deepEqual(
    new Build("windows", ["--target", "zip", "--target", "installer"]).parse().targets,
    ["zip", "installer"],
  );
  assert.throws(
    () => new Build("windows", ["--target", "dmg"]).parse(),
    /unsupported windows package target 'dmg'/,
  );
});

test("macos defaults to the unpacked app target", () => {
  assert.deepEqual(new Build("macos", []).parse().targets, ["app"]);
  assert.deepEqual(new Build("macos", ["--release"]).parse().targets, ["app"]);
});

test("windows bundles a verified MinGit archive while other platforms do not", () => {
  assert.equal(Hosts.darwin.git, undefined);
  assert.equal(Hosts.linux.git, undefined);
  const git = Hosts.win32.git;
  assert.ok(git);
  assert.match(git.url, /^https:\/\/github\.com\/git-for-windows\/git\/releases\/download\//);
  assert.match(git.sha, /^[0-9a-f]{64}$/);
  assert.match(git.filename, /^MinGit-.*-64-bit\.zip$/);
  assert.equal(parseGitVersion("git version 2.56.1.windows.2\r\n"), "2.56.1.windows.2");
  assert.equal(parseGitVersion("unexpected output"), null);
});

test("windows signing targets MoonBit365 binaries without re-signing bundled MinGit", async () => {
  const config = JSON.parse(
    await readFile(new URL("../proton.project.json", import.meta.url), "utf8"),
  );
  assert.deepEqual(config.platforms.windows.package.sign.binaries, [
    "seekmoon/bin/**",
    "seekmoon/toolchains/moonbit/**",
  ]);
});
