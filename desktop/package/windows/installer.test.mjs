import assert from "node:assert/strict";
import { spawn, spawnSync } from "node:child_process";
import { once } from "node:events";
import { copyFile, mkdtemp, mkdir, readFile, realpath, rm, writeFile } from "node:fs/promises";
import { existsSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join, parse, resolve } from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";
import { packageWindowsInstaller } from "./installer.mjs";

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
      "-File", script, "-Local", root, "-Registered", registered, "-Selected", selected, "-ResultFile", ini],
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
  const literalTilde = join(root, "customer~2");
  await mkdir(literalTilde);
  ok(migrate(literalTilde));
  await checkDirectory(literalTilde);
  assert.notEqual(migrate(root).status, 0);
  assert.match(migrate(parse(root).root).stderr, /drive or share root/);
});

test("Proton-generated setup migrates data and respects desktop shortcut choices", { skip: process.platform !== "win32" }, async t => {
  const standard = join(process.env["ProgramFiles(x86)"], "NSIS/makensis.exe");
  const compiler = existsSync(standard) ? standard : "makensis";
  if (spawnSync(compiler, ["/VERSION"], { windowsHide: true }).status !== 0) return t.skip("NSIS unavailable");
  const root = await fixtureRoot("moonbit365-nsis-");
  t.after(() => rm(root, { recursive: true, force: true }));
  const local = join(root, "local");
  const state = join(local, "SeekMoon");
  const previous = state + ".proton-previous";
  const shortcut = join(root, "shortcuts");
  const desktop = join(root, "desktop");
  const link = join(desktop, "MoonBit365.lnk");
  const nsh = fileURLToPath(new URL("migration.nsh", import.meta.url));
  // Redirect every OS-owned registry/shortcut/data path before executing the
  // installer fixture. Only the fixture's old host may be considered running.
  const isolated = source => source.replaceAll("$LOCALAPPDATA", local).replaceAll("$SMPROGRAMS", shortcut)
    .replaceAll("$DESKTOP", desktop)
    .replace(/^InstallDirRegKey .+$/gm, "")
    .replace(/^\s*(?:WriteReg(?:Str|DWORD)|DeleteRegKey) .+$/gm, "")
    .replace(/nsExec::Exec 'taskkill [^']+'/g, 'Push 0');
  const include = isolated(await readFile(nsh, "utf8")).replace(/ReadRegStr \$0 HKCU .+/, () => 'StrCpy $0 "$INSTDIR"');
  await writeFile(join(root, "migration.nsh"), include);
  await copyFile(script, join(root, "migration.ps1"));
  await mkdir(shortcut);
  await mkdir(desktop);
  for (const dir of [state, previous]) {
    await mkdir(dir, { recursive: true });
    await writeFile(join(dir, "Uninstall.exe"), "");
    await writeFile(join(dir, "seekmoon.exe"), "");
  }
  await writeFile(join(previous, "auth.json"), "account");
  const config = "proton.project.json";
  await writeFile(join(root, config), JSON.stringify({ package: { output: "dist" } }));
  function run(command, args, options = {}) {
    const result = spawnSync(command, args, { encoding: "utf8", windowsHide: true, ...options });
    assert.equal(result.status, 0, command + ": " + (result.error ?? result.stderr + result.stdout));
    return result;
  }
  await packageWindowsInstaller({
    desktop: root, config, product: "MoonBit365", targets: ["nsis"],
    async build(project, formats) {
      const spec = JSON.parse(await readFile(join(root, project), "utf8"));
      const env = { ...process.env, PATH: dirname(compiler) + ";" + process.env.PATH };
      const manifest = await readFile(new URL("../../app/moon.mod", import.meta.url), "utf8");
      const version = manifest.match(/"moonbit-community\/proton@([^"]+)"/)?.[1];
      assert.ok(version, "desktop/app/moon.mod must pin proton");
      run("moonx", [`moonbit-community/proton_package@${version}`, "--executable", join(process.env.SystemRoot, "System32/whoami.exe"),
        "--product-name", "MoonBit365", "--identifier", "example.invalid.migration-test", "--version", "1.2.3",
        ...formats.flatMap(f => ["--format", f]), "--output", resolve(root, spec.package.output)], { env });
    },
    async run(_, args) {
      const path = args.at(-1);
      const source = isolated(await readFile(path, "utf8")).replace(nsh, () => join(root, "migration.nsh"));
      assert.doesNotMatch(source + include, /\b(?:WriteReg(?:Str|DWORD)|DeleteRegKey|ReadRegStr|InstallDirRegKey|taskkill) |\$(?:SMPROGRAMS|LOCALAPPDATA|DESKTOP)\b/i);
      // Drive the interactive installer through its actual directory and finish pages.
      const automated = source
        .replace("!insertmacro MUI_PAGE_DIRECTORY", "!define MUI_PAGE_CUSTOMFUNCTION_SHOW ClickNext\n$&")
        .replace("!insertmacro MUI_PAGE_FINISH", "!define MUI_PAGE_CUSTOMFUNCTION_SHOW ChooseShortcut\n$&");
      await writeFile(path, automated + `
Function ClickNext
  GetDlgItem $0 $HWNDPARENT 1
  System::Call 'user32::PostMessageW(p r0, i \${BM_CLICK}, p 0, p 0)'
FunctionEnd
Function ChooseShortcut
  ReadEnvStr $0 "QA_UNCHECK_SHORTCUT"
  \${If} $0 == "1"
    \${NSD_Uncheck} $mui.FinishPage.ShowReadme
  \${EndIf}
  Call ClickNext
FunctionEnd
`);
      run(compiler, args);
    },
  });
  const setup = join(root, "dist/moonbit365-setup.exe");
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
  run(setup, ["/D=" + app], { env: { ...process.env, QA_UNCHECK_SHORTCUT: "1" }, timeout: 60000 });
  assert.equal(existsSync(join(app, "moonbit365.exe")), true);
  assert.equal(existsSync(link), false);
  run(setup, ["/D=" + app], { timeout: 60000 });
  const target = run("powershell.exe", ["-NoProfile", "-NonInteractive", "-Command",
    "(New-Object -ComObject WScript.Shell).CreateShortcut($env:QA_LINK).TargetPath"],
  { env: { ...process.env, QA_LINK: link } }).stdout.trim();
  assert.equal(await realpath(target), await realpath(join(app, "moonbit365.exe")));
  run(join(app, "Uninstall.exe"), ["/S", "_?=" + app]);
  assert.equal(existsSync(link), false);
});
