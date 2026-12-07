import { readFile } from "node:fs/promises";

export async function protonVersion() {
  const manifest = await readFile(new URL("../app/moon.mod", import.meta.url), "utf8");
  const version = manifest.match(/"moonbit-community\/proton@([^"]+)"/)?.[1];
  if (!version) throw new Error("desktop/app/moon.mod does not pin proton");
  return version;
}
