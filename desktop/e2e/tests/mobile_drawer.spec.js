import { test, expect } from './support/test.js';
import { CloudHarness, authOrigin, sessionA, sessionB } from './support/cloud_harness.js';

test.use({viewport: {width: 393, height: 851}, isMobile: true, hasTouch: true});

const drawerDomains = ['page', 'account', 'cloudHistory', 'sidebar', 'workspaces'];

test('the native drawer opens a Web form and system Back dismisses it once', {tag: '@webkit-layout'}, async ({page}) => {
  const cloud = new CloudHarness(page);
  await cloud.install();
  await page.addInitScript(capabilities => {
    window.seekMoonMobileShellHost = {version: 2, capabilities};
    window.openseekAndroidMobileShellV2 = {postMessage(raw) {
      const message = JSON.parse(raw);
      if (message.type === 'state' && message.domain === 'sidebar') window.drawer = message.data;
    }};
    Object.defineProperty(HTMLDialogElement.prototype, 'requestClose', {value: undefined});
  }, drawerDomains);
  await page.goto(authOrigin + '/cloud/session/' + sessionA);
  await expect.poll(() => page.evaluate(() => window.drawer?.actions.map(row => row.id))).toContain('importCloud');
  const scope = await page.evaluate(() => window.drawer.scope);
  function importConversation(scope) {
    return page.evaluate(scope => {
      const shell = window.consoleMobileShellV2;
      return shell.dispatch({version: 2, type: 'command', domain: 'sidebar', action: 'importCloud',
        data: {account: window.drawer.account, scope}, documentId: shell.documentId, requestId: crypto.randomUUID()});
    }, scope);
  }
  expect(await importConversation('retired-account')).toBe(false);
  expect(await importConversation(scope)).toBe(true);
  const dialog = page.getByRole('dialog', {name: 'Import conversation', exact: true});
  await expect(dialog).toBeVisible();
  await page.evaluate(() => document.activeElement.blur());
  expect(await page.evaluate(() => !document.dispatchEvent(new Event('openseek-back', {cancelable: true})))).toBe(true);
  await expect(dialog).toBeHidden();
  await expect(page).toHaveURL(authOrigin + '/cloud/session/' + sessionA);
});

for (const offer of ['detached host', 'missing workspaces']) {
  test(`the Web drawer can open conversations with a ${offer}`, {tag: '@webkit-layout'}, async ({page}) => {
    const cloud = new CloudHarness(page);
    await cloud.install();
    await page.addInitScript(({offer, domains}) => {
      window.seekMoonMobileShellHost = {version: 2, capabilities:
        offer === 'missing workspaces' ? domains.filter(domain => domain !== 'workspaces') : domains};
      window.openseekAndroidMobileShellV2 = {postMessage() {
        if (offer === 'detached host') throw new Error('detached host');
      }};
    }, {offer, domains: drawerDomains});
    await page.goto(authOrigin + '/cloud/session/' + sessionA);
    await page.locator('.sidebar-toggle').click();
    await cloud.row(sessionB).click();
    await expect(page).toHaveURL(authOrigin + '/cloud/session/' + sessionB);
    await expect(page.locator('#task')).toBeEditable();
  });
}
