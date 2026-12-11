import { test, expect } from './support/test.js';
import { CloudHarness, authOrigin, sessionA, sessionB } from './support/cloud_harness.js';

test.use({viewport: {width: 393, height: 851}, isMobile: true, hasTouch: true});

const drawerDomains = ['page', 'account', 'cloudHistory', 'sidebar', 'workspaces'];

function installNativeDrawer(page) {
  return page.addInitScript(capabilities => {
    window.seekMoonMobileShellHost = {version: 2, capabilities};
    window.openseekAndroidMobileShellV2 = {postMessage(raw) {
      const message = JSON.parse(raw);
      if (message.type === 'state' && message.domain === 'sidebar') window.drawer = message.data;
    }};
  }, drawerDomains);
}

test('the native drawer opens a Web form and system Back dismisses it once', {tag: '@webkit-layout'}, async ({page}) => {
  const cloud = new CloudHarness(page);
  await cloud.install();
  await installNativeDrawer(page);
  await page.addInitScript(() => Object.defineProperty(HTMLDialogElement.prototype, 'requestClose', {value: undefined}));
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

test('a chat stays readable and accepts a reply after rotating with a native drawer', {tag: '@webkit-layout'}, async ({page}) => {
  const cloud = new CloudHarness(page);
  const message = 'The first draft is ready for review.';
  cloud.histories.set(sessionA, {generating: false, messages: [
    {kind: 'assistant_message', task_id: 'draft', data: {content: message}, created_at: 1},
  ]});
  await cloud.install();
  await installNativeDrawer(page);
  await page.goto(authOrigin + '/cloud/session/' + sessionA);
  await expect.poll(() => page.evaluate(() => window.drawer?.account)).toBe('123');
  await page.setViewportSize({width: 932, height: 430});
  const transcript = page.locator('#transcript');
  await expect(transcript.getByText(message, {exact: true})).toBeInViewport();
  await page.locator('#task').click();
  const reply = 'I will review the draft.';
  await page.keyboard.insertText(reply);
  await page.getByRole('button', {name: 'Send', exact: true}).click();
  await expect(transcript.getByText(reply, {exact: true})).toBeInViewport();
  await expect.poll(() => cloud.postCount).toBe(1);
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
