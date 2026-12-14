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

test('the project source selector connects only on confirmation and keeps the current browse', async ({ page }) => {
  const app = new SshBrowserHarness(page);
  app.workspaces = [];
  await app.install();
  await app.goto();
  await page.getByRole('main').getByRole('button', { name: 'Add a project', exact: true }).click();
  const picker = page.getByRole('dialog', { name: 'Add a project', exact: true });
  await expect(picker.getByRole('button', { name: 'Open folder Projects' })).toBeVisible();
  const select = picker.getByRole('combobox', { name: 'Project location', exact: true });
  const local = picker.getByRole('option', { name: 'This computer', exact: true });
  const remote = picker.getByRole('option', { name: /^Demonstration SSH workstation.*Disconnected/ });
  const browses = () => app.requests.filter(r => r.method === 'fs.browse').length;
  const initialBrowses = browses();

  await select.click();
  await local.click();
  expect(browses()).toBe(initialBrowses);

  // Moving to the remote source must not connect until it is confirmed.
  await select.press('ArrowDown');
  await local.press('ArrowDown');
  expect(app.attempt).toBe(0);
  await remote.press('Enter');
  await expect.poll(() => app.attempt).toBe(1);
  await expect(picker).toBeHidden();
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
  await expect(page.locator('.onboarding-card')).toContainText('Connection failed');
  const error = page.locator('.onboarding-card .ssh-error');
  await expect.poll(() => error.innerText()).toBe(warning);

  await expect(page.getByRole('status', { name: 'Connection failed', exact: true })).toBeVisible();
  await retry.click();
  await expect.poll(() => app.attempt).toBe(3);
  await expect(page.locator('.onboarding-card')).toContainText('Connecting…');
  await page.getByRole('button', { name: 'Cancel connection', exact: true }).click();
  await expect(page.locator('.onboarding-card')).toContainText('Disconnected');
});

test('SSH terminal stops claiming recovery after failure or cancellation', async ({ page }) => {
  const app = await start(page);
  await app.sshEvent({ method: 'agent.connected', params: { protocol: app.hostProtocol } });
  await expect(page.getByRole('status', { name: 'Connected', exact: true })).toBeVisible();
  await page.getByTitle('Show terminal (Ctrl+`)').click();
  await expect(page.locator('.terminal-panel')).toBeVisible();
  await app.sshEvent({ disconnected: 'Connection lost' });
  await expect.poll(() => app.attempt).toBe(2);
  await expect(page.locator('.terminal-status')).toHaveText('Connecting…');
  await app.sshEvent({ disconnected: 'Connection refused' });
  await expect(page.locator('.terminal-status')).toHaveText('Connection failed');
  const retry = page.getByRole('button', { name: 'Retry connection', exact: true });
  await retry.click();
  await expect.poll(() => app.attempt).toBe(3);
  await page.getByRole('button', { name: 'Cancel connection', exact: true }).click();
  await expect(page.locator('.terminal-status')).toHaveText('Disconnected');
});

test('opening local API settings from an SSH host binds Provider select dismissal', async ({ page }) => {
  const app = await start(page);
  await app.sshEvent({ method: 'agent.connected', params: { protocol: app.hostProtocol } });
  await expect(page.getByRole('status', { name: 'Connected', exact: true })).toBeVisible();

  await page.getByRole('button', { name: 'Settings', exact: true }).click();
  const settings = page.getByRole('dialog', { name: 'Settings', exact: true });
  await expect(settings).toBeVisible();
  await settings.getByRole('tab', { name: 'Engine', exact: true }).click();
  await settings.getByRole('button', { name: 'Open local API settings', exact: true }).click();

  const provider = settings.getByRole('combobox', { name: 'Provider', exact: true });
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
