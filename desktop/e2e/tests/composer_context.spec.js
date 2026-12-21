import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

test('approval disclosure preserves draft focus and actions alongside queued inputs', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  app.hostSettings.followup_behavior = 'queue';
  await app.install();
  await app.goto();
  await app.openSession();
  const composer = page.locator('#task');
  await composer.fill('Start a turn');
  await page.locator('#send').click();
  for (const text of ['Check the parser tests', 'Review the API changes']) {
    await composer.fill(text);
    await composer.press('Enter');
    await expect(page.locator('.queued-input-row').filter({ hasText: text })).toBeVisible();
  }
  const content = '///|\nfn main {\n  println("<script>你好</script>")\n}\n';
  app.notify('agent.approvals', { generation: 1, approvals: [{
    session: 'session-1', run_id: 'run-e2e', answered: false,
    id: 'approval-context', tool_name: 'write',
    detail: '/workspace/src/parser.mbt (overwrite existing source file)',
    body: JSON.stringify({ path: '/workspace/src/parser.mbt', content }, null, 2) }] });
  const approval = page.locator('.composer-approval');
  await expect(approval).toBeVisible();
  const summary = approval.locator('summary');
  await expect(summary).toContainText('write');
  await expect(summary).toContainText('/workspace/src/parser.mbt (overwrite existing source file)');
  const source = approval.locator('.composer-approval-body');
  await expect(source).toBeVisible();
  expect(await source.textContent()).toBe(content);
  await expect(source.locator('script')).toHaveCount(0);
  await approval.locator('summary').click();
  await composer.fill('Draft while collapsed');
  await expect(approval.locator('.composer-approval-body')).toBeHidden();
  await approval.locator('summary').click();
  await expect(approval.locator('.composer-approval-body')).toBeVisible();
  await composer.fill('Keep this draft');
  await expect(composer).toBeFocused();
  // An unrelated composer update must preserve the browser-owned disclosure.
  await expect(approval).toHaveAttribute('open', '');
  await approval.locator('summary').focus();
  await page.keyboard.press('Enter');
  await expect(approval.locator('.composer-approval-body')).toBeHidden();
  await approval.getByRole('button', { name: 'Allow once', exact: true }).click();
  await expect.poll(() => app.requests.find(r => r.method === 'agent.approval')?.params.allow).toBe(true);
  await expect(composer).toHaveValue('Keep this draft');
});
