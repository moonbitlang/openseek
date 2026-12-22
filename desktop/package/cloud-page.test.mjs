import assert from "node:assert/strict";
import test from "node:test";
import { readFile } from "node:fs/promises";
import vm from "node:vm";
import { cloudPage } from "./cloud-page.mjs";

function extractBootstrapScript(html) {
  const match = html.match(/<script>(const startCloudPage = [\s\S]*?)<\/script>/);
  assert.ok(match, "expected injected startCloudPage script");
  return match[1];
}

function runBootstrap(script, { origin, failCdn = false }) {
  const preloads = [];
  const stylesheets = [];
  const head = {
    append(el) {
      if (el.rel === "preload" || el.rel === "modulepreload") {
        preloads.push(el);
        queueMicrotask(() => {
          if (failCdn && el.href.startsWith("https://seekmoon-assets.moonbitlang.cn/")) {
            el.onerror?.(new Error("cors blocked"));
          } else {
            el.onload?.();
          }
        });
      } else if (el.rel === "stylesheet") {
        stylesheets.push(el);
      }
    },
  };
  const document = {
    head,
    createElement(tag) {
      assert.equal(tag, "link");
      return {
        relList: { supports: () => true },
        rel: "",
        as: "",
        crossOrigin: "",
        href: "",
        onload: null,
        onerror: null,
      };
    },
  };
  vm.runInNewContext(script, {
    location: { origin },
    document,
    setTimeout,
    clearTimeout,
  });
  return { preloads, stylesheets };
}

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

test("cloudPage enables CDN preloads on both moonbit365.com and moonbit365.cn", async () => {
  const index = await readFile(new URL("../index.html", import.meta.url), "utf8");
  const script = extractBootstrapScript(cloudPage(index, "vbrowser-10.1"));

  for (const origin of ["https://moonbit365.com", "https://moonbit365.cn"]) {
    const { preloads } = runBootstrap(script, { origin });
    assert.ok(
      preloads.some(
        el =>
          el.href ===
          "https://seekmoon-assets.moonbitlang.cn/console/releases/vbrowser-10.1/assets/frontend.js",
      ),
      `expected CDN preload for ${origin}`,
    );
  }

  const { preloads: nonProd } = runBootstrap(script, { origin: "http://127.0.0.1:3000" });
  assert.ok(
    nonProd.every(el => el.href.startsWith("/console/releases/vbrowser-10.1/assets/")),
    "expected non-production origins to stay same-origin",
  );
});

test("cloudPage falls back to same-origin assets when CDN preload fails on moonbit365.cn", async () => {
  const index = await readFile(new URL("../index.html", import.meta.url), "utf8");
  const script = extractBootstrapScript(cloudPage(index, "vbrowser-10.1"));

  const { preloads, stylesheets } = runBootstrap(script, {
    origin: "https://moonbit365.cn",
    failCdn: true,
  });
  await new Promise(resolve => setTimeout(resolve, 20));
  assert.ok(
    preloads.some(
      el => el.href === "/console/releases/vbrowser-10.1/assets/frontend.js",
    ),
    "expected same-origin fallback preload when CDN fails",
  );
  assert.ok(
    stylesheets.every(el => el.href.startsWith("/console/releases/vbrowser-10.1/assets/")),
    "expected stylesheets to resolve to same-origin fallback URLs",
  );
});
