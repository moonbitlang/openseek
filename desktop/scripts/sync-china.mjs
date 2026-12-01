// Mirror the selected release under the same concurrency lock as publishing.
// Read the current pointers again on retries so an old run cannot roll China back.
import { createHash } from "node:crypto";
import { mkdir, writeFile } from "node:fs/promises";
import { join } from "node:path";
import { pathToFileURL } from "node:url";
import { Release } from "./release.mjs";

const browserFile = "SeekMoon.browser.tar.gz";

export async function syncChina(target, source = "https://moonbit365.com") {
  async function readSource(path) {
    const response = await fetch(source + path);
    if (!response.ok) throw new Error(`GET ${source}${path}: HTTP ${response.status}`);
    return response;
  }
  const manifestPath = "/desktop/releases/latest.json";
  const manifest = await (await readSource(manifestPath)).json();
  const current = await (await readSource("/browser/releases/current.json")).json();
  if (!/^\d+\.\d+\.\d+$/.test(manifest.version) ||
      !/^(?:\d+\.\d+\.\d+|browser-\d+\.\d+)$/.test(current.version)) {
    throw new Error("Invalid source release version");
  }
  const desktop = `v${manifest.version}`;
  const browser = `v${current.version}`;
  const platforms = Object.fromEntries(Object.entries(manifest.platforms).map(([name, asset]) => [
    name, { file: new URL(asset.url).pathname.split("/").pop(), sha256: asset.sha256, size: asset.size },
  ]));
  target.verifyManifest(manifest, desktop, platforms);

  async function stage(version, digest) {
    const archive = await readSource(`/desktop/releases/${version}/${browserFile}`);
    const bytes = Buffer.from(await archive.arrayBuffer());
    if (createHash("sha256").update(bytes).digest("hex") !== digest) {
      throw new Error(`Source Browser archive does not match the recorded SHA-256 for ${version}`);
    }
    await mkdir(target.dist, { recursive: true });
    await writeFile(join(target.dist, browserFile), bytes);
    if (!await target.isPublished(version)) await target.stageBrowser(version);
  }
  const latest = await target.fetch(manifestPath, { auth: false });
  if (!latest.ok && latest.status !== 404) throw new Error(`Reading regional manifest: HTTP ${latest.status}`);
  const regional = latest.ok ? await latest.json() : undefined;
  if (desktop === browser && current.sha256 !== platforms.browser.sha256) {
    throw new Error("Source release digests disagree");
  }
  let stagedVersion;
  if (regional?.version !== manifest.version) {
    await stage(desktop, platforms.browser.sha256);
    stagedVersion = desktop;
    await target.fetchJson(`/desktop/releases/${desktop}/publish`, {
      method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ platforms }),
    });
    target.verifyManifest(await target.fetchJson(manifestPath, { auth: false }), desktop, platforms);
  } else {
    target.verifyManifest(regional, desktop, platforms);
  }

  if (stagedVersion !== browser) await stage(browser, current.sha256);
  await target.fetchJson(`/browser/releases/${browser}/publish`, {
    method: "POST", headers: { "content-type": "application/json" },
    body: JSON.stringify({ file: browserFile, sha256: current.sha256 }),
  });
  await target.unpackBrowser();
  await target.verifyConsole(current.version);
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  await syncChina(new Release());
}
