import assert from "node:assert/strict";
import test from "node:test";
import { readFile } from "node:fs/promises";
import { cloudPage } from "./cloud-page.mjs";

test("cloudPage preserves CSP meta before the injected bootstrap script", async () => {
  const index = await readFile(new URL("../index.html", import.meta.url), "utf8");
  const cloud = cloudPage(index, "2026.01.01");
  const cspIdx = cloud.indexOf('http-equiv="Content-Security-Policy"');
  const scriptIdx = cloud.indexOf("<script>const startCloudPage");
  assert.ok(cspIdx >= 0, "expected CSP meta tag in cloud.html");
  assert.ok(scriptIdx > cspIdx, "expected bootstrap script to appear after CSP meta");
  assert.ok(
    cloud.includes("globalThis.__OPENSEEK_ASSET_BASE__ = base"),
    "expected cloudPage bootstrap to expose the release asset base path",
  );
  assert.ok(
    cloud.includes('"/console/releases/2026.01.01"'),
    "expected cloudPage bootstrap to pass the encoded release prefix",
  );
});

test("cloudPage preserves boot splash markup and styles", async () => {
  const index = await readFile(new URL("../index.html", import.meta.url), "utf8");
  const cloud = cloudPage(index, "2026.01.01");
  assert.ok(cloud.includes('id="boot-splash"'), "expected boot splash in cloud.html");
  assert.ok(cloud.includes('id="boot-splash-style"'), "expected boot splash style in cloud.html");
});
