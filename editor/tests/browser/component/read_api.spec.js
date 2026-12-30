import { expect, gotoBrowserScenario, test } from '../support/test.js';
import {
  expectMoonBitReportPassed,
  installMoonBitReporter,
} from '../support/moonbit_reporter.js';

test('runs MoonBit DOM-measured read-API checks in the browser', async ({ page }, testInfo) => {
  const reporter = await installMoonBitReporter(page);
  await gotoBrowserScenario(page, 'read-api');
  // The no-wrap fixture viewer renders its lines before the measurements run.
  await expect(page.locator('.monaco-editor.readonly-editor .view-line').first()).toBeVisible({
    timeout: 10_000,
  });
  const report = await reporter.waitForReport(testInfo, { suite: 'read_api' });
  expectMoonBitReportPassed(report, { suite: 'read_api' });
  expect(report.metrics.contentLeft).toBeGreaterThan(0);
});
