// Runs once per fresh, disposable Windows profile. The release workflow builds
// the signed A/B packages; the desktop's own UI downloads and launches B.
import assert from "node:assert/strict";
import { spawn, execFileSync } from "node:child_process";
import { once } from "node:events";
import { existsSync, createReadStream } from "node:fs";
import { access, mkdir, mkdtemp, readFile, realpath, stat, writeFile } from "node:fs/promises";
import { createServer } from "node:https";
import { homedir, tmpdir } from "node:os";
import { basename, dirname, join, resolve } from "node:path";
import { setTimeout as delay } from "node:timers/promises";
import { chromium } from "@playwright/test";

const [lane, directory] = process.argv.slice(2);
assert.ok(lane === "default" || lane === "custom", "usage: windows-update.mjs <default|custom> <artifact-directory>");
assert.ok(directory, "missing artifact directory");
assert.equal(process.platform, "win32");
const hosted = process.env.GITHUB_ACTIONS === "true" && /^win/i.test(process.env.ImageOS ?? "") && process.env.RUNNER_TEMP;
assert.ok(hosted || process.env.OPENSEEK_DISPOSABLE_WINDOWS_UPDATE_TEST === "1", "Requires a disposable Windows test account");
assert.ok(!process.env.SEEKMOON_STATE_DIR, "This scenario tests the default user data location");
const artifacts = resolve(directory);
const data = join(process.env.LOCALAPPDATA, "SeekMoon");
const registry = join(homedir(), ".openseek", "workspaces.json");
const regPath = "HKCU:\\Software\\community.moonbit.proton.openseek-desktop";
const testDir = await realpath(await mkdtemp(join(process.env.RUNNER_TEMP || tmpdir(), "openseek-update-e2e-")));
const linked = join(data, "codex", "worktrees", "update-test");
const project = join(data, "workspaces", "update-test");
const session = "update-test";
const message = "Conversation from the legacy Windows installation";
const transcript = join(project, ".openseek", "sessions", session, `openseek_session-${session}.jsonl`);
const credential = { token: "ts_disposable_update_fixture", user: { user_id: "test", login: "update-fixture", avatar_url: "" } };
const debugPort = 19422;

function powershell(code, env = {}) {
  return execFileSync("powershell.exe", ["-NoProfile", "-NonInteractive", "-Command", "$ErrorActionPreference='Stop'\n" + code],
    { env: { ...process.env, ...env }, windowsHide: true, encoding: "utf8", timeout: 15 * 60_000 }).trim();
}

function installedDir() {
  return powershell('if(Test-Path -LiteralPath $env:E2E_REG){(Get-ItemProperty -LiteralPath $env:E2E_REG).InstallDir}',
    { E2E_REG: regPath });
}

function git(cwd, ...args) {
  return execFileSync("git", ["-C", cwd, ...args], { encoding: "utf8", windowsHide: true }).trim();
}

async function poll(description, check, timeout = 90_000) {
  const end = Date.now() + timeout;
  let last;
  while (Date.now() < end) {
    try {
      const result = await check();
      if (result) return result;
    } catch (error) { last = error; }
    await delay(500);
  }
  throw new Error(`Timed out waiting for ${description}`, { cause: last });
}

function install(file, dest) {
  // NSIS requires its unquoted /D argument to be last; this is the raw
  // command line passed to Windows, including spaces in the custom location.
  return Number(powershell(`
    $info = [Diagnostics.ProcessStartInfo]::new()
    $info.FileName = $env:E2E_SETUP
    $info.Arguments = '/S'
    if ($env:E2E_DEST) { $info.Arguments += ' /D=' + $env:E2E_DEST }
    $info.UseShellExecute = $false
    $proc = [Diagnostics.Process]::Start($info)
    if (!$proc.WaitForExit(840000)) { throw 'Setup did not finish' }
    $proc.ExitCode
  `, { E2E_SETUP: join(artifacts, file), E2E_DEST: dest ?? "" }));
}

function appProcesses(exe) {
  return powershell(`
    Get-Process -Name ([IO.Path]::GetFileNameWithoutExtension($env:E2E_EXE)) -ErrorAction SilentlyContinue |
      Where-Object { $_.Path -eq $env:E2E_EXE } | ForEach-Object { $_.Id }
    # The last process exiting is the successful end of closeApp's poll.
    exit 0
  `, { E2E_EXE: exe }).split(/\s+/).filter(Boolean).map(Number);
}

function startApp(exe) {
  const child = spawn(exe, [], { cwd: dirname(exe), windowsHide: true, stdio: "ignore",
    env: { ...process.env, PROTON_REMOTE_DEBUGGING_PORT: String(debugPort) } });
  child.unref();
}

async function connect(exe, version) {
  // An NSIS restart via Explorer can have a fresh environment. In that case,
  // discover the CDP listener opened by the relaunched application itself.
  const ports = new Set([debugPort]);
  let attempts = 0;
  return poll(`running ${basename(exe)} ${version} and its renderer`, async () => {
    if (++attempts % 6 === 0) {
      const pids = appProcesses(exe);
      if (pids.length) {
        const output = powershell('Get-NetTCPConnection -State Listen | Where-Object { ($env:E2E_PIDS -split ",") -contains [string]$_.OwningProcess } | ForEach-Object { $_.LocalPort }',
          { E2E_PIDS: pids.join(",") });
        for (const port of output.split(/\s+/).filter(Boolean)) ports.add(Number(port));
      }
    }
    for (const port of ports) {
      const endpoint = `http://127.0.0.1:${port}`;
      let browser;
      try {
        const listing = await fetch(endpoint + "/json/version", { signal: AbortSignal.timeout(1000) });
        if (!listing.ok || !(await listing.json()).webSocketDebuggerUrl) continue;
        browser = await chromium.connectOverCDP(endpoint, { timeout: 5000 });
        for (const page of browser.contexts().flatMap(context => context.pages())) {
          const info = await page.evaluate(async () => globalThis.__MoonBit__?.openseek?.["app.info"]?.({}));
          if (info?.version === version) {
            console.log("Connected to installed desktop", version, exe);
            page.setDefaultTimeout(120_000);
            return { browser, page };
          }
        }
      } catch { /* CEF may publish its listener before bridge attachment. */ }
      if (browser) await browser.close();
    }
    return null;
  }, 180_000);
}

function op(page, name, payload = {}) {
  return page.evaluate(([name, payload]) => globalThis.__MoonBit__.openseek[name](payload), [name, payload]);
}

async function seed() {
  await mkdir(dirname(transcript), { recursive: true });
  await writeFile(transcript, [
    { version: 1, id: session, system_prompt: "" },
    { sequence: 1, ts: 1781144351123, item: { kind: "user", payload: { content: message } } },
  ].map(record => JSON.stringify(record)).join("\n") + "\n");
  await mkdir(dirname(registry), { recursive: true });
  await writeFile(registry, JSON.stringify({ initialized: true, workspaces: [project.replaceAll("\\", "/")] }));
  await writeFile(join(data, "auth.json"), JSON.stringify({
    version: 2, server_url: "https://seekmoon.moonbitlang.com", account: credential,
  }));
  await writeFile(join(data, "ui-language.json"), JSON.stringify({ language: "en" }));
  await writeFile(join(data, "engine-settings.json"), JSON.stringify({
    version: 3, provider: "deepseek", providers: { deepseek: { api_key: "fixture-not-a-real-key" } },
  }));
  // Keep the checkout's administrative metadata outside the data tree. If
  // migration silently changes its absolute path, Git's backpointer breaks.
  const original = join(testDir, "original");
  await mkdir(original);
  git(original, "init", "-q");
  await writeFile(join(original, "tracked"), "committed\n");
  git(original, "add", "tracked");
  git(original, "-c", "user.email=fixture@example.invalid", "-c", "user.name=Fixture", "commit", "-qm", "fixture");
  await mkdir(dirname(linked), { recursive: true });
  git(original, "worktree", "add", "--detach", linked, "HEAD");
  await writeFile(join(linked, "tracked"), "uncommitted Windows update fixture\n");
}

async function checkData(page, language) {
  assert.equal((await op(page, "app.language_get")).language, language);
  assert.deepEqual((await op(page, "account.session")).session, credential);
  const settings = await op(page, "settings.get");
  assert.equal(settings.provider, "deepseek");
  assert.equal(settings.providers.deepseek.has_api_key, true);
  const { groups } = await op(page, "session.list");
  const group = groups.find(group => group.sessions.some(row => row.id === session));
  assert.ok(group, "The app must list the migrated conversation");
  const snapshot = await op(page, "session.snapshot", { session, workspace: group.workspace, title: session, archived: false });
  assert.ok(snapshot.json.includes(message), "The app must read the original conversation content");
  assert.equal(git(linked, "status", "--porcelain").trim(), "M tracked");
  assert.equal(git(linked, "show", "HEAD:tracked"), "committed");
  assert.equal(await readFile(join(linked, "tracked"), "utf8"), "uncommitted Windows update fixture\n");
  const backpointer = await readFile(join(git(linked, "rev-parse", "--absolute-git-dir"), "gitdir"), "utf8");
  assert.equal(resolve(backpointer.trim()).toLowerCase(), join(linked, ".git").toLowerCase());
}

async function failLockedCopy() {
  const parked = transcript.replace(data, data + ".proton-previous");
  await access(parked);
  const lock = spawn("powershell.exe", ["-NoProfile", "-NonInteractive", "-Command",
    "$ErrorActionPreference='Stop'; $f=[IO.File]::Open($env:E2E_LOCK,'Open','Read','None'); [Console]::WriteLine('locked'); [Console]::ReadLine() | Out-Null; $f.Dispose()"],
    { windowsHide: true, stdio: ["pipe", "pipe", "inherit"], env: { ...process.env, E2E_LOCK: parked } });
  const ended = once(lock, "exit");
  try {
    const ready = await Promise.race([once(lock.stdout, "data").then(([chunk]) => chunk.toString().trim()), ended.then(() => "closed")]);
    assert.equal(ready, "locked");
    assert.notEqual(install("a.exe"), 0, "locked source must abort setup");
    assert.equal(resolve(installedDir()).toLowerCase(), data.toLowerCase());
    assert.ok(existsSync(join(data, "moonbit365.exe")), "old application remains launchable");
  } finally {
    lock.stdin.end("\n");
    await ended;
  }
  assert.ok((await readFile(parked, "utf8")).includes(message));
}

const serverState = { mode: "invalid-manifest", downloads: 0 };
async function updateServer() {
  const port = 18443;
  const server = createServer({ cert: await readFile(join(artifacts, "localhost.crt")), key: await readFile(join(artifacts, "localhost.key")) });
  server.on("request", async (req, res) => {
    try {
      if (req.url === "/b.exe") {
        serverState.downloads++;
        const path = join(artifacts, "b.exe");
        res.writeHead(200, { "content-length": (await stat(path)).size });
        const source = createReadStream(path);
        res.on("close", () => source.destroy());
        source.on("error", error => res.destroy(error)).pipe(res);
        return;
      }
      if (req.url !== "/windows-update.json" && req.url !== "/windows-update.json.sig") {
        res.writeHead(404).end();
        return;
      }
      const sig = req.url.endsWith(".sig");
      const file = (serverState.mode === "invalid-artifact" ? "bad-artifact.json" : "windows-update.json") + (sig ? ".sig" : "");
      const bytes = await readFile(join(artifacts, file));
      res.setHeader("cache-control", "no-store");
      res.end(sig && serverState.mode === "invalid-manifest" ? "00" : bytes);
    } catch (error) { res.destroy(error); }
  });
  server.listen(port, "127.0.0.1");
  await once(server, "listening");
  return server;
}

async function closeApp(connection, exe) {
  await op(connection.page, "app.close_window").catch(() => {});
  await poll("desktop process exit", () => appProcesses(exe).length === 0);
  await connection.browser.close();
}

async function exercise() {
  const custom = lane === "custom" ? join(testDir, "Custom install") : undefined;
  for (const path of [data, data + ".proton-next", data + ".proton-previous", registry,
    join(process.env.LOCALAPPDATA, "Programs", "MoonBit365"), join(process.env.LOCALAPPDATA, "MoonBit365")]) {
    assert.ok(!existsSync(path), `Profile is already in use: ${path}`);
  }
  assert.equal(installedDir(), "", "Profile already has a registered installation");
  for (const name of ["old.exe", "a.exe", "b.exe", "windows-update.json", "windows-update.json.sig",
    "bad-artifact.json", "bad-artifact.json.sig", ...(custom ? [] : ["renamed.exe"])]) await access(join(artifacts, name));
  assert.equal(install("old.exe", custom), 0);
  const oldDir = installedDir();
  assert.equal(resolve(oldDir).toLowerCase(), (custom ?? data).toLowerCase());
  const customNotes = custom && join(custom, "project-notes.txt");
  if (customNotes) await writeFile(customNotes, "User file in the custom installation directory");
  const oldExe = join(oldDir, "seekmoon.exe");
  await seed();
  startApp(oldExe);
  const old = await connect(oldExe, "0.2.68");
  await checkData(old.page, "en");
  await closeApp(old, oldExe);
  if (!custom) {
    assert.equal(install("renamed.exe"), 0);
    await failLockedCopy();
  }
  assert.equal(install("a.exe"), 0);
  const appDir = installedDir();
  const expected = custom ? join(custom, "MoonBit365") : join(process.env.LOCALAPPDATA, "Programs", "MoonBit365");
  assert.equal(resolve(appDir).toLowerCase(), expected.toLowerCase());
  const exe = join(appDir, "moonbit365.exe");
  startApp(exe);
  const a = await connect(exe, "1.0.1");
  await checkData(a.page, "en");
  await a.page.getByRole("button", { name: "Settings", exact: true }).click();
  await a.page.locator("#settings-tab-system").click();
  const check = a.page.getByRole("button", { name: "Check for updates", exact: true });
  await check.click();
  await a.page.locator(".update-status.update-error").filter({ hasText: /not signed by a trusted key/i }).waitFor();
  assert.equal(serverState.downloads, 0, "an untrusted manifest must never start an installer download");
  serverState.mode = "invalid-artifact";
  await check.click();
  const retry = a.page.getByRole("button", { name: "Update to 1.0.2", exact: true });
  await retry.waitFor();
  assert.ok(serverState.downloads > 0);
  assert.equal((await op(a.page, "app.info")).version, "1.0.1");
  assert.equal(await a.page.getByRole("button", { name: "Restart to install 1.0.2" }).count(), 0);
  serverState.mode = "valid";
  await retry.click();
  const restart = a.page.getByRole("button", { name: "Restart to install 1.0.2", exact: true });
  await restart.waitFor({ timeout: 300_000 });
  // Change a durable preference after migration. B must observe A's new value,
  // including while the previous legacy state still exists on disk.
  await op(a.page, "app.language_set", { language: "es" });
  const disconnected = once(a.browser, "disconnected", { signal: AbortSignal.timeout(180_000) });
  await restart.click();
  await disconnected;
  // No manual launch here: connecting proves NSIS started the new app.
  const b = await connect(exe, "1.0.2");
  await checkData(b.page, "es");
  if (customNotes) assert.equal(await readFile(customNotes, "utf8"), "User file in the custom installation directory");
  assert.equal(resolve(installedDir()).toLowerCase(), appDir.toLowerCase());
  await closeApp(b, exe);
  console.log(`Verified real Windows upgrade (${lane}), signature rejection, retry, restart and retained user data.`);
}

const server = await updateServer();
try {
  await exercise();
} finally {
  server.closeAllConnections();
  await new Promise(resolve => server.close(resolve));
}
