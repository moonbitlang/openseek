import assert from "node:assert/strict";
import { createHash, generateKeyPairSync, sign } from "node:crypto";
import { readFileSync, writeFileSync } from "node:fs";
import fs from "node:fs/promises";
import { createServer } from "node:http";
import { syncBuiltinESMExports } from "node:module";
import { tmpdir } from "node:os";
import { basename, join } from "node:path";
import { test } from "node:test";
import { Release } from "./release.mjs";
import { signWindowsUpdate, windowsManifest, windowsSignature } from "./windows-update.mjs";

async function server(t, respond) {
  const server = createServer(respond);
  await new Promise(resolve => server.listen(0, "127.0.0.1", resolve));
  t.after(async () => {
    server.closeAllConnections();
    await new Promise(resolve => server.close(resolve));
  });
  return `http://127.0.0.1:${server.address().port}`;
}

test("release verification reads a successful JSON response", async t => {
  let requests = 0;
  const url = await server(t, (_request, response) => {
    requests++;
    response.writeHead(200, { "content-type": "application/json" });
    response.end(JSON.stringify({ version: "0.1.9" }));
  });
  const release = new Release();
  t.mock.method(release, "apiOrigin", () => url);
  assert.deepEqual(await release.fetchJson("/latest.json", { auth: false }), { version: "0.1.9" });
  assert.equal(requests, 1);
});

for (const status of [401, 429, 503]) {
  test(`HTTP ${status} fails immediately without retrying`, async t => {
    let requests = 0;
    const url = await server(t, (_request, response) => {
      requests++;
      response.writeHead(status, { "retry-after": "0" });
      response.end("request failed");
    });
    const release = new Release();
    t.mock.method(release, "apiOrigin", () => url);
    await assert.rejects(release.fetchJson("/latest.json", { auth: false }), new RegExp(`HTTP ${status}\\nrequest failed`));
    assert.equal(requests, 1);
  });
}

test("network failures propagate without retrying", async t => {
  const error = new TypeError("connection reset");
  const request = t.mock.method(globalThis, "fetch", async () => { throw error; });
  const release = new Release();
  t.mock.method(release, "apiOrigin", () => "http://localhost");
  await assert.rejects(release.fetchJson("/latest.json", { auth: false }), actual => actual === error);
  assert.equal(request.mock.callCount(), 1);
});

test("response-body failures propagate without retrying", async t => {
  const error = new TypeError("response stream interrupted");
  const request = t.mock.method(globalThis, "fetch", async () => new Response(new ReadableStream({
    start(controller) { controller.error(error); },
  }), { status: 200 }));
  const release = new Release();
  t.mock.method(release, "apiOrigin", () => "http://localhost");
  await assert.rejects(release.fetchJson("/latest.json", { auth: false }), actual => actual === error);
  assert.equal(request.mock.callCount(), 1);
});

test("mutating requests fail without retrying", async t => {
  let requests = 0;
  const url = await server(t, (request, response) => {
    assert.equal(request.method, "POST");
    requests++;
    response.writeHead(503);
    response.end("unavailable");
  });
  const release = new Release();
  t.mock.method(release, "apiOrigin", () => url);
  await assert.rejects(release.fetchJson("/publish", { auth: false, method: "POST", body: "{}" }), /HTTP 503/);
  assert.equal(requests, 1);
});

const browserPage = '<div id="app"></div><script type="module" src="/assets/frontend.js"></script>';

test("verify checks the current Browser bundle the API serves", async t => {
  const release = new Release();
  t.mock.method(release, "verifyPublicWindowsUpdate", async () => {});
  release.desktop = await fs.mkdtemp(join(tmpdir(), "openseek-release-"));
  release.dist = join(release.desktop, "dist");
  await fs.mkdir(release.dist, { recursive: true });
  t.after(() => fs.rm(release.desktop, { recursive: true, force: true }));
  t.mock.method(release, "moduleVersion", async () => "0.1.9");
  const files = {
    "macos-arm64": "MoonBit365.app.zip",
    "macos-arm64-dmg": "MoonBit365.dmg",
    browser: "SeekMoon.browser.tar.gz", android: "MoonBit365-android.apk",
    "windows-x64": "MoonBit365-windows-x64-setup.exe",
  };
  const bytes = Buffer.from("release artifact fixture");
  const sha256 = createHash("sha256").update(bytes).digest("hex");
  for (const file of Object.values(files)) await fs.writeFile(join(release.dist, file), bytes);
  await fs.mkdir(join(release.dist, "browser/assets"), { recursive: true });
  const documents = new Map([
    ["/cloud", '<div id="app"></div><script type="module">import("https://cdn.example/assets/frontend.js")</script>'],
    ["/console/releases/v0.1.9/index.html", browserPage],
    ["/assets/frontend.js", "packaged frontend"],
  ]);
  await fs.writeFile(join(release.dist, "browser/index.html"), browserPage);
  await fs.writeFile(join(release.dist, "browser/assets/frontend.js"), "packaged frontend");
  const manifest = { version: "0.1.9", platforms: {} };
  let current = "0.1.8";
  const url = await server(t, (request, response) => {
    if (request.url === "/desktop/releases/latest.json") {
      response.end(JSON.stringify(manifest));
    } else if (request.url === "/browser/releases/current.json") {
      response.end(JSON.stringify({ version: current }));
    } else if (request.url.startsWith("/v0.1.9/")) {
      response.end(bytes);
    } else if (documents.has(request.url)) {
      response.end(documents.get(request.url));
    } else {
      response.writeHead(404);
      response.end();
    }
  });
  for (const [platform, file] of Object.entries(files)) {
    manifest.platforms[platform] = { url: `${url}/v0.1.9/${file}`, sha256, size: bytes.length };
  }
  t.mock.method(release, "apiOrigin", () => url);
  await assert.rejects(release.verify("v0.1.9"), /browser current\.json version 0\.1\.8 is not 0\.1\.9/);
  current = "0.1.9";
  await release.verify("v0.1.9");
  documents.set("/console/releases/v0.1.9/index.html", "previous document");
  await assert.rejects(release.verify("v0.1.9"), /served index\.html does not match/);
  documents.set("/console/releases/v0.1.9/index.html", browserPage);
  documents.set("/assets/frontend.js", "previous frontend");
  await assert.rejects(release.verify("v0.1.9"), /served assets\/frontend\.js does not match/);
  documents.set("/assets/frontend.js", "packaged frontend");
  documents.set("/cloud", documents.get("/cloud").replace('id="app"', 'id="wrong"'));
  await assert.rejects(release.verify("v0.1.9"), /did not serve the Browser entry page/);
  const cloudEntry = "<html>release-specific Cloud entry</html>";
  await fs.writeFile(join(release.dist, "browser/cloud.html"), cloudEntry);
  documents.set("/cloud", browserPage);
  await assert.rejects(release.verify("v0.1.9"), /did not serve the packaged cloud entry/);
  documents.set("/cloud", cloudEntry);
  await release.verify("v0.1.9");
  documents.delete("/cloud");
  await assert.rejects(release.verify("v0.1.9"), /GET \/cloud failed: HTTP 404/);
});

test("artifact checks preserve non-missing filesystem errors", async t => {
  const error = Object.assign(new Error("permission denied"), { code: "EACCES" });
  const mocked = t.mock.method(fs, "stat", async () => { throw error; });
  syncBuiltinESMExports();
  t.after(() => { mocked.mock.restore(); syncBuiltinESMExports(); });
  await assert.rejects(new Release().localArtifact({ file: "MoonBit365.app.zip" }), actual => actual === error);
});

async function stampFixture(t) {
  const release = new Release();
  const repo = await fs.mkdtemp(join(tmpdir(), "openseek-release-stamp-"));
  release.desktop = join(repo, "desktop");
  release.dist = join(release.desktop, "dist");
  t.after(() => fs.rm(repo, { recursive: true, force: true }));
  await fs.mkdir(join(release.desktop, "backend/ssh"), { recursive: true });
  await fs.writeFile(join(repo, "moon.mod"), 'name = "moonbitlang/openseek"\nversion = "0.8.2"\n');
  await fs.writeFile(join(release.desktop, "backend/ssh/version.mbt"), '///|\nconst ServerRelease = "0.7.1"\n');
  return release;
}

test("stamp aligns Desktop and SSH server versions independently of the engine", async t => {
  const release = await stampFixture(t);
  // Each member with the sibling modules its manifest pins.
  const members = {
    backend: ["openseek_desktop"],
    app: ["openseek_desktop", "openseek_desktop/backend"],
    frontend: ["openseek_desktop"],
  };
  await fs.writeFile(join(release.desktop, "moon.mod"), 'name = "openseek_desktop"\nversion = "0.1.5"\n');
  for (const [member, pins] of Object.entries(members)) {
    await fs.mkdir(join(release.desktop, member), { recursive: true });
    const imports = pins.map(pin => `"${pin}@0.1.5"`).join(", ");
    await fs.writeFile(
      join(release.desktop, member, "moon.mod"),
      `name = "openseek_desktop/${member}"\nversion = "0.1.5"\nimport { ${imports} }\n`,
    );
  }
  await fs.writeFile(
    join(release.desktop, "proton.project.json"),
    JSON.stringify({ package: { version: "0.1.5" } }),
  );
  await release.stamp("0.2.0");
  assert.equal(await release.moduleVersion(), "0.2.0");
  for (const [member, pins] of Object.entries(members)) {
    const module = await fs.readFile(join(release.desktop, member, "moon.mod"), "utf8");
    assert.match(module, /^version = "0\.2\.0"$/m);
    for (const pin of pins) assert.ok(module.includes(`"${pin}@0.2.0"`), `${member} pins ${pin}`);
    assert.ok(!module.includes("@0.1.5"), `${member} keeps no stale pin`);
  }
  const config = JSON.parse(await fs.readFile(join(release.desktop, "proton.project.json"), "utf8"));
  assert.equal(config.package.version, "0.2.0");
  assert.equal(await fs.readFile(join(release.desktop, "backend/ssh/version.mbt"), "utf8"), '///|\nconst ServerRelease = "0.2.0"\n');
  assert.match(await fs.readFile(join(release.desktop, "../moon.mod"), "utf8"), /^version = "0\.8\.2"$/m);
  await fs.writeFile(join(release.desktop, "../moon.mod"), 'version = "0.8.3"\n');
  await release.stamp("0.2.1");
  assert.equal(await fs.readFile(join(release.desktop, "backend/ssh/version.mbt"), "utf8"), '///|\nconst ServerRelease = "0.2.1"\n');
  assert.equal(await release.moduleVersion(), "0.2.1");
});

test("stamp rejects a missing SSH server version declaration", async t => {
  const release = await stampFixture(t);
  const source = join(release.desktop, "backend/ssh/version.mbt");
  const before = '///|\nconst Renamed = "0.7.1"\n';
  await fs.writeFile(source, before);
  await assert.rejects(release.stamp("0.2.0"), /expected one ServerRelease constant/);
  assert.equal(await fs.readFile(source, "utf8"), before);
});

test("missing artifacts have a useful message and retain the filesystem cause", async t => {
  const error = Object.assign(new Error("no such file"), { code: "ENOENT" });
  const mocked = t.mock.method(fs, "stat", async () => { throw error; });
  syncBuiltinESMExports();
  t.after(() => { mocked.mock.restore(); syncBuiltinESMExports(); });
  await assert.rejects(new Release().localArtifact({ file: "MoonBit365.app.zip" }), actual => {
    assert.match(actual.message, /artifact not found: .*MoonBit365\.app\.zip/);
    assert.equal(actual.cause, error);
    return true;
  });
});


const ReleaseFiles = {
  "macos-arm64": "MoonBit365.app.zip",
  "macos-arm64-dmg": "MoonBit365.dmg",
  browser: "SeekMoon.browser.tar.gz",
  android: "MoonBit365-android.apk",
  "windows-x64": "MoonBit365-windows-x64-setup.exe",
};
const ServerFiles = ["moonbit365-server-linux-x64.tar.gz", "moonbit365-server-linux-arm64.tar.gz", "moonbit365-server-macos-arm64.tar.gz", "SHA256SUMS"];
const GithubFiles = [...Object.values(ReleaseFiles), windowsManifest, windowsSignature, ...ServerFiles];
const { privateKey, publicKey } = generateKeyPairSync("rsa", {
  modulusLength: 2048, publicKeyEncoding: { type: "spki", format: "pem" },
});

async function signFixture(release) {
  const target = release.windowsTarget("v0.1.9");
  await signWindowsUpdate({ ...target, privateKey, path: join(release.dist, ReleaseFiles["windows-x64"]) });
}

const LegacyReleaseFiles = {
  "macos-arm64": "SeekMoon.app.zip",
  "macos-arm64-dmg": "SeekMoon.dmg",
  browser: "SeekMoon.browser.tar.gz",
  android: "SeekMoon-android.apk",
  "windows-x64": "SeekMoon-windows-x64-setup.exe",
};

function asset(name, bytes) {
  return { name, size: bytes.length, digest: `sha256:${createHash("sha256").update(bytes).digest("hex")}`, bytes };
}

// A release checkout with distinct bytes per artifact in dist/, publishing
// against an in-memory GitHub repository that `gh` reads and writes.
async function githubFixture(t, { published = false } = {}) {
  const release = new Release();
  release.desktop = await fs.mkdtemp(join(tmpdir(), "openseek-release-github-"));
  release.dist = join(release.desktop, "dist");
  await fs.mkdir(release.dist, { recursive: true });
  t.after(() => fs.rm(release.desktop, { recursive: true, force: true }));
  for (const file of [...Object.values(ReleaseFiles), ...ServerFiles]) await fs.writeFile(join(release.dist, file), `built ${file}`);
  t.mock.method(release, "moduleVersion", async () => "0.1.9");
  t.mock.method(release, "repository", () => "owner/repo");
  t.mock.method(release, "unpackBrowser", async () => {});
  t.mock.method(release, "isPublished", async () => published);
  t.mock.method(release, "env", name => {
    if (name === "OPENSEEK_WINDOWS_UPDATE_PUBLIC_KEY") return publicKey;
    assert.equal(name, "GITHUB_SHA");
    return "0123456789abcdef";
  });
  await signFixture(release);
  const releases = new Map();
  const policies = new Map();
  const github = args => {
    const [command, subcommand, tag] = args;
    if (command === "api") {
      const endpoint = args.find(arg => typeof arg === "string" && arg.startsWith("repos/"));
      if (endpoint?.includes("/contents/desktop/release-policy.json?ref=")) {
        const ref = endpoint.split("?ref=")[1];
        if (!policies.has(ref)) throw new Error("gh api failed: HTTP 404 Not Found");
        return JSON.stringify(policies.get(ref));
      }
      const wanted = JSON.parse(args.at(-1).match(/== (".*")\)$/)[1]);
      return [...releases.values()].filter(release => release.tag_name === wanted)
        .map(release => `${JSON.stringify(release)}\n`).join("");
    }
    const found = releases.get(tag);
    switch (subcommand) {
      case "create":
        assert.equal(found, undefined);
        releases.set(tag, {
          tag_name: tag, target_commitish: args[args.indexOf("--target") + 1], draft: args.includes("--draft"), assets: [],
        });
        return "";
      case "upload": {
        assert.ok(found.draft, "public assets are never replaced");
        assert.ok(args.includes("--clobber"));
        const uploaded = asset(basename(args[3]), readFileSync(args[3]));
        found.assets = [...found.assets.filter(asset => asset.name !== uploaded.name), uploaded];
        return "";
      }
      case "delete-asset": {
        assert.ok(found.draft, "public assets are never deleted");
        assert.ok(args.includes("--yes"));
        const name = args[3];
        found.assets = found.assets.filter(asset => asset.name !== name);
        return "";
      }
      case "download":
        for (const asset of found.assets) writeFileSync(join(args[args.indexOf("--dir") + 1], asset.name), asset.bytes);
        return "";
      case "edit":
        if (args.includes("--target")) {
          assert.ok(found.draft, "a public release's tag already exists");
          found.target_commitish = args[args.indexOf("--target") + 1];
          return "";
        }
        assert.ok(args.includes("--draft=false") && args.includes("--latest"));
        found.draft = false;
        return "";
      default:
        assert.fail(`unexpected gh ${args.join(" ")}`);
    }
  };
  const gh = t.mock.method(release, "gh", github);
  return { release, releases, policies, gh, github };
}

function publicRelease(tag, bytesFor = file => Buffer.from(`canonical ${file}`), files = ReleaseFiles) {
  return {
    tag_name: tag, target_commitish: "0123456789abcdef", draft: false,
    assets: Object.values(files).map(file => asset(file, bytesFor(file))),
  };
}

function ghCalls(gh, subcommand) {
  return gh.mock.calls.map(call => call.arguments[0]).filter(args => args[1] === subcommand);
}

test("upload attaches every artifact to a new draft tagged at the built commit, then stages the Browser", async t => {
  const { release, releases, gh } = await githubFixture(t);
  const stage = t.mock.method(release, "fetchJson", async (path, options) => {
    assert.equal(path, "/desktop/releases/v0.1.9/SeekMoon.browser.tar.gz?platform=browser");
    assert.equal(options.method, "PUT");
    assert.deepEqual(releases.get("v0.1.9").assets.map(asset => asset.name), GithubFiles,
      "every asset is on GitHub before the API sees the Browser");
    return { sha256: createHash("sha256").update(options.body).digest("hex") };
  });
  await release.run("upload", "v0.1.9");
  const [create] = ghCalls(gh, "create");
  assert.equal(create[create.indexOf("--target") + 1], "0123456789abcdef");
  assert.deepEqual(releases.get("v0.1.9").assets.map(asset => asset.name), GithubFiles);
  assert.equal(releases.get("v0.1.9").draft, true, "upload never makes a release public");
  assert.equal(stage.mock.callCount(), 1);

  // A retry of an unpublished release replaces the draft's provisional assets.
  await fs.writeFile(join(release.dist, "MoonBit365.dmg"), "rebuilt DMG");
  await release.run("upload", "v0.1.9");
  assert.equal(ghCalls(gh, "create").length, 1);
  assert.equal(releases.get("v0.1.9").assets.find(asset => asset.name === "MoonBit365.dmg").bytes.toString(), "rebuilt DMG");
});

test("upload refuses assets GitHub reports differently before staging the Browser", async t => {
  const { release, releases, gh, github } = await githubFixture(t);
  releases.set("v0.1.9", { tag_name: "v0.1.9", draft: true, assets: [] });
  gh.mock.mockImplementation(args => {
    const result = github(args);
    if (args[1] === "upload" && basename(args[3]) === "MoonBit365-android.apk") {
      releases.get("v0.1.9").assets.find(asset => asset.name === "MoonBit365-android.apk").digest = `sha256:${"b".repeat(64)}`;
    }
    return result;
  });
  const request = t.mock.method(release, "fetchJson", async () => assert.fail("must not stage the Browser"));
  await assert.rejects(release.upload("v0.1.9"), /GitHub asset does not match the built artifact: android/);
  assert.equal(request.mock.callCount(), 0);
});

test("upload moves an earlier commit's draft to the built commit before replacing its assets", async t => {
  const { release, releases, gh } = await githubFixture(t);
  releases.set("v0.1.9", { tag_name: "v0.1.9", target_commitish: "fedcba9876543210", draft: true, assets: [] });
  t.mock.method(release, "fetchJson", async (path, options) =>
    ({ sha256: createHash("sha256").update(options.body).digest("hex") }));
  await release.upload("v0.1.9");
  const [edit] = ghCalls(gh, "edit");
  assert.equal(edit[edit.indexOf("--target") + 1], "0123456789abcdef");
  const uploads = gh.mock.calls.map(call => call.arguments[0]);
  assert.ok(uploads.indexOf(edit) < uploads.findIndex(args => args[1] === "upload"), "the target moves before any asset");
  assert.equal(releases.get("v0.1.9").target_commitish, "0123456789abcdef");
  assert.deepEqual(releases.get("v0.1.9").assets.map(asset => asset.name), GithubFiles);
});

test("upload removes superseded legacy assets when retrying a pre-rename draft", async t => {
  const { release, releases, gh } = await githubFixture(t);
  releases.set("v0.1.9", {
    ...publicRelease("v0.1.9", file => Buffer.from(`legacy ${file}`), LegacyReleaseFiles),
    target_commitish: "fedcba9876543210",
    draft: true,
  });
  t.mock.method(release, "fetchJson", async (path, options) =>
    ({ sha256: createHash("sha256").update(options.body).digest("hex") }));
  await release.upload("v0.1.9");
  const deleted = ghCalls(gh, "delete-asset").map(args => args[3]).sort();
  assert.deepEqual(deleted, [
    "SeekMoon-android.apk",
    "SeekMoon-windows-x64-setup.exe",
    "SeekMoon.app.zip",
    "SeekMoon.dmg",
  ]);
  assert.deepEqual(releases.get("v0.1.9").assets.map(asset => asset.name).sort(), [...GithubFiles].sort());
});

test("upload refuses a public release built from another commit", async t => {
  const { release, releases, gh } = await githubFixture(t);
  releases.set("v0.1.9", { ...publicRelease("v0.1.9"), target_commitish: "fedcba9876543210" });
  const request = t.mock.method(release, "fetchJson", async () => assert.fail("must not stage the Browser"));
  await assert.rejects(release.upload("v0.1.9"),
    /v0\.1\.9 is public on GitHub from fedcba9876543210, not 0123456789abcdef/);
  assert.deepEqual(gh.mock.calls.map(call => call.arguments[0][0]), ["api"], "nothing is downloaded or changed");
  for (const file of Object.values(ReleaseFiles)) {
    assert.equal(await fs.readFile(join(release.dist, file), "utf8"), `built ${file}`);
  }
  assert.equal(request.mock.callCount(), 0);
});

test("upload adopts a public release's assets instead of replacing them with a rebuild", async t => {
  const { release, releases, gh } = await githubFixture(t, { published: true });
  const canonical = publicRelease("v0.1.9");
  const setup = canonical.assets.find(asset => asset.name === ReleaseFiles["windows-x64"]);
  await fs.writeFile(join(release.dist, setup.name), setup.bytes);
  await signFixture(release);
  for (const file of [windowsManifest, windowsSignature, ...ServerFiles]) {
    canonical.assets.push(asset(file, await fs.readFile(join(release.dist, file))));
    await fs.writeFile(join(release.dist, file), "rebuilt on retry");
  }
  await fs.writeFile(join(release.dist, setup.name), "rebuilt installer");
  releases.set("v0.1.9", canonical);
  const request = t.mock.method(release, "fetchJson", async () => assert.fail("must not replace the published Browser"));
  await release.upload("v0.1.9");
  assert.equal(ghCalls(gh, "create").length + ghCalls(gh, "upload").length, 0);
  for (const file of Object.values(ReleaseFiles)) {
    assert.equal(await fs.readFile(join(release.dist, file), "utf8"), `canonical ${file}`);
  }
  assert.equal(request.mock.callCount(), 0);
});

test("publish makes the release public and latest before the API publishes GitHub's metadata", async t => {
  const { release, releases, gh } = await githubFixture(t);
  const draft = publicRelease("v0.1.9", file => readFileSync(join(release.dist, file)), GithubFiles);
  releases.set("v0.1.9", { ...draft, draft: true });
  let published;
  t.mock.method(release, "fetchJson", async (path, options) => {
    if (path === "/desktop/releases/v0.1.9/publish") {
      assert.equal(releases.get("v0.1.9").draft, false, "the API links only to public assets");
      const { platforms } = JSON.parse(options.body);
      published = { version: "0.1.9", platforms: Object.fromEntries(Object.entries(platforms).map(([platform, { file, sha256, size }]) =>
        [platform, { url: `https://github.com/owner/repo/releases/download/v0.1.9/${file}`, sha256, size }])) };
      return { published };
    }
    assert.equal(path, "/desktop/releases/latest.json");
    return published;
  });
  await release.run("publish", "v0.1.9");
  assert.deepEqual(Object.keys(published.platforms).sort(), Object.keys(ReleaseFiles).sort());
  assert.equal(published.platforms.android.sha256,
    createHash("sha256").update("built MoonBit365-android.apk").digest("hex"));
  assert.equal(published.platforms.android.size, Buffer.byteLength("built MoonBit365-android.apk"));
  assert.equal(ghCalls(gh, "edit").length, 1);
});

test("public Windows channel authenticates the exact manifest and versioned installer", async t => {
  const { release } = await githubFixture(t);
  const version = "v0.1.9";
  const target = release.windowsTarget(version);
  const endpoint = "https://github.com/owner/repo/releases/latest/download/windows-update.json";
  const setup = await fs.readFile(join(release.dist, ReleaseFiles["windows-x64"]));
  const expected = { size: setup.length, sha256: createHash("sha256").update(setup).digest("hex") };
  const document = await fs.readFile(join(release.dist, windowsManifest));
  const signature = await fs.readFile(join(release.dist, windowsSignature));
  const assets = new Map([[endpoint, document], [endpoint + ".sig", signature], [target.url, setup]]);
  const requests = [];
  t.mock.method(globalThis, "fetch", async url => {
    requests.push(url);
    assert.ok(assets.has(url), url);
    return new Response(assets.get(url));
  });
  const check = () => release.verifyPublicWindowsUpdate(version, "latest/download", expected);
  await check();
  assert.deepEqual(requests, [endpoint, endpoint + ".sig", target.url]);
  assets.set(endpoint, document.toString("utf8").trim());
  await assert.rejects(check(), /Invalid Windows manifest signature/);
  assets.set(endpoint, document);
  assets.set(target.url, Buffer.concat([setup, Buffer.from("changed")]));
  await assert.rejects(check(), /installer digest or size mismatch/);
  assets.set(target.url, setup);
  const modified = JSON.parse(document);
  modified.platforms["win32-x64"].signature = "00";
  const bad = Buffer.from(JSON.stringify(modified));
  assets.set(endpoint, bad);
  assets.set(endpoint + ".sig", sign("sha256", bad, privateKey).toString("hex"));
  await assert.rejects(check(), /Invalid Windows installer signature/);
});

test("only rollback accepts the previous signed GitHub installer URL", async t => {
  const { release } = await githubFixture(t);
  const version = "v0.1.9";
  const base = `https://github.com/owner/repo/releases/download/${version}`;
  const file = ReleaseFiles["windows-x64"];
  const setup = await fs.readFile(join(release.dist, file));
  await signWindowsUpdate({ version: "0.1.9", path: join(release.dist, file),
    url: `${base}/${file}`, privateKey, publicKey });
  await assert.rejects(release.verifyLocalWindowsUpdate(version), /does not describe/);
  t.mock.method(globalThis, "fetch", async url => {
    assert.ok(url.startsWith(base + "/"));
    return new Response(await fs.readFile(join(release.dist, basename(url))));
  });
  await release.verifyPublicWindowsUpdate(version, `download/${version}`, {
    size: setup.length, sha256: createHash("sha256").update(setup).digest("hex"),
  });
});

test("signing rejects a mismatched package key or missing private key", async t => {
  const { release } = await githubFixture(t);
  const target = { ...release.windowsTarget("v0.1.9"), path: join(release.dist, ReleaseFiles["windows-x64"]) };
  await assert.rejects(signWindowsUpdate(target), /OPENSEEK_WINDOWS_UPDATE_PRIVATE_KEY/);
  const other = generateKeyPairSync("rsa", { modulusLength: 2048 });
  await assert.rejects(signWindowsUpdate({ ...target, privateKey: other.privateKey }), /does not match the packaged public key/);
});

for (const scenario of [
  { name: "a missing asset", change: assets => assets.filter(asset => asset.name !== "MoonBit365-android.apk"), error: /has no MoonBit365-android\.apk/ },
  { name: "an asset without a digest", change: assets => assets.map(asset => ({ ...asset, digest: null })), error: /no SHA-256 digest/ },
  { name: "an asset other than the built one", change: assets => assets.map(asset => asset.name === "MoonBit365.dmg" ? { ...asset, size: 1 } : asset), error: /does not match the built artifact: macos-arm64-dmg/ },
  { name: "a superseded legacy asset", change: assets => [...assets, asset("SeekMoon.dmg", Buffer.from("legacy"))], error: /superseded assets: SeekMoon\.dmg/ },
  { name: "a missing updater signature", change: assets => assets.filter(asset => asset.name !== windowsSignature), error: /has no windows-update\.json\.sig/ },
]) {
  test(`publish refuses ${scenario.name} before making the release public`, async t => {
    const { release, releases, gh } = await githubFixture(t);
    const draft = { ...publicRelease("v0.1.9", file => readFileSync(join(release.dist, file)), GithubFiles), draft: true };
    releases.set("v0.1.9", { ...draft, assets: scenario.change(draft.assets) });
    const request = t.mock.method(release, "fetchJson", async () => assert.fail("must not publish"));
    await assert.rejects(release.publish("v0.1.9", { fromCheckout: true }), scenario.error);
    assert.equal(ghCalls(gh, "edit").length, 0);
    assert.equal(request.mock.callCount(), 0);
  });
}

test("rollback republishes GitHub's metadata without local archives", async t => {
  const { release, releases, gh } = await githubFixture(t);
  releases.set("v0.1.8", publicRelease("v0.1.8"));
  const local = t.mock.method(release, "localArtifact", async () => assert.fail("rollback reads no local archives"));
  let platforms, published;
  t.mock.method(release, "fetchJson", async (path, options) => {
    if (path === "/desktop/releases/v0.1.8/publish") {
      platforms = JSON.parse(options.body).platforms;
      published = { version: "0.1.8", platforms: Object.fromEntries(Object.entries(platforms).map(([platform, { file, sha256, size }]) =>
        [platform, { url: `https://github.com/owner/repo/releases/download/v0.1.8/${file}`, sha256, size }])) };
      return { published };
    }
    assert.equal(path, "/desktop/releases/latest.json");
    return published;
  });
  await release.run("rollback", "v0.1.8");
  assert.equal(local.mock.callCount(), 0);
  assert.equal(platforms.browser.sha256, createHash("sha256").update("canonical SeekMoon.browser.tar.gz").digest("hex"));
  assert.equal(platforms.browser.size, Buffer.byteLength("canonical SeekMoon.browser.tar.gz"));
  assert.equal(ghCalls(gh, "edit")[0][2], "v0.1.8");
});

test("rollback republishes a pre-rename release using its legacy asset filenames", async t => {
  const { release, releases, gh } = await githubFixture(t);
  releases.set("v0.1.8", publicRelease("v0.1.8", file => Buffer.from(`legacy ${file}`), LegacyReleaseFiles));
  const local = t.mock.method(release, "localArtifact", async () => assert.fail("rollback reads no local archives"));
  let platforms, published;
  t.mock.method(release, "fetchJson", async (path, options) => {
    if (path === "/desktop/releases/v0.1.8/publish") {
      platforms = JSON.parse(options.body).platforms;
      published = { version: "0.1.8", platforms: Object.fromEntries(Object.entries(platforms).map(([platform, { file, sha256, size }]) =>
        [platform, { url: `https://github.com/owner/repo/releases/download/v0.1.8/${file}`, sha256, size }])) };
      return { published };
    }
    assert.equal(path, "/desktop/releases/latest.json");
    return published;
  });
  await release.run("rollback", "v0.1.8");
  assert.equal(local.mock.callCount(), 0);
  assert.deepEqual(
    Object.fromEntries(Object.entries(platforms).map(([platform, entry]) => [platform, entry.file])),
    LegacyReleaseFiles,
  );
  assert.equal(platforms["macos-arm64"].sha256, createHash("sha256").update("legacy SeekMoon.app.zip").digest("hex"));
  assert.equal(platforms["macos-arm64"].size, Buffer.byteLength("legacy SeekMoon.app.zip"));
  assert.equal(ghCalls(gh, "edit")[0][2], "v0.1.8");
});

test("rollback refuses a release with both current and legacy filenames for one platform", async t => {
  const { release, releases, gh } = await githubFixture(t);
  const mixed = publicRelease("v0.1.8");
  mixed.assets.push(asset("SeekMoon.dmg", Buffer.from("legacy SeekMoon.dmg")));
  releases.set("v0.1.8", mixed);
  const request = t.mock.method(release, "fetchJson", async () => assert.fail("must not publish"));
  await assert.rejects(release.publish("v0.1.8", { fromCheckout: false }), /has both MoonBit365\.dmg and SeekMoon\.dmg/);
  assert.equal(ghCalls(gh, "edit").length, 0);
  assert.equal(request.mock.callCount(), 0);
});

test("rollback refuses a version that has no GitHub release", async t => {
  const { release, gh } = await githubFixture(t);
  const request = t.mock.method(release, "fetchJson", async () => assert.fail("must not publish"));
  await assert.rejects(release.publish("v0.1.7", { fromCheckout: false }), /v0\.1\.7 has no GitHub release/);
  assert.equal(ghCalls(gh, "edit").length, 0);
  assert.equal(request.mock.callCount(), 0);
});

test("rollback refuses an unpublished draft even when it holds a complete legacy asset set", async t => {
  const { release, releases, gh } = await githubFixture(t);
  const draft = {
    ...publicRelease("v0.1.8", file => Buffer.from(`legacy ${file}`), LegacyReleaseFiles),
    draft: true,
  };
  releases.set("v0.1.8", draft);
  const request = t.mock.method(release, "fetchJson", async () => assert.fail("must not publish"));
  await assert.rejects(release.publish("v0.1.8", { fromCheckout: false }), /v0\.1\.8 is a draft and cannot be rolled back to/);
  assert.equal(releases.get("v0.1.8").draft, true);
  assert.equal(ghCalls(gh, "edit").length, 0);
  assert.equal(request.mock.callCount(), 0);
});

test("release lookup finds drafts by tag and refuses ambiguous tags", t => {
  const release = new Release();
  t.mock.method(release, "repository", () => "owner/repo");
  const lines = [];
  const gh = t.mock.method(release, "gh", () => lines.join("\n"));
  assert.equal(release.githubRelease("v0.1.9"), undefined);
  const [args] = gh.mock.calls[0].arguments;
  assert.ok(args.includes("--paginate"), "drafts and older releases may be past the first page");
  assert.equal(args.at(-1), '.[] | select(.tag_name == "v0.1.9")');
  lines.push(JSON.stringify({ tag_name: "v0.1.9", draft: true, assets: [] }));
  assert.equal(release.githubRelease("v0.1.9").draft, true);
  lines.push(JSON.stringify({ tag_name: "v0.1.9", draft: false, assets: [] }));
  assert.throws(() => release.githubRelease("v0.1.9"), /2 GitHub releases are tagged v0\.1\.9/);
});

test("public verification follows redirects and hashes the downloaded bytes", async t => {
  const release = new Release();
  release.dist = await fs.mkdtemp(join(tmpdir(), "openseek-download-"));
  t.after(() => fs.rm(release.dist, { recursive: true, force: true }));
  const bytes = Buffer.from("canonical release bytes");
  const sha256 = createHash("sha256").update(bytes).digest("hex");
  let corrupt = false;
  const url = await server(t, (request, response) => {
    if (request.url === "/redirect") {
      response.writeHead(302, { location: "/object" });
      response.end();
    } else {
      response.writeHead(200, { "content-length": bytes.length });
      response.end(corrupt ? Buffer.alloc(bytes.length) : bytes);
    }
  });
  const manifest = { platforms: {} };
  for (const [platform, file] of Object.entries(ReleaseFiles)) {
    await fs.writeFile(join(release.dist, file), bytes);
    manifest.platforms[platform] = { url: `${url}/redirect`, sha256 };
  }
  await release.verifyDownloads(manifest);
  corrupt = true;
  await assert.rejects(release.verifyDownloads(manifest), /download digest mismatch/);
});

test("browser releases dist/'s archive to the console alone, and a retry publishes the staged bytes again", async t => {
  const release = new Release();
  release.dist = await fs.mkdtemp(join(tmpdir(), "openseek-release-browser-"));
  t.after(() => fs.rm(release.dist, { recursive: true, force: true }));
  const archive = Buffer.from("browser archive fixture");
  const sha256 = createHash("sha256").update(archive).digest("hex");
  await fs.writeFile(join(release.dist, "SeekMoon.browser.tar.gz"), archive);
  t.mock.method(release, "unpackBrowser", async () => {
    await fs.mkdir(join(release.dist, "browser/assets"), { recursive: true });
    await fs.writeFile(join(release.dist, "browser/index.html"), browserPage);
    await fs.writeFile(join(release.dist, "browser/assets/frontend.js"), "packaged frontend");
  });
  t.mock.method(release, "env", name => {
    assert.equal(name, "OPENSEEK_DEPLOY_TOKEN");
    return "deploy-token";
  });
  let extracted = false;
  let current;
  const requests = [];
  const url = await server(t, async (request, response) => {
    const chunks = [];
    for await (const chunk of request) chunks.push(chunk);
    const body = Buffer.concat(chunks);
    requests.push(`${request.method} ${request.url}`);
    if (request.url === "/console/releases/vbrowser-3.1/index.html") {
      response.writeHead(extracted ? 200 : 404);
      response.end(extracted ? browserPage : undefined);
    } else if (request.method === "PUT") {
      assert.equal(request.url, "/desktop/releases/vbrowser-3.1/SeekMoon.browser.tar.gz?platform=browser");
      response.end(JSON.stringify({ sha256: createHash("sha256").update(body).digest("hex") }));
    } else if (request.method === "POST") {
      assert.equal(request.url, "/browser/releases/vbrowser-3.1/publish");
      assert.deepEqual(JSON.parse(body), { file: "SeekMoon.browser.tar.gz", sha256 });
      extracted = true;
      current = "browser-3.1";
      response.end(JSON.stringify({ version: current }));
    } else if (request.url === "/browser/releases/current.json") {
      response.end(JSON.stringify({ version: current }));
    } else if (request.url === "/cloud") {
      response.end(browserPage);
    } else if (request.url === "/assets/frontend.js") {
      response.end("packaged frontend");
    } else {
      response.writeHead(404);
      response.end();
    }
  });
  t.mock.method(release, "apiOrigin", () => url);

  await release.run("browser", "vbrowser-3.1");
  assert.equal(requests.filter(line => line.startsWith("PUT ")).length, 1);
  assert.ok(!requests.some(line => line.includes("latest.json")), "a console release never touches the Desktop manifest");

  requests.length = 0;
  await release.run("browser", "vbrowser-3.1");
  assert.equal(requests.filter(line => line.startsWith("PUT ")).length, 0, "an extracted version is not uploaded again");
  assert.equal(requests.filter(line => line.startsWith("POST ")).length, 1);

  await assert.rejects(release.publishBrowser("v0.1.9"), /never a Desktop version/);
});

test("releasePolicy validates thresholds and trims messages", async t => {
  const release = new Release();
  release.desktop = await fs.mkdtemp(join(tmpdir(), "openseek-release-policy-"));
  t.after(() => fs.rm(release.desktop, { recursive: true, force: true }));
  await fs.writeFile(
    join(release.desktop, "release-policy.json"),
    JSON.stringify({
      platforms: {
        "macos-arm64": {
          min_autoupdate_version: "0.3.0",
          message: "  Download the new installer.  ",
        },
        "windows-x64": {
          message: "   ",
        },
      },
    }),
  );
  assert.deepEqual(await release.releasePolicy(), {
    "macos-arm64": {
      min_autoupdate_version: "0.3.0",
      message: "Download the new installer.",
    },
    "windows-x64": {},
  });
  for (const [bad, pattern] of [
    [{ platform: {} }, /unknown key: platform/],
    [{ platforms: { "macos-arm6": { min_autoupdate_version: "0.3.0" } } }, /unknown platform: macos-arm6/],
    [{ platforms: { "macos-arm64": { min_auto_update_version: "0.3.0" } } }, /unknown key: min_auto_update_version/],
    [{ platforms: { "windows-x64": { min_autoupdate_version: "0.3.0" } } }, /only supported for macos-arm64/],
    [{ platforms: { "macos-arm64": { min_autoupdate_version: "v0.3.0" } } }, /invalid min_autoupdate_version/],
    [{ platforms: { "macos-arm64": { min_autoupdate_version: "2147483648.0.0" } } }, /invalid min_autoupdate_version/],
  ]) {
    assert.throws(() => release.parseReleasePolicy(bad), pattern);
  }
});

test("rollback preserves the target tag's policy and publish rejects invalid policy before promoting", async t => {
  const { release, releases, policies, gh } = await githubFixture(t);
  releases.set("v0.1.8", publicRelease("v0.1.8"));
  policies.set("v0.1.8", {
    platforms: {
      "macos-arm64": {
        min_autoupdate_version: "0.1.8",
        message: "Reinstall MoonBit 365.",
      },
    },
  });
  t.mock.method(release, "localArtifact", async () => assert.fail("rollback reads no local archives"));
  let platforms, published;
  t.mock.method(release, "fetchJson", async (path, options) => {
    if (path === "/desktop/releases/v0.1.8/publish") {
      platforms = JSON.parse(options.body).platforms;
      published = {
        version: "0.1.8",
        platforms: Object.fromEntries(Object.entries(platforms).map(([platform, entry]) => [
          platform,
          { ...entry, url: `https://github.com/owner/repo/releases/download/v0.1.8/${entry.file}` },
        ])),
      };
      return { published };
    }
    return published;
  });
  await release.run("rollback", "v0.1.8");
  assert.equal(platforms["macos-arm64"].min_autoupdate_version, "0.1.8");
  assert.equal(platforms["macos-arm64"].message, "Reinstall MoonBit 365.");

  // Invalid policy fails before `gh release edit --latest`.
  const badDraft = { ...publicRelease("v0.1.9", file => readFileSync(join(release.dist, file)), GithubFiles), draft: true };
  releases.set("v0.1.9", badDraft);
  await fs.writeFile(
    join(release.desktop, "release-policy.json"),
    JSON.stringify({ platforms: { "macos-arm64": { min_autoupdate_version: "v0.1.9" } } }),
  );
  const editCountBefore = ghCalls(gh, "edit").length;
  await assert.rejects(release.publish("v0.1.9", { fromCheckout: true }), /invalid min_autoupdate_version/);
  assert.equal(ghCalls(gh, "edit").length, editCountBefore);
});

test("verify checks checkout release policy against the live manifest", async t => {
  const release = new Release();
  release.desktop = await fs.mkdtemp(join(tmpdir(), "openseek-release-verify-policy-"));
  release.dist = join(release.desktop, "dist");
  await fs.mkdir(release.dist, { recursive: true });
  t.after(() => fs.rm(release.desktop, { recursive: true, force: true }));
  t.mock.method(release, "moduleVersion", async () => "0.1.9");
  const bytes = Buffer.from("artifact");
  const sha256 = createHash("sha256").update(bytes).digest("hex");
  for (const file of Object.values(ReleaseFiles)) await fs.writeFile(join(release.dist, file), bytes);
  await fs.writeFile(
    join(release.desktop, "release-policy.json"),
    JSON.stringify({ platforms: { "macos-arm64": { min_autoupdate_version: "0.1.9" } } }),
  );
  const manifest = {
    version: "0.1.9",
    platforms: Object.fromEntries(Object.entries(ReleaseFiles).map(([platform, file]) => [
      platform,
      { url: `https://example.com/v0.1.9/${file}`, sha256, size: bytes.length },
    ])),
  };
  t.mock.method(release, "fetchJson", async () => manifest);
  await assert.rejects(release.verify("v0.1.9"), /manifest min_autoupdate_version for macos-arm64 is absent, expected 0\.1\.9/);
  // Clearing the checkout policy must also catch stale thresholds left in the live manifest.
  await fs.writeFile(join(release.desktop, "release-policy.json"), "{}\n");
  manifest.platforms["macos-arm64"].min_autoupdate_version = "0.1.9";
  await assert.rejects(release.verify("v0.1.9"), /manifest min_autoupdate_version for macos-arm64 is 0\.1\.9, expected absent/);
  delete manifest.platforms["macos-arm64"].min_autoupdate_version;
  manifest.platforms["macos-arm64"].message = "stale notice";
  await assert.rejects(release.verify("v0.1.9"), /manifest message for macos-arm64 is stale notice, expected absent/);
});
