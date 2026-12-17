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
  const picker = page.getByRole('dialog', { name: 'Add a project', exact: true });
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
