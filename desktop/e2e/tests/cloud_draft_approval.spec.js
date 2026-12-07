import { test, expect } from './support/test.js';
import { CloudHarness, sessionA, sessionC } from './support/cloud_harness.js';

const creations = cloud => cloud.requests.filter(r => r.method === 'POST' && r.path === '/v1/sessions');
test('Cloud first send creates with automatic review on Desktop', async ({ page }, testInfo) => {
  const cloud = new CloudHarness(page, { desktop: true });
  cloud.device.hostSettings.provider = 'glm';
  cloud.device.hostSettings.providers.glm.has_api_key = true;
  cloud.manualTasks = true;
  await cloud.install(); await cloud.goto(); await cloud.create();
  await page.locator('#task').fill('Create a report');
  await page.screenshot({ path: testInfo.outputPath('cloud-draft-approval.png') });
  expect(cloud.requests.filter(r => r.method === 'POST' || r.method === 'PATCH')).toEqual([]);
  await page.getByRole('button', { name: 'Send', exact: true }).click();
  await expect.poll(() => cloud.postCount).toBe(1);
  expect(creations(cloud).map(r => JSON.parse(r.body))).toEqual([{ approval: 'review', model: 'glm-5.3', thinking: 'high' }]);
  const command = cloud.requests.find(r => r.method === 'POST' && r.path.endsWith('/commands'));
  expect(JSON.parse(command.body).model_route).toEqual({ provider: 'glm', model: 'glm-5.3' });
  expect(cloud.hostRequests.find(r => r.method === 'cloud.model_request').params.body).not.toHaveProperty('api_key');
  expect(command.path).toBe(`/v1/sessions/${sessionC}/commands`);
  expect(cloud.requests.indexOf(command)).toBeGreaterThan(cloud.requests.indexOf(creations(cloud)[0]));
  expect(cloud.requests.filter(r => r.method === 'PATCH')).toEqual([]);
});

test('failed creation retains its approval and draft across navigation and retry', async ({ page }) => {
  const cloud = new CloudHarness(page);
  cloud.device.hostSettings.provider = 'moonbit365';
  cloud.device.hostSettings.providers.moonbit365.has_api_key = true;
  let release;
  cloud.createStatus = 503;
  cloud.pauseCreate = new Promise(resolve => { release = resolve; });
  await cloud.install(); await cloud.goto(); await cloud.create();
  await page.locator('#task').fill('Keep my draft and approval');
  await page.getByRole('button', { name: 'Send', exact: true }).click();
  try {
    await expect.poll(() => creations(cloud).length).toBe(1);
    await expect(page.locator('#send')).toBeDisabled();
    expect(cloud.postCount).toBe(0);
  } finally { release(); }
  await expect(page.locator('#send')).toBeEnabled();
  await expect(page.locator('#task')).toHaveValue('Keep my draft and approval');
  await cloud.open(sessionA);
  await cloud.create();
  await expect(page.locator('#task')).toHaveValue('Keep my draft and approval');
  cloud.createStatus = 201; cloud.pauseCreate = null;
  await page.getByRole('button', { name: 'Send', exact: true }).click();
  await expect.poll(() => cloud.postCount).toBe(1);
  expect(creations(cloud).map(r => JSON.parse(r.body))).toEqual([{ approval: 'review', model: 'deepseek-flash', thinking: 'high' }, { approval: 'review', model: 'deepseek-flash', thinking: 'high' }]);
  const command = JSON.parse(cloud.requests.find(r => r.method === 'POST' && r.path.endsWith('/commands')).body);
  expect(command.model_route.provider).toBe('moonbit365');
  expect(command).not.toHaveProperty('api_key');
  await expect(page.locator('#task')).toHaveValue('');
  await cloud.create();
});

test('a missing provider key keeps the draft and never sends to the relay', async ({ page }) => {
  const cloud = new CloudHarness(page, { desktop: true });
  cloud.device.hostSettings.providers.deepseek.has_api_key = false;
  await cloud.install(); await cloud.goto(); await cloud.create();
  await page.locator('#task').fill('Use my selected provider');
  await page.getByRole('button', { name: 'Send', exact: true }).click();
  await expect(page.getByText('Provider API key is required', { exact: true })).toBeVisible();
  await expect(page.locator('#task')).toHaveValue('Use my selected provider');
  expect(cloud.postCount).toBe(0);
});
