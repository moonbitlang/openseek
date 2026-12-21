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
