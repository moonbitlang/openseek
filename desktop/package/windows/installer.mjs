import { randomUUID } from "node:crypto";
import { mkdir, mkdtemp, readFile, rename, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { dirname, join, parse, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const migration = fileURLToPath(new URL("migration.nsh", import.meta.url));

// Keep Proton's instance handoff, rollback and restart protocol. Fail the build
// when an upstream change moves either side of the directory swap.
export function customizeInstaller(script) {
  script = script.replaceAll("\r\n", "\n");
  function replace(anchor, replacement) {
    if (script.split(anchor).length !== 2) {
      throw new Error(`Unrecognized Proton NSIS script at ${anchor}`);
    }
    script = script.replace(anchor, () => replacement);
  }
  const insert = (anchor, before) => replace(anchor, before + "\n" + anchor);
  insert('Function .onInit', `!include "${migration.replaceAll("$", () => "$$")}"`);
  insert('  RMDir /r "$INSTDIR.proton-next"\n  SetOutPath "$INSTDIR.proton-next"', '  !insertmacro OpenSeekPrepareInstall');
  insert('  ClearErrors\n  File /r "', '  !insertmacro OpenSeekMarkStaging');
  // Migration already required the registered host and any portable instance
  // sharing its profile to close. A global image-name kill also hits unrelated programs.
  replace(`    nsExec::Exec 'taskkill /F /T /IM "moonbit365.exe"'\n    Pop $0\n    Sleep 500`,
    '    ; OpenSeekPrepareInstall checked the running application identity.');
  insert('  CreateShortCut "$SMPROGRAMS', '  !insertmacro OpenSeekRetireLegacy');
  replace('!define MUI_FINISHPAGE_SHOWREADME_TEXT "Create a desktop shortcut"', [
    '!define MUI_FINISHPAGE_RUN "$INSTDIR\\moonbit365.exe"',
    '!define MUI_FINISHPAGE_RUN_TEXT "$(RunMoonBit365)"',
    '!define MUI_FINISHPAGE_SHOWREADME_TEXT "$(DesktopShortcut)"',
  ].join("\n"));
  replace('!insertmacro MUI_LANGUAGE "English"', [
    '!insertmacro MUI_LANGUAGE "English"',
    '!insertmacro MUI_LANGUAGE "SimpChinese"',
    'LangString RunMoonBit365 ${LANG_ENGLISH} "Run MoonBit365"',
    'LangString RunMoonBit365 ${LANG_SIMPCHINESE} "运行 MoonBit365"',
    'LangString DesktopShortcut ${LANG_ENGLISH} "Add a desktop shortcut"',
    'LangString DesktopShortcut ${LANG_SIMPCHINESE} "添加快捷方式到桌面"',
  ].join("\n"));
  return script;
}

// The original setup has no migration and must never appear in dist. Build
// in a private output directory, recompile the generated NSIS script with the
// migration embedded, then publish only the requested finished artifacts.
export async function packageWindowsInstaller({ desktop, config, product, targets, build, run }) {
  const id = randomUUID();
  const spec = JSON.parse(await readFile(join(desktop, config), "utf8"));
  const name = product.toLowerCase();
  const generated = `proton.project.windows-${id}.json`;
  const dist = resolve(desktop, spec.package.output);
  // makensis still opens payloads through MAX_PATH APIs. Both candidates
  // support same-volume promotion; use the shorter parent. The private root
  // in the checkout is shorter than the original desktop/dist output.
  const checkout = dirname(desktop);
  const temp = tmpdir();
  const parent = parse(temp).root.toLowerCase() === parse(dist).root.toLowerCase() && temp.length < checkout.length
    ? temp : checkout;
  const work = await mkdtemp(join(parent, ".w"));
  spec.package.output = work;
  try {
    await writeFile(join(desktop, generated), JSON.stringify(spec));
    await build(generated, [...new Set(["app", ...targets])]);
    const script = join(work, `.${name}.installer.nsi`);
    await writeFile(script, customizeInstaller(await readFile(script, "utf8")));
    await run("makensis", ["/V2", "/INPUTCHARSET", "UTF8", script]);
    await mkdir(dist, { recursive: true });
    await rename(join(work, `.${name}.staging-setup.exe`), join(dist, `${name}-setup.exe`));
    if (targets.includes("zip")) await rename(join(work, `${name}.zip`), join(dist, `${name}.zip`));
    if (targets.includes("app")) {
      await rm(join(dist, name), { recursive: true, force: true });
      await rename(join(work, name), join(dist, name));
    }
  } finally {
    await rm(join(desktop, generated), { force: true });
    await rm(work, { recursive: true, force: true });
  }
}
