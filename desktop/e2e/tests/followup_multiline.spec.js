import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

// The disclosure content is shared; cover both delivery modes and both widths in one session.
test('queue at 1440px and steer at 700px expand multiline follow-ups and survive approval updates', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  app.hostSettings.followup_behavior = 'queue';
  await app.install();
  await app.goto();
  await app.openSession();
  const composer = page.locator('#task');
  await composer.fill('Start a turn');
  await page.locator('#send').click();
  const content = '> Unix/Windows mapping\n\nWhat does this mean?\n' + 'long-path/'.repeat(30);
  let generation = 0;

  async function verifyDisclosure(behavior) {
    const row = page.locator(behavior === 'queue' ? '.queued-input-row' : '.pending-steer-row');
    const summary = row.locator('summary');
    const preview = summary.locator(behavior === 'queue' ? '.queued-input-text' : '.pending-steer-text');
    const text = row.locator('.followup-content');
    await expect(row).not.toHaveAttribute('open');
    await expect(text).toBeHidden();
    expect(await preview.textContent()).toBe(content);
    await summary.click();
    await expect(text).toBeVisible();
    expect(await text.innerText()).toBe(content);
    await composer.fill('An unrelated draft');
    await expect(row).toHaveAttribute('open', '');
    await expect(text).toBeVisible();
    app.notify('agent.approvals', { generation: ++generation, approvals: [{
      session: 'session-1', run_id: 'run-e2e', answered: false,
      id: 'approval-followup', tool_name: 'write', detail: '/workspace/example.mbt',
      body: 'Example approval',
    }] });
    await expect(page.locator('.composer-approval')).toBeVisible();
    await expect(row).toHaveAttribute('open', '');
    app.notify('agent.approvals', { generation: ++generation, approvals: [] });
    await expect(page.locator('.composer-approval')).toHaveCount(0);
    await expect(row).toHaveAttribute('open', '');
    await summary.focus();
    await page.keyboard.press('Enter');
    await expect(text).toBeHidden();
    await page.keyboard.press('Space');
    await expect(text).toBeVisible();
    return row;
  }

  await page.setViewportSize({ width: 1440, height: 1000 });
  await composer.fill(content);
  await composer.press('Enter');
  const queued = await verifyDisclosure('queue');
  await composer.fill('');
  await queued.getByTitle('Edit', { exact: true }).click();
  await expect(composer).toHaveValue(content);
  await expect(queued).toHaveAttribute('open', '');

  // Promote the queued item to steer and verify the same disclosure at 700px.
  await page.getByTitle('Save queued message', { exact: true }).click();
  await page.setViewportSize({ width: 700, height: 1000 });
  await queued.getByTitle('Steer', { exact: true }).click();
  await verifyDisclosure('steer');
});

test('queue disclosures keep their own state when earlier messages are removed', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  app.hostSettings.followup_behavior = 'queue';
  await app.install();
  await app.goto();
  await app.openSession();
  const composer = page.locator('#task');
  await composer.fill('Start a turn');
  await page.locator('#send').click();
  for (const content of ['First message', 'Second message\nFull details', 'Third message']) {
    await composer.fill(content);
    await composer.press('Enter');
    await expect(page.locator('.queued-input-row').filter({ hasText: content })).toBeVisible();
  }
  await composer.fill('');
  const rows = page.locator('.queued-input-row');
  const second = rows.filter({ hasText: 'Second message' });
  const third = rows.filter({ hasText: 'Third message' });
  await second.locator('summary').click();
  await rows.filter({ hasText: 'First message' }).getByTitle('Delete', { exact: true }).click();
  await expect(rows).toHaveCount(2);
  await expect(second).toHaveAttribute('open', '');
  await expect(third).not.toHaveAttribute('open');
  await third.getByTitle('Edit', { exact: true }).click();
  await expect(composer).toHaveValue('Third message');
  await expect(third).not.toHaveAttribute('open');
  await composer.fill('Third message\nEdited details');
  await page.getByTitle('Save queued message', { exact: true }).click();
  await expect(third.locator('.followup-content')).toHaveText('Third message\nEdited details');
  await expect(third).not.toHaveAttribute('open');
  await second.getByTitle('Delete', { exact: true }).click();
  await expect(rows).toHaveCount(1);
  await expect(third).not.toHaveAttribute('open');
  await third.getByTitle('Steer', { exact: true }).click();
  await expect(rows).toHaveCount(0);
  const steer = page.locator('.pending-steer-row');
  await expect(steer).toBeVisible();
  await expect(steer).not.toHaveAttribute('open');
  await steer.locator('summary').click();
  expect(await steer.locator('.followup-content').textContent()).toBe('Third message\nEdited details');
});
