import { readFile } from 'node:fs/promises';
import { expect } from '@playwright/test';

export const drawerDomains = ['page', 'account', 'cloudHistory', 'sidebar', 'workspaces'];

export const shellFixtures = JSON.parse(await readFile(
  new URL('../../../frontend/mobile_shell/fixtures/protocol.json', import.meta.url), 'utf8',
));

// Match the wire contract while allowing additional controls, localized labels
// and runtime identities. A list of action names is part of the protocol.
function shellSample(value, key) {
  if (Array.isArray(value)) {
    if (key === 'canvas') return value.map(() => expect.any(Number));
    if (!value.length) return expect.any(Array);
    return expect.arrayContaining(value.map(item => shellSample(item, key)));
  }
  if (value && typeof value === 'object') {
    return expect.objectContaining(Object.fromEntries(
      Object.entries(value).map(([name, child]) => [name, shellSample(child, name)]),
    ));
  }
  if (typeof value === 'number' && ['x', 'y', 'width', 'height'].includes(key)) return expect.any(Number);
  if (typeof value === 'string' && !['id', 'kind', 'page', 'event', 'intent', 'state', 'mode', 'actions'].includes(key)) {
    return expect.any(String);
  }
  return value;
}

export async function expectShellSnapshot(page, {domain, data}) {
  let state;
  await expect.poll(async () => {
    state = await snapshot(page, domain);
    return state;
  }, {message: 'Shared mobile shell contract for ' + domain}).toEqual(shellSample(data));
  if (data?.presentationId && domain !== 'presentation') {
    expect(state.presentationId).toBe((await snapshot(page, 'presentation')).presentationId);
  }
  return state;
}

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
  const ios = page.context().browser()?.browserType().name() === 'webkit';
  await installMobileStyles(page, ios ? 'ios' : 'android');
  await page.addInitScript(({capabilities, ios}) => {
    window.seekMoonMobileShellHost = {version: 2, capabilities};
    window.snapshots = {};
    window.shellEvents = {};
    function receive(message) {
      if (message.type === 'hello') window.shellHello = message;
      if (message.type === 'state') window.snapshots[message.domain] = message.data;
      if (message.type === 'event') window.shellEvents[message.domain] = message.data;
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

function dispatch(page, command) {
  return page.evaluate(command => {
    const shell = window.consoleMobileShellV2;
    return shell.dispatch({...command, documentId: shell.documentId, requestId: crypto.randomUUID()});
  }, command);
}

export function perform(page, domain, action, data) {
  return dispatch(page, {version: 2, type: 'command', domain, action, data});
}

export function performSample(page, sample, live = {}) {
  // Rebind runtime identities without repairing a missing wire field.
  for (const key of Object.keys(live)) expect(sample.data).toHaveProperty(key);
  return dispatch(page, {...sample, data: {...sample.data, ...live}});
}
