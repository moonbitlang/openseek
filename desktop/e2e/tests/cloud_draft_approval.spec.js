import { test, expect } from './support/test.js';
import { CloudHarness, sessionC } from './support/cloud_harness.js';

const creations = cloud => cloud.requests.filter(r => r.method === 'POST' && r.path === '/v1/sessions');
test('Cloud first send creates with automatic review on Desktop', async ({ page }) => {
  const cloud = new CloudHarness(page, { desktop: true });
  cloud.device.hostSettings.provider = 'glm';
  cloud.device.hostSettings.providers.glm.has_api_key = true;
  cloud.manualTasks = true;
  await cloud.install(); await cloud.goto(); await cloud.create();
  await page.locator('#task').fill('Create a report');
  expect(cloud.requests.filter(r => r.method === 'POST' || r.method === 'PATCH')).toEqual([]);
  await page.locator('#send').click();
  await expect.poll(() => cloud.postCount).toBe(1);
  expect(creations(cloud).map(r => JSON.parse(r.body))).toEqual([{ approval: 'review' }]);
  const command = cloud.requests.find(r => r.method === 'POST' && r.path.endsWith('/commands'));
  expect(command.headers.authorization).toMatch(/^Bearer ts_fixture-/);
  expect(JSON.parse(command.body)).toEqual({ command: { command: 'prompt', content: 'Create a report' } });
  expect(command.path).toBe(`/v1/sessions/${sessionC}/commands`);
  expect(cloud.requests.indexOf(command)).toBeGreaterThan(cloud.requests.indexOf(creations(cloud)[0]));
  expect(cloud.requests.filter(r => r.method === 'PATCH')).toEqual([]);
});
