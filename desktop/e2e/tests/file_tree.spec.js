import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

test('file tree exposes hierarchy and one keyboard entry with directional navigation', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  app.directoryEntries['/workspace'] = [
    { name: 'src', is_dir: true },
    { name: 'README.md', is_dir: false },
  ];
  app.directoryEntries['/workspace/src'] = [
    { name: 'nested', is_dir: true },
    { name: 'main.mbt', is_dir: false },
  ];
  app.directoryEntries['/workspace/src/nested'] = [{ name: 'child.mbt', is_dir: false }];
  app.workingFiles['src/main.mbt'] = 'fn main {}\n';
  await app.install();
  await app.goto();
  await app.openSession();
  await page.getByRole('button', { name: 'Hide sidebar', exact: true }).click();
  await app.openReview();
  const files = page.locator('#explorer-files-tab');
  await files.click();
  const tree = page.locator('#workspace-file-tree');
  const src = tree.getByRole('treeitem', { name: 'src', exact: true });
  const readme = tree.getByRole('treeitem', { name: 'README.md', exact: true });
  await expect(src).toBeVisible();
  await files.press('Tab');
  await expect(src).toBeFocused();
  await expect(src).toHaveAttribute('aria-level', '1');
  await expect(src).toHaveAttribute('aria-setsize', '2');
  await expect(src).toHaveAttribute('aria-expanded', 'false');
  await src.press('Control+Alt+ArrowRight');
  await expect(src).toHaveAttribute('aria-expanded', 'false');
  await src.press('ArrowRight');
  await expect(src).toHaveAttribute('aria-expanded', 'true');
  await expect(src).toBeFocused();
  const nested = tree.getByRole('treeitem', { name: 'nested', exact: true });
  await expect(nested).toBeVisible();
  await src.press('ArrowRight');
  await expect(nested).toBeFocused();
  await expect(nested).toHaveAttribute('aria-level', '2');
  await nested.press('Enter');
  const child = tree.getByRole('treeitem', { name: 'child.mbt', exact: true });
  await expect(child).toBeVisible();
  await nested.press('ArrowRight');
  await expect(child).toBeFocused();
  await child.press('ArrowLeft');
  await expect(nested).toBeFocused();
  await nested.press('ArrowLeft');
  await expect(child).toHaveCount(0);
  await expect(nested).toBeFocused();
  await nested.press('ArrowDown');
  const main = tree.getByRole('treeitem', { name: 'main.mbt', exact: true });
  await expect(main).toBeFocused();
  await expect(main).toHaveAttribute('aria-selected', 'false');
  await main.press('Enter');
  await expect(main).toHaveAttribute('aria-selected', 'true');
  await expect(page.locator('#viewer-host')).toContainText(/fn\s+main/);
  await main.focus();
  await main.press('End');
  await expect(readme).toBeFocused();
  await readme.press('Home');
  await expect(src).toBeFocused();
  // Focus changes before Rabbita renders the new roving tab stop. Counting
  // one tab stop alone can still observe README's previous tabindex=0.
  await expect(src).toHaveAttribute('tabindex', '0');
  await expect(tree.locator('[role="treeitem"][tabindex="0"]')).toHaveCount(1);
  await src.press('Tab');
  await expect(tree.locator(':focus')).toHaveCount(0);
  await page.keyboard.press('Shift+Tab');
  await expect(src).toBeFocused();
  // A filesystem refresh preserves the focused path despite positional DOM reuse.
  await main.focus();
  await expect.poll(() => app.requests.filter(request => request.method === 'fs.watch').length).toBeGreaterThan(0);
  const notifyChange = (events) => {
    const watch = app.requests.filter(request => request.method === 'fs.watch').at(-1);
    app.notify('fs.changed', { root: '/workspace', generation: watch.params.generation, baseline: false, events });
  };
  app.directoryEntries['/workspace/src'] = [{ name: 'main.mbt', is_dir: false }];
  notifyChange([{ kind: 'remove', path: 'src/nested' }]);
  await expect(nested).toHaveCount(0);
  await expect(main).toBeFocused();
  app.directoryEntries['/workspace/src'] = [];
  notifyChange([{ kind: 'remove', path: 'src/main.mbt' }]);
  await expect(main).toHaveCount(0);
  await expect(src).toBeFocused();
  // An update must not pull focus back from controls outside the tree.
  await files.focus();
  app.directoryEntries['/workspace'] = [];
  notifyChange([{ kind: 'remove', path: 'src' }, { kind: 'remove', path: 'README.md' }]);
  await expect(src).toHaveCount(0);
  await expect(files).toBeFocused();
  await files.press('Tab');
  await expect(tree).toBeFocused();
});

test('directory link group_40/nested focuses and reveals its destination after loading and on repeated clicks', async ({ page }) => {
  const target = 'group_40/nested';
  const app = new DesktopBrowserHarness(page);
  app.directoryEntries['/workspace'] = [{ name: 'group_40', is_dir: true }];
  app.directoryEntries['/workspace/group_40'] = [{ name: 'nested', is_dir: true }];
  app.directoryEntries['/workspace/group_40/nested'] = [{ name: 'child.mbt', is_dir: false }];
  app.sessionEvents = [
    { sequence: 1, item: { kind: 'user', payload: { content: 'Show the browser fixture directory' } } },
    { sequence: 2, item: { kind: 'assistant', payload: {
      content: `[Target directory](./${target}/)`,
    } } },
  ];
  app.onRpc('host.open_path', () => ({ opened: false, directory_target: { path: target } }));
  app.rpcDelays.set('fs.read_directory', 300);
  await app.install();
  await app.goto();
  await app.openSession();
  const link = page.locator('.transcript').getByRole('button', { name: 'Target directory' });
  const tree = page.locator('#workspace-file-tree');
  const destination = tree.getByRole('treeitem', { name: 'nested', exact: true });
  await link.click();
  await expect(destination).toBeFocused();
  await expect(destination).toHaveAttribute('aria-expanded', 'true');
  await expect(tree.getByRole('treeitem', { name: 'child.mbt', exact: true })).toBeVisible();
  const reads = app.requests.filter(request => request.method === 'fs.read_directory').length;
  await link.click();
  await expect(destination).toBeFocused();
  expect(app.requests.filter(request => request.method === 'fs.read_directory')).toHaveLength(reads);
});
