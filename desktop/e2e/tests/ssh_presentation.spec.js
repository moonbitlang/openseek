import { test, expect } from './support/test.js';
import { SshBrowserHarness } from './support/ssh_browser_harness.js';

const warning = [
  '@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@',
  '@    WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED!     @',
  '@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@',
  'ED25519 fingerprint: SHA256:abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789',
].join('\n');

async function start(page) {
  const app = new SshBrowserHarness(page);
  await app.install();
  await app.goto();
  await app.openRemoteProject();
  await expect.poll(() => app.attempt).toBe(1);
  return app;
}

test('the simplified project picker omits SSH hosts and the environment menu connects only on confirmation', async ({ page }) => {
  const app = new SshBrowserHarness(page);
  app.workspaces = [];
  await app.install();
  await app.goto();
  await expect(page.locator('.composer > .session-tray-bar')).toBeVisible();
  await page.locator('#session-tray-project-trigger').click();
  await page.locator('.session-tray-popover').getByRole('button', { name: 'New Project…', exact: true }).click();
  const picker = page.getByRole('dialog');
  await expect(picker.getByRole('button', { name: 'Open folder Projects' })).toBeVisible();
  await expect(picker.getByRole('combobox', { name: 'Project location' })).toHaveCount(0);
  await expect(picker.locator('#ssh-add-host')).toHaveCount(0);
  const browses = () => app.requests.filter(r => r.method === 'fs.browse').length;
  const initialBrowses = browses();
  await picker.getByRole('button', { name: 'Cancel', exact: true }).click();
  await expect(picker).toBeHidden();
  expect(browses()).toBe(initialBrowses);

  // Opening the SSH Host submenu on the New Session page must not connect until a host is clicked.
  await page.locator('#session-tray-env-trigger').click();
  await page.locator('.session-tray-popover').getByRole('button', { name: /SSH Host/ }).click();
  const remote = page.locator('.session-tray-subpane').getByRole('button', { name: /Demonstration SSH workstation/ });
  await expect(remote).toBeVisible();
  expect(app.attempt).toBe(0);
  await remote.click();
  await expect.poll(() => app.attempt).toBe(1);
  expect(app.requests.some(r => r.method === 'workspace.add')).toBe(false);
});

test('SSH confirmation shows the host fingerprint and a failed connection can be retried or cancelled', async ({ page }) => {
  const app = await start(page);
  const prompt = 'The authenticity of host example.test cannot be established.\n' +
    'ED25519 key fingerprint is SHA256:abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.\n' +
    'Are you sure you want to continue connecting (yes/no/[fingerprint])?';
  await app.sshEvent({ authentication: { request_id: 1, kind: 'confirm', prompt, retry: false } });
  const dialog = page.getByRole('dialog');
  const output = dialog.locator('.ssh-output');
  await expect.poll(() => output.innerText()).toBe(prompt);
  const accept = dialog.getByRole('button', { name: 'Accept', exact: true });
  await accept.click();
  await expect.poll(() => app.requests.some(r => r.method === 'ssh.auth.respond')).toBe(true);
  await expect(dialog).toBeHidden();

  const retry = page.getByRole('button', { name: 'Retry connection', exact: true });
  await retry.click();
  await expect.poll(() => app.attempt).toBe(2);
  await app.sshEvent({ disconnected: warning });
  const error = page.locator('.onboarding-card').getByRole('alert');
  await expect.poll(() => error.innerText()).toBe(warning);

  const status = page.getByRole('status').and(page.locator('.ssh-status'));
  await expect(status).toHaveAccessibleName(/\S/);
  const failed = await status.getAttribute('aria-label');
  await retry.click();
  await expect.poll(() => app.attempt).toBe(3);
  await expect(status).not.toHaveAccessibleName(failed);
  const cancel = page.getByRole('button', { name: 'Cancel connection', exact: true });
  const connecting = await status.getAttribute('aria-label');
  await cancel.click();
  await expect(cancel).toBeHidden();
  await expect(status).not.toHaveAccessibleName(connecting);
  await expect(status).toHaveAccessibleName(/\S/);
  await expect(error).toBeHidden();
});

test('opening local API settings from an SSH host binds Provider select dismissal', async ({ page }) => {
  const app = await start(page);
  await app.sshEvent({ method: 'agent.connected', params: { protocol: app.hostProtocol } });
  await expect(page.locator('#task')).toBeEnabled();

  await page.getByRole('button', { name: 'Settings', exact: true }).click();
  const settings = page.getByRole('dialog', { name: 'Settings', exact: true });
  await expect(settings).toBeVisible();
  await settings.getByRole('tab', { name: 'Engine', exact: true }).click();
  await settings.getByRole('button', { name: 'Open local API settings', exact: true }).click();

  const provider = settings.locator('#settings-api-provider-select');
  await expect(provider).toBeEnabled();
  await provider.click();
  await expect(provider).toHaveAttribute('aria-expanded', 'true');
  await expect(page.getByRole('option', { name: 'OpenRouter', exact: true })).toBeVisible();

  await settings.getByRole('heading', { name: 'Settings', exact: true }).click();
  await expect(provider).toHaveAttribute('aria-expanded', 'false');
  await expect(page.getByRole('option', { name: 'OpenRouter', exact: true })).toBeHidden();

  await provider.click();
  await expect(provider).toHaveAttribute('aria-expanded', 'true');
  await page.getByRole('option', { name: 'OpenRouter', exact: true }).click();
  await expect.poll(() => app.requests.some(request =>
    request.method === 'settings.set' &&
    request.params?.provider === 'openrouter')).toBe(true);
});
