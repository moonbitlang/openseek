import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

const dialog = page => page.locator('#settings-dialog');

test('OpenAI (ChatGPT OAuth) signs in via manual callback, auto-syncs live models, recovers on fetch failure, and signs out', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  const refreshedModels = [
    ...app.openAIOAuthModelsAfterLogin,
    {
      slug: 'gpt-6.2-astra',
      display_name: 'GPT-6.2-Astra',
      description: 'Reasoning specialist',
      context_window: 600000,
      default_reasoning_level: 'high',
      supported_reasoning_levels: ['low', 'medium', 'high', 'xhigh'],
      supports_images: true,
    },
  ];
  app.openAIOAuthModelsAfterRefresh = refreshedModels;
  await app.install();
  await app.goto();

  // Open Settings -> Engine -> switch provider to OpenAI (ChatGPT).
  await page.getByRole('button', { name: 'Settings', exact: true }).click();
  await expect(dialog(page)).toBeVisible();
  await page.locator('#settings-tab-engine').click();
  await page.locator('#settings-api-provider-select').click();
  await page.getByRole('option', { name: 'OpenAI (ChatGPT)' }).click();

  // Start PKCE sign-in, verify cancel resets the pending flow, then test invalid callback recovery.
  await dialog(page).locator('[data-openai-oauth-action="sign-in"]').click();
  await expect(dialog(page).locator('[data-openai-oauth-callback]')).toBeVisible();
  await dialog(page).locator('[data-openai-oauth-callback]').fill('partial-input');
  await dialog(page).getByRole('button', { name: 'Cancel sign-in', exact: true }).click();
  await expect(dialog(page).locator('[data-openai-oauth-action="sign-in"]')).toBeVisible();

  await dialog(page).locator('[data-openai-oauth-action="sign-in"]').click();
  await expect(dialog(page).locator('[data-openai-oauth-callback]')).toHaveValue('');
  await dialog(page)
    .locator('[data-openai-oauth-callback]')
    .fill('http://localhost:1455/auth/callback?code=code-e2e&state=bad-state');
  await dialog(page).locator('[data-openai-oauth-action="submit-callback"]').click();
  await expect(dialog(page)).toContainText('OAuth state mismatch');

  // Complete sign-in via valid manual redirect URL paste.
  await dialog(page)
    .locator('[data-openai-oauth-callback]')
    .fill('http://localhost:1455/auth/callback?code=code-e2e&state=fixture-state');
  await dialog(page).locator('[data-openai-oauth-action="submit-callback"]').click();

  const identity = dialog(page).locator('[data-openai-oauth-identity]');
  await expect(identity).toContainText('dev@example.com');
  await expect(identity).toContainText('pro');
  // Healthy signed-in state hides any manual refresh/retry button.
  await expect(dialog(page).locator('[data-openai-oauth-action="retry-models"]')).toHaveCount(0);

  // Dismiss Settings and verify composer model picker dynamically lists the live OpenAI models.
  await dialog(page).getByRole('button', { name: 'Dismiss', exact: true }).click();
  await expect(dialog(page)).toBeHidden();

  const modelPicker = page.locator('#openseek-model-picker');
  await expect(modelPicker).toContainText('GPT-6.2-Sol');

  // Verify per-model OpenAI reasoning effort options and forwarding on agent.start.
  const reasoningPicker = page.locator('#openseek-reasoning-picker');
  await reasoningPicker.click();
  await expect(page.getByRole('option', { name: 'High', exact: true })).toHaveAttribute('aria-selected', 'true');
  await expect(page.getByRole('option', { name: 'Low' })).toBeVisible();
  await expect(page.getByRole('option', { name: 'Medium' })).toBeVisible();
  await page.getByRole('option', { name: 'Extra High' }).click();

  await page.locator('#task').fill('Check reasoning effort');
  await page.locator('#task').press('Enter');
  await expect.poll(() =>
    app.requests.find(r => r.method === 'agent.start')?.params,
  ).toMatchObject({ model: 'gpt-6.2-sol', reasoning_effort: 'xhigh' });

  // Switch to the second live model (which has no xhigh) and verify reasoning falls back cleanly.
  await modelPicker.click();
  await expect(page.getByRole('option', { name: 'GPT-6.2-Sol' })).toBeVisible();
  await expect(page.getByRole('option', { name: 'GPT-6.1-Terra' })).toBeVisible();
  await page.getByRole('option', { name: 'GPT-6.1-Terra' }).click();
  await expect(modelPicker).toContainText('GPT-6.1-Terra');
  await reasoningPicker.click();
  await expect(page.getByRole('option', { name: 'Low', exact: true })).toHaveAttribute('aria-selected', 'true');
  await expect(page.getByRole('option', { name: 'Extra High' })).toHaveCount(0);
  await page.keyboard.press('Escape');

  // Background host sync broadcasts newly available models with no manual user refresh button.
  app.openAIOAuthStatus = {
    ...app.openAIOAuthStatus,
    models: refreshedModels,
    models_error: null,
  };
  app.notify('openai_auth.changed', app.openAIOAuthStatus);
  await modelPicker.click();
  await expect(page.getByRole('option', { name: 'GPT-6.2-Astra' })).toBeVisible();
  await page.keyboard.press('Escape');

  // If the catalog is empty or failed to load, Settings shows a Retry control that recovers.
  app.openAIOAuthStatus = {
    ...app.openAIOAuthStatus,
    models: [],
    models_error: 'temporary network error',
  };
  app.notify('openai_auth.changed', app.openAIOAuthStatus);
  await expect(modelPicker).toBeDisabled();
  await page.getByRole('button', { name: 'Settings', exact: true }).click();
  await page.locator('#settings-tab-engine').click();
  await expect(dialog(page).locator('[data-openai-oauth-action="retry-models"]')).toBeVisible();
  await dialog(page).locator('[data-openai-oauth-action="retry-models"]').click();
  await expect(dialog(page).locator('[data-openai-oauth-action="retry-models"]')).toHaveCount(0);

  // Sign out cleanly returns to signed-out state.
  await dialog(page).locator('[data-openai-oauth-action="sign-out"]').click();
  await expect(dialog(page).locator('[data-openai-oauth-action="sign-in"]')).toBeVisible();
});
