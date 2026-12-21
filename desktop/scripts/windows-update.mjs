// Sign the final NSIS installer and the exact schema 3 document Proton fetches.
// node windows-update.mjs X.Y.Z /path/to/setup.exe https://host/vX.Y.Z/setup.exe
import { constants, createHash, createPublicKey, createSign, createVerify, sign, verify } from "node:crypto";
import { createReadStream } from "node:fs";
import { writeFile } from "node:fs/promises";
import { dirname, join } from "node:path";
import { pathToFileURL } from "node:url";

export const updateOrigin = "https://download.moonbitlang.cn";
export const windowsManifest = "windows-update.json";
export const windowsSignature = windowsManifest + ".sig";

function rsaPublicKey(pem) {
  if (!/^-----BEGIN (?:RSA )?PUBLIC KEY-----/.test(pem?.trim() ?? "")) {
    throw new Error("OPENSEEK_WINDOWS_UPDATE_PUBLIC_KEY must contain a public PEM key");
  }
  const key = createPublicKey(pem);
  if (key.asymmetricKeyType !== "rsa" || key.asymmetricKeyDetails.modulusLength < 2048) {
    throw new Error("Proton requires an RSA public key of at least 2048 bits");
  }
  return { key, padding: constants.RSA_PKCS1_PADDING };
}

function signatureBytes(text) {
  if (!/^(?:[0-9a-f]{2})+$/.test(text)) throw new Error("Invalid hexadecimal Windows update signature");
  return Buffer.from(text, "hex");
}

function validateTarget(version, url) {
  if (!/^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)$/.test(version) ||
      version.split(".").some(part => Number(part) > 2147483647)) {
    throw new Error(`Invalid Proton update version: ${version}`);
  }
  if (new URL(url).protocol !== "https:") throw new Error("Proton requires an HTTPS installer URL");
}

// Read the installer once, including large installers, for both its digest and
// PKCS#1 signature. Node's Sign/Verify hash the content, not the digest text.
async function measureInstaller(body, signature) {
  const hash = createHash("sha256");
  let size = 0;
  for await (const chunk of body) {
    size += chunk.length;
    hash.update(chunk);
    signature.update(chunk);
  }
  if (!Number.isSafeInteger(size) || size <= 0) throw new Error("Invalid Windows installer size");
  return { size, sha256: hash.digest("hex") };
}

export async function signWindowsUpdate({ version, path, url, privateKey, publicKey }) {
  validateTarget(version, url);
  if (!privateKey) throw new Error("Set OPENSEEK_WINDOWS_UPDATE_PRIVATE_KEY to the release signing key");
  const trusted = rsaPublicKey(publicKey);
  const key = { key: privateKey, padding: constants.RSA_PKCS1_PADDING };
  const signer = createSign("sha256");
  const measurement = await measureInstaller(createReadStream(path), signer);
  const entry = { kind: "full", url, ...measurement, signature: signer.sign(key, "hex") };
  const document = Buffer.from(JSON.stringify({
    schema_version: 3, version, published_at: new Date().toISOString().replace(/\.\d{3}Z$/, "Z"),
    platforms: { "win32-x64": entry },
  }) + "\n");
  const signature = sign("sha256", document, key);
  if (!verify("sha256", document, trusted, signature)) {
    throw new Error("Windows signing key does not match the packaged public key");
  }
  await writeFile(join(dirname(path), windowsManifest), document);
  await writeFile(join(dirname(path), windowsSignature), signature.toString("hex") + "\n");
}

export function verifyWindowsManifest(document, signature, { version, url, publicKey, legacyUrl }) {
  validateTarget(version, url);
  if (!verify("sha256", document, rsaPublicKey(publicKey), signatureBytes(signature.trim()))) {
    throw new Error("Invalid Windows manifest signature");
  }
  const manifest = JSON.parse(document);
  const entry = manifest.platforms?.["win32-x64"];
  if (manifest.schema_version !== 3 || manifest.version !== version ||
      !/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$/.test(manifest.published_at) ||
      entry?.kind !== "full" || (entry.url !== url && (!legacyUrl || entry.url !== legacyUrl)) ||
      !Number.isSafeInteger(entry.size) || entry.size <= 0 || !/^[a-f0-9]{64}$/.test(entry.sha256)) {
    throw new Error(`Signed Windows manifest does not describe ${url} at version ${version}`);
  }
  signatureBytes(entry.signature);
  return entry;
}

export async function verifyWindowsInstaller(body, entry, publicKey) {
  const verifier = createVerify("sha256");
  const { size, sha256 } = await measureInstaller(body, verifier);
  if (size !== entry.size || sha256 !== entry.sha256) throw new Error("Signed Windows installer digest or size mismatch");
  if (!verifier.verify(rsaPublicKey(publicKey), signatureBytes(entry.signature))) {
    throw new Error("Invalid Windows installer signature");
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  try {
    const [version, path, url] = process.argv.slice(2);
    if (!version || !path || !url) throw new Error("usage: node windows-update.mjs X.Y.Z SETUP_PATH HTTPS_ARTIFACT_URL");
    await signWindowsUpdate({ version, path, url,
      privateKey: process.env.OPENSEEK_WINDOWS_UPDATE_PRIVATE_KEY,
      publicKey: process.env.OPENSEEK_WINDOWS_UPDATE_PUBLIC_KEY });
  } catch (error) {
    console.error(`error: ${error.message}`);
    process.exitCode = 1;
  }
}
