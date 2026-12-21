import { readFile } from 'node:fs/promises';

export const drawerDomains = ['page', 'account', 'cloudHistory', 'sidebar', 'workspaces', 'presentation'];

async function installIOSStyles(page) {
  const files = [
    '../../../styles/mobile_content.css',
    '../../../../ios/MoonBit365/ConsoleMobile.css',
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
  const ios = page.context().browser()?.browserType().name() === 'webkit';
  if (ios) await installIOSStyles(page);
  await page.addInitScript(({capabilities, ios}) => {
    window.seekMoonMobileShellHost = {version: 2, capabilities};
    window.snapshots = {};
    function receive(message) {
      if (message.type === 'state') window.snapshots[message.domain] = message.data;
    }
    if (ios) {
      window.webkit = {messageHandlers: {consoleMobileShellV2: {postMessage: receive}}};
    } else {
      window.openseekAndroidMobileShellV2 = {postMessage: raw => receive(JSON.parse(raw))};
    }
  }, {capabilities, ios});
}

export function snapshot(page, domain) {
  return page.evaluate(name => window.snapshots[name], domain);
}

export function openCloudChat(page, id) {
  return page.evaluate(data => {
    const shell = window.consoleMobileShellV2;
    return shell.dispatch({
      version: 2, type: 'command', documentId: shell.documentId, requestId: crypto.randomUUID(),
      domain: 'cloudHistory', action: 'open', data,
    });
  }, id);
}
