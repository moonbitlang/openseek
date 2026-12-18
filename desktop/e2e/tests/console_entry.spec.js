import { test, expect } from './support/test.js';
import { openAccountMenu } from './support/account_menu.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

// Exercise the browser packager's normal HTML, CSS and frontend bundle.
// Only the remote account and host responses contain fixture data.
async function installConsole(page) {
  const app = new DesktopBrowserHarness(page);
  await app.install();
  return app;
}

test.use({ viewport: { width: 393, height: 851 }, isMobile: true, hasTouch: true });

test('a signed-out device page offers login and preserves the page return path', async ({ page }) => {
  const app = await installConsole(page);
  await page.route('**/v2/auth/me', route => route.fulfill({ status: 401 }));
  await page.goto('/device/device-a/chat');
  const login = page.locator('main a[href^="/v2/auth/login"]');
  await expect(login).toHaveAttribute('href',
    '/v2/auth/login?prompt=select_account&return_to=%2Fdevice%2Fdevice-a%2Fchat');
  expect(app.socket).toBeNull();
  await page.route('**/v2/auth/login?*', route => route.fulfill({ contentType: 'text/html', body: '<h1>OAuth fixture</h1>' }));
  await login.click();
  await expect(page.getByRole('heading', { name: 'OAuth fixture' })).toBeVisible();
  await expect(page).toHaveURL(/\/v2\/auth\/login\?/);
});

test('device management lists connection states, refreshes the roster, and explains how to add a computer', async ({ page }) => {
  const app = await installConsole(page);
  await page.routeWebSocket('**/v2/devices/device-b/ws?*', socket => {
    socket.onMessage(async raw => {
      const request = JSON.parse(raw.toString());
      if (request.id !== undefined) socket.send(JSON.stringify({
        jsonrpc: '2.0', id: request.id, result: await app.replyFor(request),
      }));
    });
    socket.send(JSON.stringify({
      jsonrpc: '2.0', method: 'agent.connected', params: { protocol: app.hostProtocol },
    }));
  });
  let devices = [
    { id: 'device-a', name: 'Test Mac', online: true },
    { id: 'offline', name: 'Office computer', online: false },
    { id: 'device-b', name: 'Studio', online: true },
  ];
  await page.route('**/v2/devices', route => route.fulfill({ json: { devices } }));
  let manifestRequests = 0;
  await page.route('**/desktop/releases/latest.json', route => {
    manifestRequests += 1;
    return route.fulfill({ json: {
      version: '0.3.1',
      url: 'https://example.com/releases/0.3.1',
      platforms: {
        'macos-arm64-dmg': { url: 'https://example.com/mac.dmg' },
        android: { url: 'https://example.com/seekmoon.apk' },
      },
    } });
  });
  const removed = [];
  let failRemoval = true;
  await page.route('**/v2/devices/*', async route => {
    if (route.request().method() !== 'DELETE') return route.fallback();
    const id = route.request().url().split('/').pop();
    if (failRemoval) return route.fulfill({ status: 500 });
    removed.push(id);
    devices = devices.filter(device => device.id !== id);
    return route.fulfill({ status: 204 });
  });
  async function openDevices() {
    await page.locator('.sidebar-toggle').click();
    await page.getByRole('button', { name: 'Settings', exact: true }).click();
    await page.locator('#settings-tab-remote').click();
  }
  const panel = page.locator('#settings-panel-remote');
  const row = name => panel.locator('.form-row').filter({ has: page.getByText(name, { exact: true }) });
  await page.goto('/cloud');
  await openDevices();
  const status = name => row(name).getByRole('status');
  await expect(status('Office computer')).toHaveText(/\S/);
  const offline = await status('Office computer').textContent();
  await expect.poll(() => app.socket !== null).toBe(true);
  await expect(status('Test Mac')).not.toHaveText(offline);
  const connected = await status('Test Mac').textContent();
  await expect(status('Studio')).toHaveText(connected);
  await expect(page).toHaveURL(/\/cloud$/);
  const remove = name => row(name).getByRole('button');
  await remove('Office computer').click();
  await expect(panel.getByRole('alert')).toContainText('500');
  await expect(row('Office computer')).toBeVisible();
  failRemoval = false;
  await remove('Office computer').click();
  await expect(row('Office computer')).toHaveCount(0);
  expect(removed).toEqual(['offline']);
  await remove('Studio').click();
  const confirmation = page.locator('#remove-device-dialog');
  await expect(confirmation).toContainText('Studio');
  await confirmation.getByRole('button', { name: 'Cancel', exact: true }).click();
  expect(removed).toEqual(['offline']);
  await remove('Studio').click();
  await confirmation.getByRole('button', { name: 'Remove', exact: true }).click();
  await expect(row('Studio')).toHaveCount(0);
  expect(removed).toEqual(['offline', 'device-b']);
  await panel.getByRole('button', { name: 'Refresh', exact: true }).click();
  await expect(row('Office computer')).toHaveCount(0);
  await expect(status('Test Mac')).toHaveText(connected);

  // Device settings explain how to add a computer, starting from its installer.
  await page.getByRole('button', { name: 'Add a device', exact: true }).click();
  const dialog = page.locator('#add-device-dialog');
  await expect(dialog.locator('a[href="https://example.com/mac.dmg"]')).toBeVisible();
  // The Android app wraps this console, so it can never become a device.
  await expect(dialog.locator('a[href="https://example.com/seekmoon.apk"]')).toHaveCount(0);
  // The dialog reuses the list the page already read.
  expect(manifestRequests).toBe(1);
});

test('a signed-out visitor lands on Chat and finds app downloads', async ({ page }) => {
  const app = await installConsole(page);
  await page.route('**/v2/auth/me', route => route.fulfill({ status: 401 }));
  let manifestRequests = 0;
  await page.route('**/desktop/releases/latest.json', route => {
    manifestRequests += 1;
    return route.fulfill({ json: {
      version: '0.3.1',
      url: 'https://example.com/releases/0.3.1',
      platforms: {
        'macos-arm64': { url: 'https://example.com/mac.tar.gz', size: 154000000 },
        'macos-arm64-dmg': { url: 'https://example.com/mac.dmg', size: 139500000 },
        'windows-x64': { url: 'https://example.com/win-setup.exe' },
        browser: { url: 'https://example.com/console.tar.gz' },
      },
    } });
  });
  await page.goto('/index.html');
  await expect(page).toHaveURL(/\/cloud$/);
  await expect(page.getByRole('main').getByRole('heading', { level: 2 })).toBeVisible();
  await expect(page.locator('main [data-console-action="sign-in"]')).toBeEnabled();
  // Device choice lives in the signed-in sidebar, not on the Cloud home.
  await expect(page.locator('main a[href^="/device"]')).toHaveCount(0);
  expect(app.socket).toBeNull();
  const inline = page.getByRole('main').getByRole('region');
  await expect(inline).toContainText('0.3.1');
  for (const path of ['mac.dmg', 'win-setup.exe', 'releases/0.3.1']) {
    await expect(inline.locator(`a[href="https://example.com/${path}"]`)).toBeVisible();
  }
  await expect(inline.getByRole('link')).toHaveCount(3);
  // The sidebar's dialog shows the list the page already read.
  await page.locator('.sidebar-toggle').click();
  await openAccountMenu(page);
  await page.locator('#sidebar-menu-download').click();
  const dialog = page.locator('#download-dialog');
  await expect(dialog).toContainText('0.3.1');
  await expect(dialog.locator('a[href="https://example.com/mac.dmg"]')).toBeVisible();
  expect(manifestRequests).toBe(1);
});
