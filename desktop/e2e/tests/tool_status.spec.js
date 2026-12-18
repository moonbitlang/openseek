import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

// These cases exercise the detailed transcript's reasoning and tool cards.
test.beforeEach(async ({ page }) => {
  await page.addInitScript(() => localStorage.setItem('openseek.minimal_transcript', 'false'));
});

test('tool success and failure preserve each call’s selected inputs and independent status', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  const outcomes = [
    { id: 'success-call', isError: false, description: 'Successful check' },
    { id: 'failure-call', isError: true, description: 'Failing check' },
  ];
  app.sessionEvents = [
    { sequence: 1, item: { kind: 'user', payload: { content: 'Show the browser fixture tool status' } } },
    { sequence: 2, item: { kind: 'assistant', payload: {
      content: '',
      tool_calls: [
        ...outcomes.map(({ id, description }) => ({
          id, name: 'mbtx', arguments: JSON.stringify({ source: 'fn main { println("status") }', description }),
        })),
        { id: 'bodyless-call', name: 'shell', arguments: '{}' },
      ],
    } } },
  ];
  await app.install();
  await app.goto();
  await app.openSession();
  const calls = page.locator('#transcript details.tool-call');
  await expect(calls).toHaveCount(2);
  const pending = page.locator('#transcript .tool-call-label').getByRole('img');
  await expect(pending).toHaveAccessibleName(/\S/);
  const pendingLabel = await pending.getAttribute('aria-label');
  const labels = new Map();
  const callStatus = call => call.locator('summary .tool-status[role="img"]');

  for (const [index, { id, isError, description }] of outcomes.entries()) {
    const call = calls.filter({ hasText: description });
    const summary = call.locator('summary');
    const status = callStatus(call);
    await expect(status).toHaveAccessibleName(pendingLabel);
    await summary.click();
    await call.getByText('Original JSON', { exact: true }).click();
    const originalJson = call.getByRole('radio', { name: 'Original JSON', exact: true });
    await expect(originalJson).toBeChecked();
    const sequence = 3 + index;
    app.notify('session.event', {
      session: 'session-1', session_root: '/workspace/.openseek', sequence,
      event: { sequence, item: { kind: 'tool_result', payload: {
        tool_call_id: id, tool_name: 'mbtx',
        content: isError ? 'Command failed' : 'status', is_error: isError,
        ...(isError ? { brief: 'mbtx build' } : {}),
      } } },
    });
    await expect(summary).toContainText(description);
    await expect(status).not.toHaveAccessibleName(pendingLabel);
    await expect(status).toHaveAccessibleName(/\S/);
    labels.set(id, await status.getAttribute('aria-label'));
    await expect(call).toHaveAttribute('open', '');
    await expect(originalJson).toBeChecked();
    const results = page.locator('#transcript .tool-result');
    await expect(results).toHaveCount(index + 1);
    await expect(results.last()).toContainText(isError ? 'Command failed' : 'status');
    await expect(pending).toHaveAccessibleName(pendingLabel);
  }
  // The second result must not overwrite the first call's outcome or tab choice.
  expect(labels.get('failure-call')).not.toBe(labels.get('success-call'));
  await expect(callStatus(calls.first())).toHaveAccessibleName(labels.get('success-call'));
  await expect(calls.first().getByRole('radio', { name: 'Original JSON', exact: true })).toBeChecked();
});
