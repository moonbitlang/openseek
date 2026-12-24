import { createHash } from "node:crypto";
import { cp, mkdir, readFile, readdir, stat, writeFile } from "node:fs/promises";
import { join } from "node:path";

export const ShareHashFile = ".hash";

export async function stageWebAssetTree(source, destination, profile) {
  // Both Desktop and Browser stage these trees before any release compression.
  await cp(source, destination, {
    recursive: true,
    filter: path => profile !== "release" || !path.endsWith(".map"),
  });
}

const ExpectedBuiltinSkills = {
  "moonbitlang-typst": {
    module: "moonbitlang/typst",
    version: "0.1.18",
    files: ["SKILL.md", ".mooncakes.json"],
  },
  "moonbitlang-office-cli": {
    module: "moonbitlang/office-cli",
    version: "0.3.5",
    files: [
      "SKILL.md",
      "references/office-pdf.md",
      "references/office-pptx.md",
      ".mooncakes.json",
    ],
  },
  "moonbit-community-proton": {
    module: "moonbit-community/proton",
    version: "0.2.0",
    files: ["SKILL.md", ".mooncakes.json"],
  },
  "moonbit-community-three": {
    module: "moonbit-community/three",
    version: "0.2.1",
    files: ["SKILL.md", ".mooncakes.json"],
  },
};

async function collectRegularFiles(directory, prefix = "") {
  const entries = await readdir(directory, { withFileTypes: true });
  entries.sort((a, b) => a.name < b.name ? -1 : a.name > b.name ? 1 : 0);
  const files = [];
  for (const entry of entries) {
    const name = `${prefix}${entry.name}`;
    const path = join(directory, entry.name);
    if (entry.isDirectory()) {
      if (entry.name === "_build") continue;
      files.push(...await collectRegularFiles(path, `${name}/`));
    } else if (entry.isFile()) {
      files.push(name);
    } else {
      throw new Error(`Bundled built-in skills must be regular files or directories: skills/${name}`);
    }
  }
  return files;
}

async function validateBuiltinSkills(source) {
  const skillsRoot = join(source, "skills");
  const rootStat = await stat(skillsRoot);
  if (!rootStat.isDirectory()) {
    throw new Error(`Bundled built-in skills path is not a directory: ${skillsRoot}`);
  }
  const actualFiles = await collectRegularFiles(skillsRoot);
  const expectedFiles = [];
  for (const [slug, spec] of Object.entries(ExpectedBuiltinSkills)) {
    for (const rel of spec.files) {
      expectedFiles.push(`${slug}/${rel}`);
    }
  }
  expectedFiles.sort((a, b) => a < b ? -1 : a > b ? 1 : 0);
  for (const file of expectedFiles) {
    const fullPath = join(skillsRoot, file);
    const info = await stat(fullPath);
    if (!info.isFile()) {
      throw new Error(`Bundled built-in skill entry is not a regular file: skills/${file}`);
    }
  }
  const expectedSet = new Set(expectedFiles);
  for (const file of actualFiles) {
    if (!expectedSet.has(file)) {
      throw new Error(`Unexpected file under bundled built-in skills: skills/${file}`);
    }
  }
  for (const [slug, spec] of Object.entries(ExpectedBuiltinSkills)) {
    const sidecarPath = join(skillsRoot, slug, ".mooncakes.json");
    let parsed;
    try {
      parsed = JSON.parse(await readFile(sidecarPath, "utf8"));
    } catch (error) {
      throw new Error(`Invalid JSON in skills/${slug}/.mooncakes.json: ${error.message}`);
    }
    if (
      parsed?.kind !== "standalone" ||
      parsed?.module !== spec.module ||
      parsed?.version !== spec.version
    ) {
      throw new Error(
        `Unexpected metadata in skills/${slug}/.mooncakes.json: expected standalone ${spec.module}@${spec.version}`,
      );
    }
  }
}

// Validate and copy the installation resource tree. The returned content hash
// identifies the copied snapshot independently of the MoonBit toolchain.
//
// A `_build` directory under the tree is a local build's leftover, not a
// resource: shipping it would both change the hash for no reason and let a
// later step write into the signed bundle, breaking its seal.
export async function stageResources(source, destination) {
  for (const entry of ["doc/moonbit/index.md", "doc/moonbit/language", "doc/moonbit/toolchain", "workflow"]) {
    await stat(join(source, entry));
  }
  await validateBuiltinSkills(source);
  const hash = createHash("sha256");
  async function visit(directory, prefix = "") {
    const entries = await readdir(directory, { withFileTypes: true });
    entries.sort((a, b) => a.name < b.name ? -1 : a.name > b.name ? 1 : 0);
    for (const entry of entries) {
      const name = `${prefix}${entry.name}`;
      const path = join(directory, entry.name);
      if (entry.isDirectory()) {
        if (entry.name === "_build") continue;
        await visit(path, `${name}/`);
      } else if (entry.isFile()) {
        hash.update(name).update("\0").update(await readFile(path)).update("\0");
      } else {
        throw new Error(`Bundled resources must be regular files or directories: ${name}`);
      }
    }
  }
  await visit(source);
  await cp(source, destination, {
    recursive: true,
    filter: path => !path.split(/[\\/]/).includes("_build"),
  });
  return hash.digest("hex");
}

// Stage the Desktop bundle's share seed: checked-in resources, the OpenSeek
// license (matching the standalone CLI archive so syncing into ~/.openseek/share
// preserves it), and the content hash stamp the host checks on startup.
export async function stageDesktopShare(source, licensePath, destination) {
  const baseHash = await stageResources(source, destination);
  const license = await readFile(licensePath);
  const licensesDir = join(destination, "licenses");
  await mkdir(licensesDir, { recursive: true });
  await writeFile(join(licensesDir, "OpenSeek-LICENSE"), license);
  const combined = createHash("sha256")
    .update(baseHash)
    .update("\0licenses/OpenSeek-LICENSE\0")
    .update(license)
    .digest("hex");
  await writeFile(join(destination, ShareHashFile), `${combined}\n`);
  return combined;
}
