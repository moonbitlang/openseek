import { readFile } from 'node:fs/promises';

export const drawerDomains = ['page', 'account', 'cloudHistory', 'sidebar', 'workspaces'];

export async function installMobileStyles(page, platform) {
  const files = [
    '../../../styles/mobile_content.css',
    platform === 'ios' ? '../../../../ios/MoonBit365/ConsoleMobile.css' : '../../../../android/app/src/main/res/raw/console_mobile.css',
  ];
  const styles = await Promise.all(files.map(file => readFile(new URL(file, import.meta.url), 'utf8')));
  await page.addInitScript(css => {
    document.addEventListener('DOMContentLoaded', () => {
      const style = document.createElement('style');
      style.textContent = css;
      document.head.append(style);
    }, {once: true});
  }, styles.join('\n'));
}

export async function installShell(page, capabilities) {
  await installMobileStyles(page, 'android');
  await page.addInitScript(capabilities => {
    window.seekMoonMobileShellHost = {version: 2, capabilities};
    window.snapshots = {};
    window.shellEvents = {};
    window.openseekAndroidMobileShellV2 = {postMessage(raw) {
      const message = JSON.parse(raw);
      if (message.type === 'hello') window.shellHello = message;
      if (message.type === 'state') window.snapshots[message.domain] = message.data;
      if (message.type === 'event') window.shellEvents[message.domain] = message.data;
    }};
  }, capabilities);
}

export function snapshot(page, domain) {
  return page.evaluate(name => window.snapshots[name], domain);
}

export function perform(page, domain, action, data) {
  return page.evaluate(({domain, action, data}) => {
    const shell = window.consoleMobileShellV2;
    return shell.dispatch({version: 2, type: 'command', domain, action, data,
      documentId: shell.documentId, requestId: crypto.randomUUID()});
  }, {domain, action, data});
}
