import { test, expect } from './support/test.js';
import { CloudHarness, cloudOrigin } from './support/cloud_harness.js';
import { openPrivacySettings } from './support/settings.js';

const label = 'Help improve MoonBit 365';
const endpoint = `${cloudOrigin}/v1/me/preferences`;
const toggle = page => page.getByRole('switch', { name: label, exact: true });

test('account preferences load on opening Settings and save only the confirmed server value', async ({ page }) => {
  const cloud = new CloudHarness(page);
  await cloud.install();
  const requests = [];
  let release;
  let response = true;
  await page.route(endpoint, async route => {
    const request = route.request();
    requests.push({ method: request.method(), body: request.postDataJSON(), token: request.headers().authorization });
    if (request.method() === 'PATCH') await new Promise(resolve => { release = resolve; });
    await route.fulfill({ json: { allow_content_improvement: response } });
  });
  await cloud.goto();
  expect(requests).toEqual([]);
  await openPrivacySettings(page);
  await expect(toggle(page)).toBeChecked();
  expect(requests).toEqual([{ method: 'GET', body: null, token: 'Bearer ts_fixture-123' }]);
  await toggle(page).click();
  await expect(toggle(page)).toBeDisabled();
  await expect(toggle(page)).toBeChecked();
  await expect.poll(() => requests.length).toBe(2);
  expect(requests[1]).toEqual({ method: 'PATCH', body: { allow_content_improvement: false }, token: 'Bearer ts_fixture-123' });
  // The response is authoritative, even when it differs from the requested value.
  release();
  await expect(toggle(page)).toBeEnabled();
  await expect(toggle(page)).toBeChecked();
  await toggle(page).click();
  await expect.poll(() => requests.length).toBe(3);
  response = false;
  release();
  await expect(toggle(page)).not.toBeChecked();
  await expect(toggle(page)).toBeEnabled();
  await page.reload();
  await openPrivacySettings(page);
  await expect(toggle(page)).not.toBeChecked();
  expect(requests.filter(r => r.method === 'PATCH')).toHaveLength(2);
});

test('background model access requires explicit consent and can be revoked independently', async ({ page }) => {
  const cloud = new CloudHarness(page);
  await cloud.install();
  const changes = [];
  await page.route(`${cloudOrigin}/v1/me/background-grant`, async route => {
    const request = route.request();
    expect(request.headers().authorization).toBe('Bearer ts_fixture-123');
    if (request.method() === 'PATCH') changes.push(request.postDataJSON());
    await route.fulfill({ json: { enabled: changes.at(-1)?.enabled ?? false } });
  });
  await cloud.goto();
  await openPrivacySettings(page);
  const access = page.getByRole('switch', { name: 'Background model access', exact: true });
  await expect(access).toBeEnabled();
  await expect(access).not.toBeChecked();
  await access.click();
  await expect(access).toBeChecked();
  await expect(toggle(page)).not.toBeChecked();
  await access.click();
  await expect(access).not.toBeChecked();
  expect(changes).toEqual([{ enabled: true }, { enabled: false }]);
});
