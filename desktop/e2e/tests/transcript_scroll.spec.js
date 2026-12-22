import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

// Enough turns to make the transcript scroll in the default viewport.
function longSessionEvents(prefix) {
  const events = [];
  let sequence = 1;
  for (let turn = 1; turn <= 60; turn += 1) {
    events.push({
      sequence,
      ts: 1_781_144_350_123 + sequence * 1_000,
      item: {
        kind: 'user',
        payload: { content: `${prefix} question ${turn}` },
      },
    });
    sequence += 1;
    events.push({
      sequence,
      ts: 1_781_144_350_123 + sequence * 1_000,
      item: {
        kind: 'assistant',
        payload: { content: `${prefix} answer ${turn}` },
      },
    });
    sequence += 1;
  }
  return events;
}

function longMarkdownEvents() {
  const longReply = Array.from({ length: 160 }, (_, index) =>
    `Paragraph ${index + 1}: ` +
    'Repeated prose with `inline_code_token`, **emphasis**, and [a link](https://example.com) ' +
    'so narrowing the viewport wraps every paragraph onto additional lines.',
  ).join('\n\n');
  return [
    {
      sequence: 1,
      ts: 1_781_144_350_000,
      item: { kind: 'user', payload: { content: 'Long reply prompt' } },
    },
    {
      sequence: 2,
      ts: 1_781_144_351_000,
      item: { kind: 'assistant', payload: { content: longReply } },
    },
  ];
}

async function openConversation(page, title, firstQuestion) {
  await page.getByText(title, { exact: true }).first().click();
  await page.locator('.transcript .msg-content', { hasText: firstQuestion }).first().waitFor();
}

function distanceFromBottom(transcript) {
  return transcript.evaluate(node =>
    node.scrollHeight - node.scrollTop - node.clientHeight);
}

function relativeTopInTranscript(locator) {
  return locator.evaluate(node => {
    const scroller = document.getElementById('transcript');
    return node.getBoundingClientRect().top - scroller.getBoundingClientRect().top;
  });
}

test('returning to a conversation restores scroll position and sending re-pins a scrolled-up transcript', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  const first = longSessionEvents('First fixture:');
  const second = longMarkdownEvents();
  app.liveSessions.push({
    id: 'session-2',
    title: 'Second browser fixture',
    updated_at_ms: 2,
  });
  app.onRpc('session.load', request => {
    const id = request.params?.session;
    const events = id === 'session-2' ? second : first;
    return {
      session: { version: 1, id, events },
      prediction: null,
      watermark: events.at(-1).sequence,
    };
  });
  await app.install();
  await app.goto();
  await openConversation(page, 'Rabbita browser fixture', /^First fixture: question 1$/);

  const transcript = page.locator('#transcript');
  await transcript.evaluate(node => { node.scrollTop = 600; });
  await expect.poll(() => transcript.evaluate(node => node.scrollTop)).toBe(600);

  await page.locator('.conversation-row[title="session-2"]').click();
  await page.locator('.transcript .msg-content', { hasText: /^Long reply prompt$/ }).waitFor();
  // A conversation opened for the first time starts at its tail.
  await expect.poll(() => distanceFromBottom(transcript)).toBeLessThanOrEqual(4);

  // Anchor mid-reply on Paragraph 80 inside the long Markdown response.
  const paragraph = transcript.locator('.msg-content.markdown > p').nth(79);
  await expect(paragraph).toContainText('Paragraph 80:');
  await paragraph.evaluate(node => {
    const scroller = document.getElementById('transcript');
    scroller.scrollTop += node.getBoundingClientRect().top - scroller.getBoundingClientRect().top;
  });
  await expect.poll(async () => Math.abs(await relativeTopInTranscript(paragraph))).toBeLessThan(2);

  // Returning to the multi-turn conversation restores its saved offset.
  await page.locator('.conversation-row[title="session-1"]').click();
  await page.locator('.transcript .msg-content', { hasText: /^First fixture: question 1$/ }).waitFor();
  await expect.poll(() => transcript.evaluate(node => node.scrollTop)).toBe(600);

  // Narrowing the viewport while away rewraps preceding paragraphs taller;
  // returning must keep Paragraph 80 anchored rather than reusing the old pixel top.
  await page.setViewportSize({ width: 800, height: 900 });
  await page.locator('.conversation-row[title="session-2"]').click();
  await expect(paragraph).toContainText('Paragraph 80:');
  await expect.poll(async () => Math.abs(await relativeTopInTranscript(paragraph))).toBeLessThan(2);

  // Sending re-pins a transcript the reader had scrolled up, and streamed deltas stay pinned.
  await page.setViewportSize({ width: 1280, height: 720 });
  await page.locator('.conversation-row[title="session-1"]').click();
  await page.locator('.transcript .msg-content', { hasText: /^First fixture: question 1$/ }).waitFor();
  await transcript.evaluate(node => { node.scrollTop = 0; });
  await expect.poll(() => transcript.evaluate(node => node.scrollTop)).toBe(0);

  await page.locator('#task').fill('Run the browser E2E turn');
  await page.locator('#send').click();
  await expect.poll(() => app.requests.some(request =>
    request.method === 'agent.start')).toBe(true);
  await expect.poll(() => distanceFromBottom(transcript)).toBeLessThanOrEqual(4);

  app.notify('agent.started', {
    run_id: 'run-e2e',
    session: 'session-1',
    session_root: '/workspace/.openseek',
    model: 'deepseek-v4-pro',
    max_steps: 1000,
  });
  app.notify('agent.event', {
    run_id: 'run-e2e',
    session: 'session-1',
    event: {
      event: 'assistant_delta',
      content: Array.from({ length: 40 }, (_, line) => `Streamed line ${line}`).join('\n\n'),
    },
  });
  await expect(transcript).toContainText('Streamed line 39');
  await expect.poll(() => distanceFromBottom(transcript)).toBeLessThanOrEqual(4);
});

test('minimal transcript clears jump to latest when the answered turn fits the viewport', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  app.sessionEvents = [
    { sequence: 1, item: { kind: 'user', payload: { content: 'Show the browser fixture minimal mode' } } },
    {
      sequence: 2,
      item: {
        kind: 'assistant',
        payload: {
          content: '',
          tool_calls: [{ id: 'script', name: 'mbtx', arguments: JSON.stringify({ description: 'Check project details' }) }],
        },
      },
    },
    {
      sequence: 3,
      item: {
        kind: 'assistant',
        payload: {
          content: Array.from({ length: 60 }, (_, index) => `Progress paragraph ${index}.`).join('\n\n'),
        },
      },
    },
  ];
  await app.install();
  await app.goto();
  await app.openSession();
  const transcript = page.locator('#transcript');
  const jump = page.getByTitle('Jump to latest', { exact: true });
  await expect(page.locator('#stream .minimal-tools')).toBeVisible();
  await transcript.evaluate(node => { node.scrollTop = 0; });
  await expect(jump).toBeVisible();

  // Removing the process from scrollTop=0 changes the available range
  // without a scroll event. The old unpinned state must not leave a button
  // over the answer.
  const event = {
    sequence: 4,
    item: { kind: 'terminal', payload: { kind: 'finished', message: 'Finished checking.' } },
  };
  app.sessionEvents.push(event);
  app.notify('session.event', {
    session: 'session-1',
    session_root: '/workspace/.openseek',
    sequence: event.sequence,
    event,
  });
  await expect(page.getByText('Finished checking.', { exact: true })).toBeVisible();
  await expect(page.locator('#stream .minimal-call')).toHaveCount(0);
  await expect(jump).toBeHidden();
});
