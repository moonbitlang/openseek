import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { mkdtemp, readFile, rm, stat } from "node:fs/promises";
import { existsSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import test from "node:test";

test("Proton packages the Windows NSIS installer", { skip: process.platform !== "win32" }, async t => {
  const standard = join(process.env["ProgramFiles(x86)"], "NSIS/makensis.exe");
  const compiler = existsSync(standard) ? standard : "makensis";
  if (spawnSync(compiler, ["/VERSION"], { windowsHide: true }).status !== 0) return t.skip("NSIS unavailable");
  const root = await mkdtemp(join(process.env.RUNNER_TEMP || tmpdir(), "moonbit365-nsis-"));
  t.after(() => rm(root, { recursive: true, force: true }));
  const manifest = await readFile(new URL("../../app/moon.mod", import.meta.url), "utf8");
  const version = manifest.match(/"moonbit-community\/proton@([^"]+)"/)?.[1];
  assert.ok(version, "desktop/app/moon.mod must pin proton");
  const dist = join(root, "dist");
  const env = existsSync(standard) ? { ...process.env, PATH: dirname(standard) + ";" + process.env.PATH } : process.env;
  const result = spawnSync("moonx", [
    `moonbit-community/proton_package@${version}`,
    "--executable", join(process.env.SystemRoot, "System32/whoami.exe"),
    "--product-name", "MoonBit365",
    "--identifier", "example.invalid.installer-test",
    "--version", "1.2.3",
    "--format", "nsis",
    "--output", dist,
  ], { encoding: "utf8", windowsHide: true, env });
  assert.equal(result.status, 0, result.error ?? result.stderr + result.stdout);
  const info = await stat(join(dist, "moonbit365-setup.exe"));
  assert.equal(info.isFile() && info.size > 0, true);
});
