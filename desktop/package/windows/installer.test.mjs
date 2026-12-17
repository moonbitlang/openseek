import assert from "node:assert/strict";
import { spawn, spawnSync } from "node:child_process";
import { once } from "node:events";
import { copyFile, mkdtemp, mkdir, readFile, realpath, rm, writeFile } from "node:fs/promises";
import { existsSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join, parse } from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";

const script = fileURLToPath(new URL("migration.ps1", import.meta.url));

async function fixtureRoot(prefix) {
  return realpath(await mkdtemp(join(process.env.RUNNER_TEMP || tmpdir(), prefix)));
}

test("Windows install migration, conflict handling and retry", { skip: process.platform !== "win32" }, async t => {
  const root = await fixtureRoot("moonbit365 installer ");
  t.after(() => rm(root, { recursive: true, force: true }));
  const state = join(root, "SeekMoon");
  const previous = state + ".proton-previous";
  const ini = join(root, "result.ini");
  async function put(dir, name, value = "") {
    const file = join(dir, name);
    await mkdir(dirname(file), { recursive: true });
    await writeFile(file, value);
  }
  function migrate(selected, extra = {}, registered = state) {
    const env = { ...process.env, ...extra };
    if (!extra.SEEKMOON_STATE_DIR) delete env.SEEKMOON_STATE_DIR;
    return spawnSync("powershell.exe", ["-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass",
      "-File", script, "-Selected", selected, "-Registered", registered, "-Local", root, "-ResultFile", ini],
    { env, encoding: "utf8", windowsHide: true });
  }
  const ok = result => assert.equal(result.status, 0, result.stderr);
  async function checkDirectory(expected) {
    const iniText = await readFile(ini, "utf16le");
    const directory = iniText.match(/^Directory=(.+)$/m)?.[1].trimEnd();
    assert.ok(directory, iniText);
    // The runner can expose the same directory by its DOS short name.
    await mkdir(expected, { recursive: true });
    assert.equal((await realpath(directory)).toLowerCase(), (await realpath(expected)).toLowerCase(),
      'setup selected "' + directory + '", expected "' + expected + '"');
  }
  for (const dir of [state, previous]) {
    await put(dir, "Uninstall.exe");
    await put(dir, "seekmoon.exe");
  }
  await put(previous, "auth.json", "original login");
  await put(previous, "codex/state_5.sqlite-wal", "uncheckpointed");
  await put(previous, "workspaces/chat_0001/chat/.openseek/sessions/a/record", "old chat");
  // Lock a required file after other files have been staged. Setup must fail
  // without installing or publishing a partial profile, and the retry must work.
  const lockScript = [
    "$stream = [IO.File]::Open($env:QA_LOCK, 'Open', 'ReadWrite', 'None')",
    "try { & $env:QA_SCRIPT -Local $env:QA_LOCAL -Registered $env:QA_SELECTED -Selected $env:QA_SELECTED -ResultFile $env:QA_INI } finally { $stream.Dispose() }",
    "exit $LASTEXITCODE",
  ].join("\n");
  const failure = spawnSync("powershell.exe", ["-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-Command", lockScript], {
    encoding: "utf8", windowsHide: true, env: {
      ...process.env, SEEKMOON_STATE_DIR: "", QA_SCRIPT: script, QA_SELECTED: state, QA_LOCAL: root, QA_INI: ini,
      QA_LOCK: join(previous, "codex/state_5.sqlite-wal"),
    },
  });
  assert.notEqual(failure.status, 0);
  await assert.rejects(readFile(join(state, "auth.json")), { code: "ENOENT" });
  ok(migrate(state));
  await checkDirectory(join(root, "Programs/MoonBit365"));
  assert.equal(await readFile(join(state, "auth.json"), "utf8"), "original login");
  assert.equal(await readFile(join(state, "codex/state_5.sqlite-wal"), "utf8"), "uncheckpointed");
  assert.equal(await readFile(join(state, "workspaces/chat_0001/chat/.openseek/sessions/a/record"), "utf8"), "old chat");
  await rm(join(state, "auth.json"));
  ok(migrate(state));
  await assert.rejects(readFile(join(state, "auth.json")), { code: "ENOENT" });
  // The previous installer replaced the whole tree, and the user only
  // opened the successor. Its launch log does not own any other data unit.
  await rm(state, { recursive: true });
  await put(state, "openseek-desktop.log", "opened once");
  await put(previous, "schedules/schedules.json", "a schedule");
  await put(previous, "engine-settings.json", "configured provider");
  ok(migrate(state));
  await assert.rejects(readFile(join(state, "auth.json")), { code: "ENOENT" });
  assert.equal(await readFile(join(state, "schedules/schedules.json"), "utf8"), "a schedule");
  assert.equal(await readFile(join(state, "engine-settings.json"), "utf8"), "configured provider");
  assert.equal(await readFile(join(state, "codex/state_5.sqlite-wal"), "utf8"), "uncheckpointed");
  // Simulate an independently used current profile, including a sign-out.
  await rm(join(state, ".moonbit365-recovered-v1"));
  await put(state, "openseek-desktop.log", "already used");
  await put(state, "codex/state_5.sqlite-wal", "current");
  await put(previous, "codex/sessions/old.jsonl", "thread");
  const custom = join(root, "custom");
  ok(migrate(custom));
  await checkDirectory(custom);
  assert.equal(await readFile(join(state, "codex/sessions/old.jsonl"), "utf8"), "thread");
  assert.equal(await readFile(join(state, "codex/state_5.sqlite-wal"), "utf8"), "current");
  assert.equal(await readFile(join(state, "schedules/schedules.json"), "utf8"), "a schedule");
  assert.equal(await readFile(join(state, "engine-settings.json"), "utf8"), "configured provider");
  await assert.rejects(readFile(join(state, "auth.json")), { code: "ENOENT" });
  const unrelated = join(root, "other");
  await mkdir(unrelated);
  await copyFile(join(process.env.SystemRoot, "System32/ping.exe"), join(unrelated, "moonbit365.exe"));
  const running = spawn(join(unrelated, "moonbit365.exe"), ["-t", "127.0.0.1"], { windowsHide: true, stdio: "ignore" });
  await once(running, "spawn");
  try {
    ok(migrate(custom));
    await put(unrelated, "proton-package.json", JSON.stringify({ identifier: "community.moonbit.proton.openseek-desktop" }));
    assert.match(migrate(custom).stderr, /Quit .*moonbit365.exe/);
  } finally {
    const exited = once(running, "exit");
    running.kill();
    await exited;
  }
  await put(custom, "unrelated", "preserved");
  assert.notEqual(migrate(custom).status, 0);
  ok(migrate(custom, { SEEKMOON_STATE_DIR: join(custom, "profile") }));
  assert.equal(await readFile(join(custom, "unrelated"), "utf8"), "preserved");
  await put(custom, "Uninstall.exe");
  await put(custom, "seekmoon.exe");
  await put(custom, "launcher-specified/state/login", "unchanged");
  ok(migrate(custom, {}, custom));
  await checkDirectory(join(custom, "MoonBit365"));
  assert.equal(await readFile(join(custom, "launcher-specified/state/login"), "utf8"), "unchanged");
  await put(custom, "MoonBit365/foreign", "occupied");
  assert.notEqual(migrate(custom, {}, custom).status, 0);
  const managed = join(custom, "MoonBit365");
  await put(managed, ".proton-install", "community.moonbit.proton.openseek-desktop");
  ok(migrate(custom, {}, custom));
  await checkDirectory(managed);
  await put(managed, "Uninstall.exe");
  await put(managed, "moonbit365.exe");
  ok(migrate(managed, {}, managed));
  await checkDirectory(managed);
  const literalTilde = join(root, "customer~2");
  await mkdir(literalTilde);
  ok(migrate(literalTilde));
  await checkDirectory(literalTilde);
  assert.notEqual(migrate(root).status, 0);
  assert.match(migrate(parse(root).root).stderr, /drive or share root/);
});

test("Silent setup migrates data and leaves the desktop shortcut absent across updates", { skip: process.platform !== "win32" }, async t => {
  const standard = join(process.env["ProgramFiles(x86)"], "NSIS/makensis.exe");
  const whereResult = existsSync(standard)
    ? null
    : spawnSync("where.exe", ["makensis.exe"], { encoding: "utf8", windowsHide: true });
  const compiler = existsSync(standard)
    ? standard
    : whereResult?.status === 0
      ? whereResult.stdout.split(/\r?\n/).map(line => line.trim()).find(Boolean)
      : null;
  if (!compiler || spawnSync(compiler, ["/VERSION"], { windowsHide: true }).status !== 0) {
    return t.skip("NSIS unavailable");
  }
  const root = await fixtureRoot("moonbit365-nsis-");
  t.after(() => rm(root, { recursive: true, force: true }));
  const local = join(root, "local");
  const state = join(local, "SeekMoon");
  const previous = state + ".proton-previous";
  const shortcut = join(root, "shortcuts");
  const desktop = join(root, "desktop");
  const link = join(desktop, "MoonBit365.lnk");
  const nsh = fileURLToPath(new URL("migration.nsh", import.meta.url));
  const nsisQuote = value => value.replaceAll("$", "$$");
  // Redirect every OS-owned registry/shortcut/data path before executing the
  // installer fixture. Only the fixture's old host may be considered running.
  const isolated = source => source
    .replaceAll("$LOCALAPPDATA", () => nsisQuote(local))
    .replaceAll("$SMPROGRAMS", () => nsisQuote(shortcut))
    .replaceAll("$DESKTOP", () => nsisQuote(desktop))
    .replace(/^InstallDirRegKey .+$/gm, "")
    .replace(/^\s*(?:WriteReg(?:Str|DWORD)|DeleteRegKey) .+$/gm, "")
    .replace(/^(\s*)ReadRegStr (\$\w+) SHCTX .+$/gm, '$1StrCpy $2 ""');
  const include = isolated(await readFile(nsh, "utf8")).replace(/ReadRegStr \$0 HKCU .+/, () => 'StrCpy $0 "$INSTDIR"');
  const includeFile = join(root, "migration.nsh");
  await writeFile(includeFile, include);
  await copyFile(script, join(root, "migration.ps1"));
  await mkdir(shortcut);
  await mkdir(desktop);
  for (const dir of [state, previous]) {
    await mkdir(dir, { recursive: true });
    await writeFile(join(dir, "Uninstall.exe"), "");
    await writeFile(join(dir, "seekmoon.exe"), "");
  }
  await writeFile(join(previous, "auth.json"), "account");
  function run(command, args, options = {}) {
    const result = spawnSync(command, args, { encoding: "utf8", windowsHide: true, ...options });
    assert.equal(result.status, 0, command + ": " + (result.error ?? result.stderr + result.stdout));
    return result;
  }

  // Intercept Proton's internal `makensis` call so the generated NSIS script
  // operates exclusively on fixture directories without touching host registry
  // keys or Start Menu/Desktop shortcuts.
  const shimDir = join(root, "bin");
  await mkdir(shimDir);
  const shimScript = join(root, "isolate-makensis.mjs");
  const isolatedMarker = join(root, "makensis-isolated.ok");
  await writeFile(shimScript, [
    'import assert from "node:assert/strict";',
    'import { spawnSync } from "node:child_process";',
    'import { readFile, writeFile } from "node:fs/promises";',
    `const compiler = ${JSON.stringify(compiler)};`,
    `const localDir = ${JSON.stringify(local)};`,
    `const shortcutDir = ${JSON.stringify(shortcut)};`,
    `const desktopDir = ${JSON.stringify(desktop)};`,
    `const includePath = ${JSON.stringify(includeFile)};`,
    `const markerPath = ${JSON.stringify(isolatedMarker)};`,
    'const args = (process.argv[2] || "").split(",").filter(Boolean).map(p => Buffer.from(p, "base64").toString("utf8"));',
    'const path = args.at(-1);',
    'const q = v => v.replaceAll("$", "$$");',
    'const isolate = s => s',
    '  .replaceAll("$LOCALAPPDATA", () => q(localDir))',
    '  .replaceAll("$SMPROGRAMS", () => q(shortcutDir))',
    '  .replaceAll("$DESKTOP", () => q(desktopDir))',
    '  .replace(/^InstallDirRegKey .+$/gm, "")',
    '  .replace(/^\\s*(?:WriteReg(?:Str|DWORD)|DeleteRegKey) .+$/gm, "")',
    '  .replace(/^(\\s*)ReadRegStr (\\$\\w+) SHCTX .+$/gm, \'$1StrCpy $2 ""\');',
    'const source = isolate(await readFile(path, "utf8"));',
    'const include = await readFile(includePath, "utf8");',
    'assert.doesNotMatch(source + include, /\\b(?:WriteReg(?:Str|DWORD)|DeleteRegKey|ReadRegStr|InstallDirRegKey|taskkill) |\\$(?:SMPROGRAMS|LOCALAPPDATA|DESKTOP)\\b/i);',
    'await writeFile(path, source);',
    'await writeFile(markerPath, "ok");',
    'const res = spawnSync(compiler, args, { stdio: "inherit", windowsHide: true });',
    'process.exit(res.status ?? 1);',
  ].join("\n"));
  const csLiteral = value => `"${value.replaceAll("\\", "\\\\").replaceAll('"', '\\"')}"`;
  const csharp = [
    "using System;",
    "using System.Diagnostics;",
    "using System.Text;",
    "public class Program {",
    "  public static int Main(string[] args) {",
    "    var encoded = new string[args.Length];",
    "    for (int i = 0; i < args.Length; i++) encoded[i] = Convert.ToBase64String(Encoding.UTF8.GetBytes(args[i]));",
    `    var psi = new ProcessStartInfo(${csLiteral(process.execPath)});`,
    "    psi.UseShellExecute = false;",
    `    psi.Arguments = "\\"" + ${csLiteral(shimScript)} + "\\" " + string.Join(",", encoded);`,
    "    using (var p = Process.Start(psi)) { p.WaitForExit(); return p.ExitCode; }",
    "  }",
    "}",
  ].join("\n");
  run("powershell.exe", [
    "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-Command",
    "Add-Type -OutputAssembly $env:QA_SHIM_EXE -OutputType ConsoleApplication -TypeDefinition $env:QA_SHIM_CS",
  ], {
    env: {
      ...process.env,
      QA_SHIM_EXE: join(shimDir, "makensis.exe"),
      QA_SHIM_CS: csharp,
    },
  });

  const manifest = await readFile(new URL("../../app/moon.mod", import.meta.url), "utf8");
  const version = manifest.match(/"moonbit-community\/proton@([^"]+)"/)?.[1];
  assert.ok(version, "desktop/app/moon.mod must pin proton");
  const distDir = join(root, "dist");
  run("moonx", [
    `moonbit-community/proton_package@${version}`,
    "--executable", join(process.env.SystemRoot, "System32/whoami.exe"),
    "--product-name", "MoonBit365",
    "--identifier", "example.invalid.migration-test",
    "--version", "1.2.3",
    "--format", "nsis",
    "--nsis-include", includeFile,
    "--output", distDir,
  ], {
    env: {
      ...process.env,
      PATH: shimDir + ";" + dirname(compiler) + ";" + process.env.PATH,
    },
  });
  assert.equal(existsSync(isolatedMarker), true);

  const setup = join(distDir, "moonbit365-setup.exe");
  run(setup, ["/S", "/D=" + state]);
  const app = join(local, "Programs/MoonBit365");
  assert.equal(existsSync(join(app, "moonbit365.exe")), true);
  assert.equal(existsSync(link), false);
  assert.equal(await readFile(join(state, "auth.json"), "utf8"), "account");
  assert.equal(existsSync(join(state, "Uninstall.exe")), false);
  assert.equal(await readFile(join(previous, "auth.json"), "utf8"), "account");
  const update = join(root, "update.exe");
  await copyFile(setup, update);
  const exited = run("whoami.exe", []);
  run(update, ["/S", "/PROTON-UPDATE=1", "/PROTON-PID=" + exited.pid, "/PROTON-CREATED=0", "/D=" + app]);
  assert.equal(existsSync(link), false);
  assert.equal(existsSync(join(app + ".proton-previous", "moonbit365.exe")), true);
  assert.equal(await readFile(join(state, "auth.json"), "utf8"), "account");
});
