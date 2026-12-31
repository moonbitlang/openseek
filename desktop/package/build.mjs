import { updateOrigin, windowsManifest } from "../scripts/windows-update.mjs";
import { cloudPage } from "./cloud-page.mjs";
import { createHash } from "node:crypto";
import { createReadStream, existsSync } from "node:fs";
import { chmod, cp, mkdir, readdir, readFile, rename, rm, writeFile } from "node:fs/promises";
import { delimiter, dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { parseArgs } from "node:util";
import { execFileSync, spawnSync } from "node:child_process";
import { stageDesktopShare, stageWebAssetTree } from "./resources.mjs";
import { OfficeFontFiles, resolveOfficeFontSource } from "./office_fonts.mjs";
import { OfficePdfArchive, stageOfficePdfAssets } from "./office_pdf.mjs";
import { reportNotarizationFailure } from "./notarization.mjs";

export const Hosts = {
  darwin: {
    command: "macos", platform: "macos-arm64", moonbit: "darwin-aarch64",
    esbuild: { package: "darwin-arm64", binary: "bin/esbuild",
      sha: "5d64cc9bc527d598450b5f8d47ff293eb9f3aea38dd9eff67fd55d228c5ccb43" },
  },
  linux: {
    command: "linux", platform: "linux-x64", moonbit: "linux-x86_64",
    esbuild: { package: "linux-x64", binary: "bin/esbuild",
      sha: "9ed00ab5330c94386f3273eda99a1fb0e8f37cfd6cb5270e4ad2fe3527da3546" },
  },
  win32: {
    command: "windows", platform: "windows-x64", moonbit: "windows-x86_64",
    esbuild: { package: "win32-x64", binary: "esbuild.exe",
      sha: "5c5d62da7572b57ddc1fa3caedc36c1218b5d8d02ce9c7ee70e3339fce4453c4" },
    // Bundled MinGit fallback for Windows hosts without a system Git install
    // (required by `moon` to fetch/update the Mooncakes registry index).
    git: {
      version: "2.56.1.windows.2",
      tag: "v2.56.1.windows.2",
      filename: "MinGit-2.56.1.2-64-bit.zip",
      url: "https://github.com/git-for-windows/git/releases/download/v2.56.1.windows.2/MinGit-2.56.1.2-64-bit.zip",
      sha: "e9a9cad9be796c049d2bf709aadb728d85615011675b8e0c67548bda66f30d28",
      sourceContact: "support@moonbitlang.com",
    },
  },
};

export function parseGitVersion(output) {
  const match = output.trim().match(/^git version\s+(\S+)/);
  return match ? match[1] : null;
}

export function minGitSourceOffer(git) {
  return [
    "Corresponding Source Code Offer for Bundled MinGit (GPLv2 Section 3(b))",
    "",
    "This MoonBit 365 Windows distribution bundles an unmodified copy of",
    `Git for Windows MinGit (${git.filename}, version ${git.version}).`,
    `Archive SHA-256: ${git.sha}`,
    "",
    "Git and accompanying GNU/MSYS2 components in this directory are licensed",
    "under the GNU General Public License, version 2 (and other open-source",
    "licenses). See LICENSE.txt in this directory for the full license texts.",
    "",
    "Upstream corresponding source repositories and build scripts:",
    `- Git for Windows release tag: https://github.com/git-for-windows/git/releases/tag/${git.tag}`,
    "- Git for Windows build scripts: https://github.com/git-for-windows/build-extra",
    "- Git for Windows SDK packages: https://github.com/git-for-windows/git-sdk-64",
    "",
    "Written Offer (GPLv2 Section 3(b)):",
    "For a period of at least three (3) years from the date you received this",
    "distribution, MoonBit will provide to any third party, upon request, a",
    "complete machine-readable copy of the corresponding source code for the",
    "GPL-covered components bundled in this directory, at no charge electronically",
    "or for a charge no more than the cost of physically performing source",
    "distribution.",
    "",
    `To request the corresponding source code, contact: ${git.sourceContact}`,
    "",
  ].join("\n");
}

const EsbuildVersion = "0.28.1";
// Binaryen 116 introduced final WasmGC binary opcodes and --enable-strings.
const MinWasmOptVersion = 116;
const WasmOptFlags = [
  "-Oz",
  "--enable-gc",
  "--enable-reference-types",
  "--enable-multivalue",
  "--enable-bulk-memory",
  "--enable-sign-ext",
  "--enable-nontrapping-float-to-int",
  "--enable-tail-call",
  "--enable-strings",
];

// A development build must not answer to the shipped application's identity.
// Proton derives the macOS permission grants and the application data
// directory from it, and locks the operating system's single-instance slot on
// it, so sharing the identity means a locally built app and the installed one
// hand each other their launches.
//
// A packaged app cannot choose its identity at startup: Proton reads it from
// the manifest inside the bundle and rejects
// any disagreement. So a development build is stamped here instead, from a
// generated copy of the project config. The suffix is what the host looks for
// when deciding whether to take part in single instance, so it is spelled in
// `desktop/app/main.mbt` too.
const DevelopmentSuffix = ".dev";
const DevelopmentConfig = "proton.project.dev.json";
const DevelopmentProduct = "MoonBit365Dev";

// Remove every `_build` directory under `root`. A packaged app must not carry
// one: it is a local build's leftover, it perturbs the resource hash, and a
// later step writing into it breaks the signature seal of the finished bundle.
async function pruneBuildDirs(root) {
  const pending = [root];
  while (pending.length > 0) {
    const dir = pending.pop();
    for (const entry of await readdir(dir, { withFileTypes: true })) {
      const path = join(dir, entry.name);
      if (!entry.isDirectory()) continue;
      if (entry.name === "_build") await removeBuildTree(path);
      else pending.push(path);
    }
  }
}

// Removal is retried because these trees are large and can report ENOTEMPTY
// while their own deletion is still settling.
async function removeBuildTree(path) {
  for (let attempt = 0; attempt < 5; attempt++) {
    try {
      await rm(path, { recursive: true, force: true });
      return;
    } catch (error) {
      if (error.code !== "ENOTEMPTY" && error.code !== "EBUSY") throw error;
      await new Promise(done => setTimeout(done, 100));
    }
  }
  throw new Error(`could not remove build output at ${path}`);
}

async function cleanPackageOutput(output, { staging = false, backups = false }) {
  let entries;
  try {
    entries = await readdir(output, { withFileTypes: true });
  } catch (error) {
    if (error.code === "ENOENT") return;
    throw error;
  }
  for (const entry of entries) {
    const lower = entry.name.toLowerCase();
    const isStaging = staging && entry.isDirectory() && lower.startsWith(".moonbit365") && lower.endsWith(".staging");
    const bare = lower.startsWith(".") ? lower.slice(1) : lower;
    const isBackup = backups && bare.startsWith("moonbit365") && bare.endsWith(".backup");
    if (isStaging || isBackup) await removeBuildTree(join(output, entry.name));
  }
}


// Shipped from desktop/pwa/ under /assets/; sw.js goes to the root, and the
// SVG sources, README and test stay behind.
const PwaFiles = ["manifest.json", "icon-192.png", "icon-512.png", "icon-maskable-512.png", "apple-touch-icon.png"];

// These archives already contain browser-ready distributions. Fetching the
// exact tarballs avoids installing a package manager or recreating its
// dependency graph during an application build.
const WebArchives = {
  katex: {
    filename: "katex-0.19.1.tgz",
    url: "https://registry.npmjs.org/katex/-/katex-0.19.1.tgz",
    sha: "24da5a599eb2fcede2e270b99a6ff48bca816beecc95feeb84e8cccbd1bb34fd",
    path: "katex",
  },
  pdfjs: OfficePdfArchive,
  snapdom: {
    filename: "snapdom-3.3.4.tgz",
    url: "https://registry.npmjs.org/@zumer/snapdom/-/snapdom-3.3.4.tgz",
    sha: "40cc15fd05c22ef9bafe37d5951462049e9765eb1f3e5b64b539313410c34d85",
    path: "snapdom",
  },
  xterm: {
    filename: "xterm-6.1.0-beta.304.tgz",
    url: "https://registry.npmjs.org/@xterm/xterm/-/xterm-6.1.0-beta.304.tgz",
    sha: "78a0c76c5bc068b55c9eedf892b87f784dd7226cac429815460e14e479362ea4",
    path: "node_modules/@xterm/xterm",
  },
  fit: {
    filename: "addon-fit-0.12.0-beta.301.tgz",
    url: "https://registry.npmjs.org/@xterm/addon-fit/-/addon-fit-0.12.0-beta.301.tgz",
    sha: "308544bafa603957b889d4a7a78284bb09feedabecdbf9d5a4054ee8c591019d",
    path: "node_modules/@xterm/addon-fit",
  },
  webLinks: {
    filename: "addon-web-links-0.13.0-beta.301.tgz",
    url: "https://registry.npmjs.org/@xterm/addon-web-links/-/addon-web-links-0.13.0-beta.301.tgz",
    sha: "673cbe9787e0a1c71d27752b72fb76a8115eac77cc9fbc824d5e11bc2a50c9d3",
    path: "node_modules/@xterm/addon-web-links",
  },
  webgl: {
    filename: "addon-webgl-0.20.0-beta.300.tgz",
    url: "https://registry.npmjs.org/@xterm/addon-webgl/-/addon-webgl-0.20.0-beta.300.tgz",
    sha: "0736eb452b084aa89bb831607acef30fec266e19f36597bc4a6cc5d2656472ef",
    path: "node_modules/@xterm/addon-webgl",
  },
  webFonts: {
    filename: "addon-web-fonts-0.2.0-beta.215.tgz",
    url: "https://registry.npmjs.org/@xterm/addon-web-fonts/-/addon-web-fonts-0.2.0-beta.215.tgz",
    sha: "78c2ac202e7f5a7ac515240e29150f153a7b508c6afa6b4394e6b225ba8c0129",
    path: "node_modules/@xterm/addon-web-fonts",
  },
  clipboard: {
    filename: "addon-clipboard-0.3.0-beta.303.tgz",
    url: "https://registry.npmjs.org/@xterm/addon-clipboard/-/addon-clipboard-0.3.0-beta.303.tgz",
    sha: "5b04b97ef62c7b061449c06f13cef47668a3284f821dae80acc2abe94d906f1e",
    path: "node_modules/@xterm/addon-clipboard",
  },
  unicode11: {
    filename: "addon-unicode11-0.10.0-beta.301.tgz",
    url: "https://registry.npmjs.org/@xterm/addon-unicode11/-/addon-unicode11-0.10.0-beta.301.tgz",
    sha: "5fae11627b59e4188f74fb3683e696ffa0f693a7788e6c126e7d45fdcbe38c23",
    path: "node_modules/@xterm/addon-unicode11",
  },
  mermaid: {
    filename: "mermaid-11.16.0.tgz",
    url: "https://registry.npmjs.org/mermaid/-/mermaid-11.16.0.tgz",
    sha: "ff48c94a0a0458b377a5187ad01407184d2a182e6476c2015b7068ff58355fae",
    path: "mermaid",
  },
  relativeTime: {
    filename: "relative-time-element-5.3.1.tgz",
    url: "https://registry.npmjs.org/@github/relative-time-element/-/relative-time-element-5.3.1.tgz",
    sha: "d99f62cc01067eb749b2807d620fce2f1782cd87af986beb9baa5cdc5ee2d4bc",
    path: "relative-time",
  },
};

function uiFontArchive(path, version, sha, styles = ["index.css"]) {
  const name = path.split("/")[1];
  const filename = `${name}-${version}.tgz`;
  return { name, path, filename, sha, styles, url: `https://registry.npmjs.org/${path}/-/${filename}` };
}

const UiFontArchives = [
  uiFontArchive("@fontsource-variable/google-sans-flex", "5.3.2", "375b7ad901e7d73317ffe6943644aa59b1123d2a45334c4ef6b1fb2acfd39d0b"),
  uiFontArchive("@fontsource-variable/noto-sans-sc", "5.3.1", "95a11c5bbacd9995d94fc8cf964ee687307aacf20957ca6a4a16077519388163"),
  uiFontArchive("@fontsource-variable/google-sans-code", "5.3.3", "0ab4fad60df5202880711c15e9a043c25060a514109b104ab700edcb184c33a4"),
];

export class Build {
  constructor(command, argv) {
    this.command = command;
    this.argv = argv;
    this.desktop = fileURLToPath(new URL("../", import.meta.url));
    this.app = join(this.desktop, "app");
    this.repo = resolve(this.desktop, "..");
    this.host = Hosts[process.platform];
    this.webTarget = join(this.desktop, "target");
    this.browserOutput = join(this.desktop, "dist/browser");
  }

  commandRun(program, args, { cwd = this.desktop, env = {} } = {}) {
    console.log(`$ ${program} ${args.join(" ")}`);
    const result = spawnSync(program, args, {
      cwd, env: { ...process.env, ...env }, stdio: "inherit", shell: false,
    });
    if (result.error) throw result.error;
    if (result.status !== 0) throw new Error(`${program} exited with ${result.status ?? result.signal}`);
  }

  commandOutput(program, args) {
    return execFileSync(program, args, { cwd: this.desktop, encoding: "utf8" });
  }

  parse() {
    const options = { help: { type: "boolean", short: "h" } };
    if (this.command === "browser") options["staging-dir"] = { type: "string" };
    options.release = { type: "boolean" };
    // A release-quality build can still take the development identity: it then
    // installs beside a shipped app instead of competing with it for the same
    // bundle id and single-instance slot.
    options["dev-identity"] = { type: "boolean" };
    if (this.command === "macos" || this.command === "windows") {
      options.target = { type: "string", multiple: true };
    }
    if (this.command === "macos") {
      options["no-open"] = { type: "boolean" };
      options.sign = { type: "string" };
      options.notarize = { type: "string" };
    }
    if (this.command === "windows") {
      options.sign = { type: "boolean" };
    }
    const { values } = parseArgs({ args: this.argv, options, strict: true });
    if (values.help) {
      const suffix = this.command === "macos"
        ? "[--release] [--dev-identity] [--target app|dmg|zip] [--sign IDENTITY] [--notarize PROFILE] [--no-open]"
        : this.command === "windows"
          ? "[--release] [--dev-identity] [--target app|zip|installer] [--sign]"
          : this.command === "browser" ? "[--release] [--dev-identity] [--staging-dir DIR]"
          : this.command === "linux" ? "[--release] [--dev-identity]" : "";
      console.log(`Usage: moon run ./desktop/package/${this.command} -- ${suffix}`.trim());
      return null;
    }
    if (values["staging-dir"]) {
      const staging = resolve(values["staging-dir"]);
      this.webTarget = join(staging, "target");
      this.browserOutput = join(staging, "browser");
    }
    const targets = values.target ?? (this.command === "macos" || this.command === "windows"
      ? ["app"] : []);
    const allowed = this.command === "macos"
      ? ["app", "dmg", "zip"] : ["app", "zip", "installer"];
    for (const target of targets) {
      if (!allowed.includes(target)) throw new Error(
        `unsupported ${this.command} package target '${target}'; expected ${allowed.join(", ")}`,
      );
    }
    if (values.notarize && !values.sign) throw new Error("--notarize requires --sign");
    if (values.notarize && !targets.includes("dmg")) throw new Error("--notarize requires --target dmg");
    if (this.command === "macos" && values.sign && !targets.some(target => target === "dmg" || target === "zip")) {
      throw new Error("--sign requires a distribution target (--target dmg or --target zip)");
    }
    if (this.command === "windows" && values.sign && !targets.some(target => target === "zip" || target === "installer" || target === "app")) {
      throw new Error("--sign requires a Windows package target (--target app, --target zip, or --target installer)");
    }
    return { release: values.release ?? false, devIdentity: values["dev-identity"] ?? false,
      targets, sign: values.sign, notarize: values.notarize, open: !values["no-open"] };
  }

  async proton(args, env = {}) {
    const manifest = await readFile(join(this.app, "moon.mod"), "utf8");
    const version = manifest.match(/"moonbit-community\/proton@([^\"]+)"/)?.[1];
    if (!version) throw new Error("desktop/app/moon.mod does not pin proton");
    await this.commandRun("moonx", [`moonbit-community/proton_cli@${version}`, ...args], { env });
  }

  async digest(path) {
    const hash = createHash("sha256");
    for await (const chunk of createReadStream(path)) hash.update(chunk);
    return hash.digest("hex");
  }

  async download(url, path, expected) {
    if (existsSync(path) && (!expected || await this.digest(path) === expected)) return;
    await rm(path, { force: true });
    await mkdir(dirname(path), { recursive: true });
    const partial = `${path}.part`;
    await rm(partial, { force: true });
    const curl = process.platform === "win32" ? "curl.exe" : "curl";
    await this.commandRun(curl, ["-fL", "--retry", "5", "--retry-all-errors",
      "--retry-delay", "2", "--connect-timeout", "30", url, "-o", partial]);
    await rename(partial, path);
    // Never package bytes that do not match the checked-in upstream digest.
    if (expected && await this.digest(path) !== expected) {
      await rm(path, { force: true });
      throw new Error(`SHA-256 mismatch for ${path}`);
    }
  }

  officeViewerSource() {
    return join(this.repo, ".mooncakes", "moonbit-community", "office-viewer");
  }

  officeFontSource() {
    return resolveOfficeFontSource(
      join(this.officeViewerSource(), "public", "fonts"),
    );
  }

  async webAssets() {
    if (!this.host) throw new Error(`browser assets cannot build on ${process.platform}/${process.arch}`);
    const vendor = join(this.webTarget, "vendor-web");
    const work = join(vendor, "work");
    const output = join(this.webTarget, "web");

    // Cache only verified archives. Extraction and generated outputs are
    // recreated so an interrupted build cannot leave a partial asset tree.
    await rm(work, { recursive: true, force: true });
    await rm(output, { recursive: true, force: true });
    await mkdir(work, { recursive: true });
    await mkdir(output, { recursive: true });
    for (const archive of [...Object.values(WebArchives), ...UiFontArchives]) {
      const cached = join(vendor, "cache", archive.filename);
      await this.download(archive.url, cached, archive.sha);
      const extracted = join(work, archive.path);
      await mkdir(extracted, { recursive: true });
      await this.commandRun("tar", ["-xf", cached, "-C", extracted, "--strip-components=1"]);
    }

    const esbuild = this.host.esbuild;
    const esbuildArchive = join(vendor, "cache", `esbuild-${esbuild.package}-${EsbuildVersion}.tgz`);
    await this.download(
      `https://registry.npmjs.org/@esbuild/${esbuild.package}/-/${esbuild.package}-${EsbuildVersion}.tgz`,
      esbuildArchive,
      esbuild.sha,
    );
    const esbuildRoot = join(work, "esbuild");
    await mkdir(esbuildRoot, { recursive: true });
    await this.commandRun("tar", ["-xf", esbuildArchive, "-C", esbuildRoot, "--strip-components=1"]);
    const esbuildBinary = join(esbuildRoot, esbuild.binary);
    if (process.platform !== "win32") await chmod(esbuildBinary, 0o755);
    // web() minifies the browser bundle with the same verified binary.
    this.esbuildBinary = esbuildBinary;

    // Keep package imports out of app.css so dev can load its source directly;
    // both hosts use this font bundle with Fontsource's weights and Unicode ranges.
    const uiFontsEntry = join(work, "ui-fonts.css");
    await writeFile(uiFontsEntry, UiFontArchives.flatMap(({ path, styles }) =>
      styles.map(style => `@import "./${path}/${style}";`)).join("\n"));
    for (const [entry, name] of [
      [uiFontsEntry, "ui-fonts.css"],
      [join(this.desktop, "app.css"), "app.css"],
      [join(this.desktop, "frontend/build/viewer.css"), "viewer.css"],
    ]) {
      await this.commandRun(esbuildBinary, [entry, "--bundle", "--external:*.ttf",
        "--loader:.woff2=file", "--loader:.woff=file", "--asset-names=fonts/ui/[name]-[hash]",
        "--loader:.png=dataurl", `--outfile=${join(output, name)}`]);
    }
    const fontLicenses = join(output, "fonts", "LICENSES");
    await mkdir(fontLicenses, { recursive: true });
    for (const { name, path } of UiFontArchives) {
      await cp(join(work, path, "LICENSE"), join(fontLicenses, `${name}-OFL.txt`));
    }
    const officeFonts = this.officeFontSource();
    for (const name of OfficeFontFiles) {
      await cp(join(officeFonts, name), join(output, "fonts", name));
    }
    for (const file of ["page-thumbnails.js", "page-thumbnails.css"]) {
      await cp(join(this.officeViewerSource(), "public", file), join(output, file));
    }
    await cp(join(this.officeViewerSource(), "public", "licenses"),
      join(output, "licenses/office-viewer"), { recursive: true });
    await mkdir(join(output, "vendor/katex"), { recursive: true });
    await cp(join(work, "katex/dist/katex.min.css"), join(output, "vendor/katex/katex.min.css"));
    await cp(join(work, "katex/LICENSE"), join(output, "vendor/katex/LICENSE"));
    const katexFonts = join(work, "katex/dist/fonts");
    await cp(katexFonts, join(output, "vendor/katex/fonts"), {
      recursive: true,
      filter: source => source === katexFonts || source.endsWith(".woff2"),
    });
    await cp(join(work, "katex/dist/contrib/copy-tex.min.js"), join(output, "vendor/katex/copy-tex.min.js"));
    await cp(join(work, "snapdom/dist/snapdom.js"), join(output, "snapdom.js"));
    await cp(join(work, "snapdom/LICENSE"), join(output, "snapdom.LICENSE"));
    await stageOfficePdfAssets(
      join(work, "pdfjs"), output,
      join(this.officeViewerSource(), "public", "pdf-runtime.js"),
    );
    await cp(join(this.desktop, "frontend/build/xterm-entry.js"), join(work, "xterm-entry.js"));
    await cp(join(this.desktop, "frontend/build/xterm.css"), join(work, "xterm.css"));
    await this.commandRun(esbuildBinary, [join(work, "xterm-entry.js"), "--bundle",
      "--format=iife", "--platform=browser", "--minify",
      `--outfile=${join(output, "xterm.js")}`]);
    await this.commandRun(esbuildBinary, [join(work, "xterm.css"), "--bundle", "--minify",
      `--outfile=${join(output, "xterm.css")}`]);

    const mermaid = join(output, "mermaid");
    await mkdir(join(mermaid, "chunks"), { recursive: true });
    await cp(join(work, "mermaid/dist/mermaid.esm.min.mjs"), join(mermaid, "mermaid.esm.min.mjs"));
    await cp(join(work, "mermaid/dist/chunks/mermaid.esm.min"), join(mermaid, "chunks/mermaid.esm.min"), { recursive: true });
    await cp(join(work, "mermaid/LICENSE"), join(mermaid, "LICENSE"));
    await cp(join(work, "relative-time/dist/bundle.js"), join(output, "relative-time.js"));
    await cp(join(work, "relative-time/LICENSE"), join(output, "relative-time.LICENSE"));
  }

  async web(profile, browser = false) {
    const release = profile === "release" ? ["--release"] : [];
    // Build first: this is what resolves the Mooncakes dependencies, and
    // webAssets() stages the Office viewer's PDF runtime from the resolved
    // package. A checkout that has not built yet has no `.mooncakes` tree.
    await this.commandRun("moon", ["build", "frontend", "frontend/pdf_worker", "--target", "js", ...release], {
      cwd: this.desktop,
    });
    await this.webAssets();
    // The diagram module holds the WasmGC renderers frontend.js loads on the
    // first diagram; boot names /assets/diagrams.wasm.
    await this.commandRun("moon", ["build", "cmd/viz_app", "--target", "js", ...release], { cwd: this.repo });
    await this.commandRun("moon", ["build", "editor/diagrams", "--target", "wasm-gc", ...release], { cwd: this.repo });
    if (browser) {
      // The console bundle openseek-api serves: the same document and
      // frontend.js the packaged app loads, so the e2e suite can drive one
      // staging directory either as a browser console against a mocked relay
      // WebSocket or as the window against a stubbed proton bridge.
      const output = this.browserOutput;
      await rm(output, { recursive: true, force: true });
      await this.stageFrontend(output, profile, profile === "release");
      const release = process.env.SEEKMOON_BROWSER_RELEASE;
      if (profile === "release" && release) {
        const index = await readFile(join(output, "index.html"), "utf8");
        await writeFile(join(output, "cloud.html"), cloudPage(index, release));
      }
      return;
    }
  }

  // The unminified MoonBit output of the frontend executable.
  frontendBundle(profile) {
    return join(this.repo, `_build/js/${profile}/build/openseek_desktop/frontend/frontend.js`);
  }

  // The WasmGC module of the diagram renderers.
  diagramsBundle(profile) {
    return join(this.repo, `_build/wasm-gc/${profile}/build/moonbitlang/editor-diagrams/editor-diagrams.wasm`);
  }

  // Verify that `wasm-opt` is available on PATH and new enough for WasmGC.
  requireWasmOpt() {
    const result = spawnSync("wasm-opt", ["--version"], { encoding: "utf8", shell: false });
    if (result.error) {
      throw new Error(
        `wasm-opt >= ${MinWasmOptVersion} (Binaryen) is required for release browser builds ` +
        `(install via \`brew install binaryen\` or from https://github.com/WebAssembly/binaryen/releases): ${result.error.message}`,
      );
    }
    const output = `${result.stdout ?? ""}${result.stderr ?? ""}`.trim();
    const match = output.match(/wasm-opt\s+version\s+(\d+)/i);
    const version = match ? Number.parseInt(match[1], 10) : NaN;
    if (result.status !== 0 || !Number.isFinite(version) || version < MinWasmOptVersion) {
      throw new Error(
        `wasm-opt >= ${MinWasmOptVersion} is required for release browser builds; got "${output || `exit ${result.status}`}"`,
      );
    }
    return "wasm-opt";
  }

  // Every host serves one frontend: the document at its page routes and its
  // resources under the fixed /assets/ prefix that index.html names.
  async stageFrontend(output, profile, minify = false) {
    const assets = join(output, "assets");
    await mkdir(assets, { recursive: true });
    await cp(join(this.desktop, "index.html"), join(output, "index.html"));
    const worker = join(dirname(this.frontendBundle(profile)), "pdf_worker/pdf_worker.js");
    const workerOutput = join(assets, "pdf-worker.js");
    if (minify) {
      // Keep the compiler's IIFE scope; only minify, never bundle/tree-shake.
      await this.commandRun(this.esbuildBinary, [
        this.frontendBundle(profile), "--minify", "--format=iife", "--platform=browser",
        `--define:globalThis.__SEEKMOON_BROWSER_RELEASE__=${JSON.stringify(process.env.SEEKMOON_BROWSER_RELEASE || "unknown")}`,
        `--outfile=${join(assets, "frontend.js")}`,
      ]);
      await this.commandRun(this.esbuildBinary, [
        worker, "--minify", "--platform=browser", `--outfile=${workerOutput}`,
      ]);
      const wasmOpt = this.requireWasmOpt();
      await this.commandRun(wasmOpt, [
        ...WasmOptFlags,
        this.diagramsBundle(profile),
        "-o",
        join(assets, "diagrams.wasm"),
      ]);
    } else {
      await cp(this.frontendBundle(profile), join(assets, "frontend.js"));
      await cp(worker, workerOutput);
      await cp(this.diagramsBundle(profile), join(assets, "diagrams.wasm"));
    }
    await this.sharedWeb(assets, profile);
    // The web app manifest and its icons; index.html links them.
    for (const name of PwaFiles) {
      await cp(join(this.desktop, "pwa", name), join(assets, name));
    }
    // The push service worker sits beside the document, not under /assets/:
    // a worker's default scope is its own directory, and it must cover every
    // application route.
    await cp(join(this.desktop, "pwa/sw.js"), join(output, "sw.js"));
    // Cloud snapshot export reads the standalone renderer from /assets/viz/.
    await mkdir(join(assets, "viz"), { recursive: true });
    await cp(join(this.repo, "web/index.html"), join(assets, "viz/index.html"));
    await cp(join(this.repo, `_build/js/${profile}/build/moonbitlang/openseek-viz-app/openseek-viz-app.js`), join(assets, "viz/viz_app.js"));
  }

  async sharedWeb(output, profile) {
    const generated = join(this.webTarget, "web");
    for (const name of ["app.css", "ui-fonts.css", "viewer.css", "xterm.js", "xterm.css", "relative-time.js", "relative-time.LICENSE", "snapdom.js", "snapdom.LICENSE", "page-thumbnails.js", "page-thumbnails.css"]) {
      await cp(join(generated, name), join(output, name));
    }
    await cp(join(this.desktop, "styles/skills-compact.css"), join(output, "skills-compact.css"));
    await cp(join(this.repo, "editor/viewer/browser/view/codicon/codicon.ttf"), join(output, "codicon.ttf"));
    const fonts = join(generated, "fonts");
    if (!OfficeFontFiles.every(name => existsSync(join(fonts, name)))) {
      throw new Error(`generated Office font assets are missing under ${fonts}`);
    }
    await cp(join(generated, "pdf-runtime.js"), join(output, "pdf-runtime.js"));
    for (const name of ["fonts", "licenses/office-viewer", "vendor/pdfjs", "vendor/katex", "mermaid"]) {
      await stageWebAssetTree(join(generated, name), join(output, name), profile);
    }
  }

  async native(profile) {
    const release = profile === "release" ? ["--release"] : [];
    const env = this.command === "macos" ? { MACOSX_DEPLOYMENT_TARGET: "12.0" } : {};
    await this.proton(["setup"], env);
    if (this.command === "macos") {
      await this.commandRun("moon", ["build", ".", "--target", "native", "--target-dir", "desktop/target/moonbuild/macos-12.0", ...release], { cwd: this.repo, env });
      return join(this.desktop, `target/moonbuild/macos-12.0/native/${profile}/build/moonbitlang/openseek/openseek.exe`);
    }
    // Proton package builds the Windows app with its icon resources below.
    if (this.command !== "windows") {
      await this.commandRun("moon", ["build", ".", "--target", "native", ...release], { cwd: this.app });
    }
    await this.commandRun("moon", ["build", ".", "--target", "native", ...release], { cwd: this.repo });
    return join(this.repo, `_build/native/${profile}/build/moonbitlang/openseek/openseek.exe`);
  }

  async vendors() {
    const version = (await readFile(join(this.desktop, ".moonbit-version"), "utf8")).trim();
    const archiveExt = this.command === "windows" ? "zip" : "tar.gz";
    const cache = join(this.desktop, "target/moonbit/cache");
    const binary = join(cache, `moonbit-${this.host.moonbit}-${version}.${archiveExt}`);
    const core = join(cache, `core-${version}.${archiveExt}`);
    const encoded = encodeURIComponent(version);
    await this.download(`https://cli.moonbitlang.com/binaries/${encoded}/moonbit-${this.host.moonbit}.${archiveExt}`, binary);
    await this.download(`https://cli.moonbitlang.com/cores/core-${encoded}.${archiveExt}`, core);
    const seed = join(this.desktop, `target/moonbit/${this.host.platform}/seed`);
    await rm(seed, { recursive: true, force: true });
    await mkdir(join(seed, "lib"), { recursive: true });
    await this.commandRun("tar", ["-xf", binary, "-C", seed]);
    await this.commandRun("tar", ["-xf", core, "-C", join(seed, "lib")]);
    await rm(join(seed, "lib/core/_build"), { recursive: true, force: true });

    if (this.command !== "windows") await this.commandRun("chmod", ["-R", "+x", join(seed, "bin")]);
    const compiler = join(seed, `bin/moonc${this.command === "windows" ? ".exe" : ""}`);
    const actual = (await this.commandOutput(compiler, ["-v"])).trim().split(/\s+/)[0].replace(/^v/, "");
    if (actual !== version) {
      await rm(binary, { force: true });
      await rm(core, { force: true });
      throw new Error(`downloaded MoonBit ${actual}, expected ${version}`);
    }
    await writeFile(
      join(seed, ".openseek-moonbit-seed-version"),
      `${version}\n`,
    );
    const gitSeed = this.host.git ? await this.vendorGit(this.host.git) : null;
    return { seed, gitSeed };
  }

  async vendorGit(git) {
    const cache = join(this.desktop, "target/git/cache");
    const archive = join(cache, git.filename);
    await this.download(git.url, archive, git.sha);
    const seed = join(this.desktop, `target/git/${this.host.platform}/seed`);
    await rm(seed, { recursive: true, force: true });
    await mkdir(seed, { recursive: true });
    await this.commandRun("tar", ["-xf", archive, "-C", seed]);
    const executable = join(seed, "cmd/git.exe");
    const license = join(seed, "LICENSE.txt");
    if (!existsSync(executable) || !existsSync(license)) {
      await rm(archive, { force: true });
      throw new Error(`extracted MinGit archive is missing cmd/git.exe or LICENSE.txt`);
    }
    const actual = parseGitVersion(await this.commandOutput(executable, ["--version"]));
    if (actual !== git.version) {
      await rm(archive, { force: true });
      throw new Error(`downloaded MinGit ${actual ?? "<unknown>"}, expected ${git.version}`);
    }
    await writeFile(join(seed, "SOURCE-OFFER.txt"), minGitSourceOffer(git));
    return seed;
  }

  async stage(profile, engine, vendors) {
    const root = join(this.desktop, "seekmoon");
    await rm(root, { recursive: true, force: true });
    await mkdir(join(root, "web/viz"), { recursive: true });
    await mkdir(join(root, "bin"), { recursive: true });
    await cp(join(this.desktop, "skills"), join(root, "skills"), { recursive: true });
    await this.stageFrontend(join(root, "web"), profile);
    await cp(join(this.repo, "web/index.html"), join(root, "web/viz/index.html"));
    await cp(join(this.repo, `_build/js/${profile}/build/moonbitlang/openseek-viz-app/openseek-viz-app.js`), join(root, "web/viz/viz_app.js"));
    const suffix = this.command === "windows" ? ".exe" : "";
    await cp(engine, join(root, `bin/openseek${suffix}`));
    // Stage the share/ seed synced to ~/.openseek/share on startup.
    await stageDesktopShare(join(this.repo, "share"), join(this.repo, "LICENSE"), join(root, "share"));
    await cp(vendors.seed, join(root, `toolchains/moonbit/${this.host.platform}`), { recursive: true, dereference: true });
    if (vendors.gitSeed) {
      await cp(vendors.gitSeed, join(root, `toolchains/git/${this.host.platform}`), { recursive: true, dereference: true });
    }
    // Build output anywhere in the staged tree poisons the finished bundle: a
    // later step writes into it and the signature seal no longer matches. The
    // copy filter above cannot be relied on for this, and removing the seeded
    // toolchain's `_build` can fail with ENOTEMPTY, so the sweep runs last and
    // retries; a tree that cannot be cleaned fails the build instead of
    // shipping. The toolchain is swept here too: `package` initializes it from
    // this clean state, so what the bundle carries is exactly that output.
    await pruneBuildDirs(join(root, "share"));
    await pruneBuildDirs(join(root, "toolchains"));
    // Keep `bin/openseek.exe` on Windows' default console subsystem: the GUI
    // host launches it with `CREATE_NO_WINDOW`, giving it a headless console
    // that all descendant tools inherit without opening console windows.
    if (this.command !== "windows") {
      await chmod(join(root, "bin/openseek"), 0o755);
    }
  }

  // The engine runs the packaged toolchain where it sits: `MOON_HOME` names the
  // seed and `moon` comes from the seed's own `bin`. Before it does, it asks for
  // `.openseek-moonbit-bundle-version` and for one bundled core prelude per
  // target, and treats a seed without them as not yet usable — it builds the
  // core bundles on first use, into whatever `MOON_HOME` names.
  //
  // When that name is the bundle, the build writes `lib/core/_build` into a tree
  // Proton has already signed, and packaging dies at "verify application
  // signature failed" with "a sealed resource is missing or invalid", naming a
  // `_build` file and nothing else. It is intermittent because it races whichever
  // run touches the seed first. Shipping the seed already initialized — the same
  // two `moon bundle` passes and the same stamp — leaves no first run to race.
  async initializeToolchain() {
    const toolchain = join(this.desktop, `seekmoon/toolchains/moonbit/${this.host.platform}`);
    const binDir = join(toolchain, "bin");
    const moon = join(binDir, this.command === "windows" ? "moon.exe" : "moon");
    const seedStamp = join(toolchain, ".openseek-moonbit-seed-version");
    if (!existsSync(moon) || !existsSync(seedStamp)) return;
    const env = {
      MOON_HOME: toolchain,
      PATH: `${binDir}${delimiter}${process.env.PATH ?? ""}`,
    };
    // Core is a standalone module, so both passes run offline against the seed
    // and write only below the toolchain they were given.
    const core = join(toolchain, "lib/core");
    await this.commandRun(moon, ["bundle", "--warn-list", "-a", "--all"], { cwd: core, env });
    await this.commandRun(
      moon,
      ["bundle", "--warn-list", "-a", "--target", "wasm-gc", "--quiet"],
      { cwd: core, env },
    );
    const version = (await readFile(seedStamp, "utf8")).trim();
    // Written last, exactly as the engine writes it: the stamp is its evidence
    // that the bundles above are complete.
    await writeFile(join(toolchain, ".openseek-moonbit-bundle-version"), `version=${version}`);
  }

  // Derive the project config a development build runs under: the checked-in
  // one with its own identity and product name, and everything else carried
  // over rather than duplicated.
  //
  // The output directory is deliberately left alone. The product name already
  // keeps a development bundle from overwriting a release one, and moving the
  // output would strand every consumer that knows where packaging writes.
  //
  // One identity covers every development build. It only has to differ from
  // the shipped one, because a development build does not take part in single
  // instance at all: nothing is competing for the identity, so nothing has to
  // tell one development build from the next.
  async developmentConfig() {
    const config = JSON.parse(await readFile(join(this.desktop, "proton.project.json"), "utf8"));
    config.identifier = `${config.identifier}${DevelopmentSuffix}`;
    config.package.product_name = DevelopmentProduct;
    // The generated config has to sit beside the one it derives from: every
    // relative path in a project config — the backend package, icons, staged
    // resources, the signing list, the output directory — resolves against the
    // directory holding the config itself.
    await writeFile(join(this.desktop, DevelopmentConfig), `${JSON.stringify(config, null, 2)}\n`);
    return DevelopmentConfig;
  }

  async package(options) {
    if (!this.host || this.host.command !== this.command) throw new Error(`${this.command} packaging cannot run on ${process.platform}/${process.arch}`);
    if ((this.command === "macos" && process.arch !== "arm64") || (this.command !== "macos" && process.arch !== "x64")) {
      throw new Error(`${this.command} packaging does not support ${process.arch}`);
    }
    const profile = options.release ? "release" : "debug";
    // A development identity is about installability, not optimizations: a
    // release build can take it so the artifact keeps production speed while
    // staying a separate app from the shipped one.
    const devIdentity = !options.release || options.devIdentity;
    const product = devIdentity ? DevelopmentProduct : "MoonBit365";
    const output = join(this.desktop, "dist");
    // Proton's promote() renames a prior bundle to `<product>.app.backup` and
    // swallows deletion failures. A partially deleted backup loses its bundled
    // `lib/core/moon.mod` boundary and breaks MoonBit package discovery, so clear
    // leftover backups before running `moon build`.
    await cleanPackageOutput(output, { backups: true });
    await this.web(profile);
    const engine = await this.native(profile);
    const vendors = await this.vendors();
    await this.stage(profile, engine, vendors);
    if (this.command === "windows" && !devIdentity && process.env.OPENSEEK_WINDOWS_UPDATE_PUBLIC_KEY?.trim()) {
      const endpoint = process.env.OPENSEEK_WINDOWS_UPDATE_ENDPOINT?.trim()
        || `${updateOrigin}/desktop/releases/latest/${windowsManifest}`;
      await writeFile(join(this.desktop, "seekmoon/windows-update-channel.json"), JSON.stringify({
        endpoint, public_key: process.env.OPENSEEK_WINDOWS_UPDATE_PUBLIC_KEY,
      }));
    }
    await this.initializeToolchain();
    // The toolchain's bundles are the one `_build` the bundle is meant to carry,
    // and they are the reason it carries none anywhere else: a checker that
    // noticed the freshly staged sources can have written output under `share`
    // while that build ran, and Proton signs whatever is there.
    await pruneBuildDirs(join(this.desktop, "seekmoon/share"));
    const formats = this.command === "macos"
      ? ["app", ...options.targets.filter(target => target !== "app")]
      : this.command === "windows"
        ? options.targets.map(target => target === "installer" ? "nsis" : target)
        : ["appimage"];
    const config = devIdentity ? await this.developmentConfig() : "proton.project.json";
    const env = {};
    if (this.command === "macos") {
      // LLDB may attach to a running development app. Keep get-task-allow
      // out of the shipped app by selecting its entitlements separately.
      env.PROTON_MACOS_ENTITLEMENTS = join(this.desktop, "package/macos",
        devIdentity ? "MoonBit365Dev.entitlements" : "MoonBit365.entitlements");
    }
    if (this.command === "macos" && options.sign) env.PROTON_MACOS_SIGNING_IDENTITY = options.sign;
    if (options.notarize) env.PROTON_NOTARY_PROFILE = options.notarize;
    if (this.command === "macos") env.MACOSX_DEPLOYMENT_TARGET = "12.0";
    if (this.command === "linux") {
      const tool = join(this.desktop, "target/tools/appimagetool");
      await this.download("https://github.com/AppImage/appimagetool/releases/download/continuous/appimagetool-x86_64.AppImage", tool);
      await chmod(tool, 0o755);
      env.PATH = `${dirname(tool)}:${process.env.PATH}`;
      env.APPIMAGE_EXTRACT_AND_RUN = "1";
    }
    const startedAt = new Date();
    // Proton reuses its staging directory inside the output folder. A run that
    // failed midway leaves build output there, and the next run then signs over
    // files that are not part of the new app — which surfaces as
    // "a sealed resource is missing or invalid". Clearing staging and leftover
    // backups first makes every package run independent of the previous one.
    await cleanPackageOutput(output, { staging: true, backups: true });
    try {
      const args = ["-C", ".", "package", "--config", config];
      for (const target of new Set(formats)) args.push("--format", target);
      if (options.release) args.push("--release");
      if (options.sign) args.push("--sign");
      if (options.notarize) args.push("--notarize");
      await this.proton(args, env);
    } catch (error) {
      if (options.notarize) {
        try {
          const report = await reportNotarizationFailure({
            artifact: join(this.desktop, "dist", `${product}.dmg`),
            profile: process.env.PROTON_MACOS_NOTARY_PROFILE?.trim() || options.notarize,
            startedAt,
          });
          if (report) console.error(`Apple notarization report:\n${JSON.stringify(report, null, 2)}`);
          else console.error("No Apple notarization report matched this build's DMG.");
        } catch (diagnosticError) {
          console.error(`Could not retrieve Apple notarization report: ${diagnosticError.message}`);
        }
      }
      await cleanPackageOutput(output, { backups: true }).catch(cleanupError => {
        console.error(`Could not clean leftover package backup: ${cleanupError.message}`);
      });
      throw error;
    }
    // Proton's promote() ignores remove_tree errors on `<artifact>.backup`.
    // Retry cleanup here and fail loudly if a backup tree still remains (for
    // example, while an older app bundle is still running).
    await cleanPackageOutput(output, { backups: true });
    const bundle = `dist/${product}.app`;
    if (this.command === "macos" && options.open) await this.commandRun("open", [join(this.desktop, bundle)]);
  }

  async run() {
    if (!["macos", "windows", "linux", "browser"].includes(this.command)) {
      throw new Error("expected build command: macos, windows, linux, or browser");
    }
    const options = this.parse();
    if (!options) return;
    if (this.command === "browser") {
      await cleanPackageOutput(join(this.desktop, "dist"), { backups: true });
      return await this.web(options.release ? "release" : "debug", true);
    }
    await this.package(options);
  }
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  try {
    await new Build(process.argv[2], process.argv.slice(3)).run();
  } catch (error) {
    console.error(`error: ${error.message}`);
    process.exitCode = 1;
  }
}
