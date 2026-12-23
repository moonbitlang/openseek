import { readFileSync } from 'node:fs';
import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

test('bundled diagram examples render as SVG in the transcript', async ({ page }) => {
  const selectors = {
    mermaid: '.chat-mermaid',
    diago: '.chat-diago',
    plantuml: '[data-diagram-language="uml"]',
  };
  const examples = Object.entries(selectors).map(([language, selector]) => {
    const guidePath = `../../../prompt/guides/diagrams/${language}.md`;
    const guide = readFileSync(new URL(guidePath, import.meta.url), 'utf8');
    const fence = new RegExp('^```' + language + '\\n[\\s\\S]*?^```$', 'gm');
    const blocks = [...guide.matchAll(fence)].map(match => match[0]);
    expect(blocks.length, language).toBeGreaterThan(0);
    return { selector, blocks };
  });
  const app = new DesktopBrowserHarness(page);
  app.sessionEvents = [
    { sequence: 1, item: { kind: 'user', payload: { content: 'Show the browser fixture diagrams from the bundled reference' } } },
    { sequence: 2, item: { kind: 'assistant', payload: { content: examples.flatMap(({ blocks }) => blocks).join('\n\n') } } },
  ];
  await app.install();
  await app.goto();
  await app.openSession();

  for (const { selector, blocks } of examples) {
    const diagrams = page.locator('#transcript').locator(selector);
    await expect(diagrams).toHaveCount(blocks.length);
    for (const diagram of await diagrams.all()) {
      await expect(diagram.locator('svg:not(svg svg)')).toBeVisible();
      await expect(diagram.locator('pre')).toHaveCount(0);
    }
  }
});

test('transcript renders editor diagram fences and retains them across updates and themes', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  app.sessionEvents = [
    { sequence: 1, item: { kind: 'user', payload: { content: 'Show the browser fixture diagrams' } } },
    { sequence: 2, item: { kind: 'assistant', payload: { content: [
      '```mermaid\nflowchart LR\nAlpha --> Beta\n```',
      '```d2\na -> b\n```',
      '```diago\nc -> d\n```',
      '```uml\n@startuml\nparticipant Alice\nAlice -> Bob : hello\n@enduml\n```',
      '```plantuml\n@startuml\nparticipant Carol\nCarol -> Dave : hello\n@enduml\n```',
      '```d2\na ->\n```',
      '```mermaid\nnot a diagram <img src=x onerror=alert(1)>\n```',
      '```Mermaid\nflowchart LR\nPlain --> Code\n```',
    ].join('\n\n') } } },
  ];
  await app.install();
  await page.emulateMedia({ colorScheme: 'light' });
  await app.goto();
  await app.openSession();

  const transcript = page.locator('#transcript');
  const mermaid = transcript.locator('.chat-mermaid').first();
  await expect(mermaid.locator('svg')).toBeVisible();
  await expect(mermaid.locator('svg')).toContainText('Alpha');
  await expect(transcript.locator('[data-diagram-language="diago"] svg:not(svg svg)')).toHaveCount(2);
  await expect(transcript.locator('[data-diagram-language="uml"] svg')).toHaveCount(2);
  await expect(transcript.locator('pre code.language-d2')).toHaveText('a ->');
  await expect(transcript.locator('pre code.language-Mermaid')).toContainText('Plain --> Code');
  const invalid = transcript.locator('.chat-mermaid').last();
  await expect(invalid.locator('pre code')).toHaveText('not a diagram <img src=x onerror=alert(1)>');
  await expect(invalid.locator('img, svg')).toHaveCount(0);

  // An unrelated Rabbita update must preserve the imperative subtree.
  const originalSvg = await mermaid.locator('svg').elementHandle();
  const originalD2 = await transcript.locator('.chat-diago svg:not(svg svg)').first().elementHandle();
  await page.locator('#task').fill('Unrelated composer update');
  await expect.poll(() => originalSvg.evaluate(svg => svg.isConnected)).toBe(true);
  await expect.poll(() => originalD2.evaluate(svg => svg.isConnected)).toBe(true);
  await expect(mermaid.locator('svg')).toHaveCount(1);

  // System appearance is a real application input, exercising the full theme
  // projection and a fresh SVG/controller after the async renderer completes.
  await page.emulateMedia({ colorScheme: 'dark' });
  await expect(transcript).toHaveAttribute('data-transcript-theme', 'dark');
  await expect.poll(() => originalSvg.evaluate(svg => svg.isConnected)).toBe(false);
  await expect(mermaid.locator('svg')).toContainText('Beta');
  await expect.poll(() => originalD2.evaluate(svg => svg.isConnected)).toBe(true);
  await expect(transcript.locator('[data-diagram-language="uml"] svg')).toHaveCount(2);

  const workspace = app.projectRow('/workspace');
  await workspace.hover();
  await workspace.getByTitle('New conversation in this project').click();
  await expect(transcript.locator('.chat-mermaid')).toHaveCount(0);
  await app.openSession();
  await expect(transcript.locator('.chat-mermaid').first().locator('svg')).toContainText('Alpha');
});

test('streaming mermaid renders only closed fences, including in committed messages', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  await app.install();
  await app.goto();
  await app.openSession();
  const run = { run_id: 'diagram-run', session: 'session-1' };
  app.notify('agent.started', {
    ...run, session_root: '/workspace/.openseek', model: 'deepseek-v4-pro', max_steps: 1000,
  });
  let content = '```mermaid\nflowchart LR\nA --> B';
  app.notify('agent.event', { ...run, event: { event: 'assistant_delta', content } });
  const live = page.locator('#transcript .msg.streaming');
  await expect(live.locator('pre code')).toContainText('A --> B');
  for (let i = 0; i < 10; i++) {
    const delta = `\nB --> N${i}`;
    content += delta;
    app.notify('agent.event', { ...run, event: { event: 'assistant_delta', content: delta } });
    await expect(live.locator('pre code')).toContainText(`N${i}`);
    // No render target exists, so neither compiler can run for this prefix.
    await expect(live.locator('[data-transcript-diagram]')).toHaveCount(0);
  }
  const closing = '\n```\n';
  content += closing;
  app.notify('agent.event', { ...run, event: { event: 'assistant_delta', content: closing } });
  const renderedDiagram = live.locator('[data-transcript-diagram] svg').first();
  await expect(renderedDiagram).toBeVisible();
  const svg = await renderedDiagram.elementHandle();
  const tail = '\nFollowing prose.\n\n```mermaid\nflowchart LR\nFinal --> Done';
  content += tail;
  app.notify('agent.event', { ...run, event: { event: 'assistant_delta', content: tail } });
  await expect(live.locator('pre code')).toContainText('Final --> Done');
  await expect(live.locator('[data-transcript-diagram]')).toHaveCount(1);
  expect(await svg.evaluate(node => node.isConnected)).toBe(true);

  // Completion does not change the rule: the first closed diagram renders,
  // and the second unclosed fence stays source in the saved message.
  const sequence = Math.max(...app.sessionEvents.map(event => event.sequence)) + 1;
  app.notify('session.event', {
    session: 'session-1', session_root: '/workspace/.openseek', sequence,
    event: { sequence, item: { kind: 'assistant', payload: { content } } },
  });
  app.notify('agent.event', { ...run, event: { event: 'assistant_message', content } });
  await expect(live).toHaveCount(0);
  const diagrams = page.locator('#transcript [data-transcript-diagram]');
  await expect(diagrams).toHaveCount(1);
  await expect(diagrams.first().locator('svg').first()).toBeVisible();
  await expect(page.locator('#transcript pre code').last()).toHaveText('flowchart LR\nFinal --> Done');
});

test('transcript Mermaid labels cannot run script', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  const source = [
    'flowchart LR',
    'A["<img src=x onerror=alert(1)>"] --> B["<b onclick=alert(2)>bold</b>"]',
    'click B "javascript:alert(3)"',
  ].join('\n');
  app.sessionEvents = [
    { sequence: 1, item: { kind: 'user', payload: { content: 'Show the hostile label fixture' } } },
    { sequence: 2, item: { kind: 'assistant', payload: { content: `\`\`\`mermaid\n${source}\n\`\`\`` } } },
  ];
  const dialogs = [];
  page.on('dialog', dialog => { dialogs.push(dialog.message()); dialog.dismiss(); });
  await app.install();
  await app.goto();
  await app.openSession();
  const diagram = page.locator('#transcript .chat-mermaid');
  await expect(diagram.locator('svg')).toContainText('bold');
  await expect(diagram.locator('[onerror], [onclick], [href^="javascript"], img')).toHaveCount(0);
  await diagram.locator('svg').getByText('bold').click();
  expect(dialogs).toEqual([]);
});

test('transcript keeps Mermaid source when its renderer cannot load', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  app.sessionEvents = [
    { sequence: 1, item: { kind: 'user', payload: { content: 'Show the offline fixture' } } },
    { sequence: 2, item: { kind: 'assistant', payload: { content: '```mermaid\nflowchart LR\nA --> B\n```' } } },
  ];
  await app.install();
  await page.route('**/assets/mermaid.wasm', route => route.abort());
  const failed = page.waitForEvent('requestfailed', request => request.url().endsWith('/assets/mermaid.wasm'));
  await app.goto();
  await app.openSession();
  await failed;
  const diagram = page.locator('#transcript .chat-mermaid');
  await expect(diagram.locator('pre code')).toHaveText('flowchart LR\nA --> B');
  await expect(diagram.locator('svg')).toHaveCount(0);
});
