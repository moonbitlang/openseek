import { test, expect } from '@playwright/test';
import { VizBrowserHarness, traceDocument } from './support/viz_browser_harness.js';

// One run: the root session, a child agent spawned from a tool step inside its
// first turn, and a background job the first turn waited on. Enough shape to
// cover nesting, status colour, the narrowest-bar rule and the critical path.
function demoRun({ live = false } = {}) {
  return traceDocument({
    rootId: 'viz-1',
    t0: 1_000,
    tEnd: 61_000,
    live,
    sessions: [
      { session_id: 'viz-1', title: 'Rewrite the parser', depth: 0, start: 1_000 },
      {
        session_id: 'viz-1-sr-1',
        title: 'Audit the parser',
        depth: 1,
        start: 25_000,
        parent: 'viz-1',
      },
    ],
    spans: [
      { id: 'run', kind: 'run', label: 'viz-1', start: 1_000, end: 61_000, depth: 0 },
      { id: 't1', kind: 'turn', label: 'Turn 1', start: 1_000, end: 40_000, depth: 1, parent: 'run' },
      { id: 'llm1', kind: 'llm', label: 'model call', start: 1_000, end: 6_000, depth: 2, parent: 't1', sequence: 2 },
      {
        id: 'job',
        kind: 'job',
        label: 'background job',
        start: 6_000,
        end: 24_000,
        depth: 2,
        parent: 't1',
        job: 'job-7',
      },
      {
        id: 'sub',
        kind: 'tool',
        label: 'subagent mbtx: Audit the parser',
        start: 24_000,
        end: 39_000,
        depth: 2,
        parent: 't1',
        metadata: { brief: 'explore finished' },
      },
      {
        id: 'sr1-t1',
        kind: 'turn',
        label: 'Turn 1',
        start: 25_000,
        end: 38_000,
        depth: 3,
        parent: 'sub',
        session_id: 'viz-1-sr-1',
        title: 'Audit the parser',
      },
      { id: 't2', kind: 'turn', label: 'Turn 2', start: 40_000, end: 61_000, depth: 1, parent: 'run' },
      {
        id: 'boom',
        kind: 'tool',
        label: 'shell',
        start: 41_000,
        end: 41_003,
        depth: 2,
        parent: 't2',
        status: 'failed',
      },
      {
        id: 'steer',
        kind: 'milestone',
        label: 'steer',
        start: 50_000,
        end: 50_000,
        depth: 2,
        parent: 't2',
        tag: 'steer',
      },
    ],
    stats: { critical_path: ['run', 't2', 'boom'], critical_path_ms: 20_003 },
  });
}

async function openRun(page, viewer) {
  viewer.trajectory = demoRun();
  await viewer.install();
  await viewer.goto('#t=viz-1');
  await page.locator('.waterfall-row').first().waitFor();
}

test('the waterfall draws one run on one axis, parents before children', async ({ page }) => {
  const viewer = new VizBrowserHarness(page);
  await openRun(page, viewer);

  // The header counts the whole run, not just the opened session.
  await expect(page.locator('.header-id')).toHaveText('run viz-1');
  await expect(page.locator('.header-meta')).toContainText('2 session(s)');
  await expect(page.locator('.header-meta')).toContainText('3 turn(s)');

  const rows = page.locator('.waterfall-row');
  await expect(rows).toHaveCount(8);
  await page.getByRole('button', { name: 'Key steps' }).click();
  await expect(page.getByRole('button', { name: 'All steps' })).toBeVisible();
  await expect(rows).toHaveCount(9);
  // Depth order is the tree order: a child's rows land after the step that
  // spawned them, so the child lane reads as work inside that step.
  // Turns in multi-session runs carry their lane caption so two `Turn 1`s
  // stay distinguishable without repeating the title on every child step.
  const labels = await rows.evaluateAll(elements => elements.map(el => ({
    name: el.querySelector('.waterfall-name').textContent,
    lane: el.querySelector('.waterfall-caption')?.textContent ?? '',
    depth: Number(el.querySelector('.waterfall-label').style.paddingLeft.replace('px', '')),
  })));
  const at = lane => labels.findIndex(row => row.lane === lane);
  const named = name => labels.findIndex(row => row.name === name);
  const spawned = named('subagent mbtx: Audit the parser');
  expect(at('Audit the parser')).toBeGreaterThan(spawned);
  expect(named('Turn 2')).toBeGreaterThan(at('Audit the parser'));
  expect(labels[named('Turn 1')].depth).toBeGreaterThan(labels[0].depth);
  // The caption names the lane the row belongs to, and child-session turns use
  // a compact `S1` badge inline (`Sub-turn 1` in the hover card).
  expect(labels[at('Audit the parser')].lane).toBe('Audit the parser');
  expect(labels[at('Audit the parser')].name).toBe('S1');
  expect(labels[named('Turn 1')].lane).toBe('main');

  // Every bar sits inside the track and none has a negative offset.
  const geometry = await rows.evaluateAll(elements => elements.map(el => {
    const bar = el.querySelector('.waterfall-bar');
    return { left: parseFloat(bar.style.left), width: parseFloat(bar.style.width) };
  }));
  for (const bar of geometry) {
    expect(bar.left).toBeGreaterThanOrEqual(0);
    expect(bar.width).toBeGreaterThan(0);
    if (bar.left < 100) {
      expect(bar.left + bar.width).toBeLessThanOrEqual(100.5);
    }
  }
  // A 3 ms tool call stays visible instead of collapsing to nothing.
  const boom = geometry[named('shell')];
  expect(boom.width).toBeGreaterThanOrEqual(0.35);

  // Status and criticality are readable without hovering.
  await expect(page.locator('.waterfall-row.status-failed')).toHaveCount(1);
  await expect(page.locator('.waterfall-row.critical')).toHaveCount(3);
  // The legend names every kind the run actually uses.
  await expect(page.locator('.waterfall-legend-item')).toHaveCount(8);

  // The headline numbers are cards, and the single failed step is one click
  // away instead of a scroll hunt.
  await expect(page.locator('.stat')).toHaveCount(7);
  await expect(page.locator('.stat').filter({ hasText: 'errors' })).toContainText('1');
  await expect(page.locator('.stat-jump')).toHaveCount(0);
  // An envelope draws what it contains as ticks, so its shape reads even
  // folded. The run holds two turns.
  expect(await rows.first().locator('.waterfall-tick').count()).toBe(2);
  // The end hairline and scale mark where the axis and work land.
  await expect(page.locator('.waterfall-scale .scale-label').first()).toBeVisible();
  await expect(page.locator('.waterfall-end-line')).toHaveCount(1);
  // Turn rows with failed children carry a failure diamond marker.
  await expect(page.locator('.waterfall-fail-diamond').first()).toBeVisible();
  // The activity strip draws one column per slice of that same axis, and the
  // failure the run contains is marked on it.
  await expect(page.locator('.activity-col')).toHaveCount(60);
  await expect(page.locator('.activity-error')).not.toHaveCount(0);
  // The hover card shows structured turn metrics plus metadata, without a duplicate native title tooltip.
  await expect(rows.nth(1)).not.toHaveAttribute('title', /.+/);
  await expect(rows.nth(1).locator('.waterfall-tip')).toContainText('turn');
  await expect(rows.nth(1).locator('.waterfall-tip .wf-tip-row').first()).toContainText('LLM');

  expect(viewer.pageErrors).toEqual([]);
});

test('a running span extends to the reader clock and stays open', async ({ page }) => {
  const viewer = new VizBrowserHarness(page);
  viewer.trajectory = demoRun({ live: true });
  const trace = JSON.parse(JSON.stringify(viewer.trajectory));
  // The last turn has not ended: the viewer must draw it up to now, not to an
  // invented end, and mark its right edge as open.
  const last = trace.spans.find(span => span.id === 't2');
  delete last.ended_at_ms;
  trace.t_end_ms = last.started_at_ms;
  viewer.trajectory = trace;
  await viewer.install();
  await viewer.goto('#t=viz-1');
  const open = page.locator('.waterfall-row.open');
  await expect(open).toHaveCount(1);
  await expect(open.locator('.waterfall-name')).toHaveText('Turn 2');
  const width = await open.locator('.waterfall-bar')
    .evaluate(bar => parseFloat(bar.style.width));
  expect(width).toBeGreaterThan(0);
  await expect(page.locator('.header-meta')).toContainText('live');
  expect(viewer.pageErrors).toEqual([]);
});

test('the session header opens the run and Turns folded / unfolded toggles earlier turns', async ({ page }) => {
  const viewer = new VizBrowserHarness(page);
  viewer.trajectory = demoRun();
  await viewer.install();
  await viewer.goto();
  await viewer.openSession();

  await page.getByRole('link', { name: 'Trajectory' }).click();
  await page.locator('.waterfall-row').first().waitFor();
  expect(new URL(page.url()).hash).toBe('#t=viz-1');
  await expect(page.getByRole('button', { name: 'Back to log' })).toHaveCount(0);

  const unfolded = page.getByRole('button', { name: 'Turns unfolded' });
  await expect(unfolded).toBeVisible();
  await expect(unfolded).not.toHaveClass(/\bactive\b/);
  await unfolded.click();
  const folded = page.getByRole('button', { name: 'Turns folded' });
  await expect(folded).toBeVisible();
  await expect(folded).toHaveClass(/\bactive\b/);
  await expect(page.locator('.waterfall-row', { hasText: 'Audit the parser' })).toHaveCount(0);
  await expect(page.locator('.waterfall-row', { has: page.locator('.waterfall-name', { hasText: /^Turn 2$/ }) })).toBeVisible();
  await expect(page.locator('.waterfall-row', { has: page.locator('.waterfall-name', { hasText: /^shell$/ }) })).toBeVisible();

  await folded.click();
  await expect(page.getByRole('button', { name: 'Turns unfolded' })).toBeVisible();
  await expect(page.locator('.waterfall-row', { hasText: 'Audit the parser' })).toHaveCount(2);
  expect(viewer.pageErrors).toEqual([]);
});

test('the failures filter keeps the failed step and the rows that place it', async ({ page }) => {
  const viewer = new VizBrowserHarness(page);
  await openRun(page, viewer);
  const rows = page.locator('.waterfall-row');
  await expect(rows).toHaveCount(8);

  // One tool call failed, so the cut keeps it, its turn and the run — and the
  // label counts it before the reader clicks.
  const toggle = page.getByRole('button', { name: /Failures/ });
  await expect(toggle).toContainText('1');
  await toggle.click();
  await expect(rows).toHaveCount(3);
  await expect(rows.last().locator('.waterfall-name')).toHaveText('shell');
  await expect(page.locator('.waterfall-row.status-failed')).toHaveCount(1);

  await toggle.click();
  await expect(rows).toHaveCount(8);
  expect(viewer.pageErrors).toEqual([]);
});

test('a run with no failures says so instead of drawing an empty axis', async ({ page }) => {
  const viewer = new VizBrowserHarness(page);
  const clean = demoRun();
  clean.spans.find(span => span.id === 'boom').status = 'succeeded';
  viewer.trajectory = clean;
  await viewer.install();
  await viewer.goto('#t=viz-1');
  await page.locator('.waterfall-row').first().waitFor();

  const toggle = page.getByRole('button', { name: /Failures/ });
  await expect(toggle).toContainText('none');
  await toggle.click();
  await expect(page.locator('.trajectory-placeholder'))
    .toContainText('no failed steps');
  await expect(page.locator('.waterfall-row')).toHaveCount(0);
  expect(viewer.pageErrors).toEqual([]);
});

test('the axis carries a dated scale and the grid it casts', async ({ page }) => {
  const viewer = new VizBrowserHarness(page);
  viewer.trajectory = demoRun();
  await viewer.install();
  await viewer.goto('#t=viz-1');
  await page.locator('.waterfall-row').first().waitFor();

  const labels = page.locator('.waterfall-scale .scale-label');
  await expect(labels.first()).toBeVisible();
  expect(await labels.count()).toBeGreaterThan(1);
  // One hairline per label, in the column the bars are drawn in, so a mark
  // names the same instant above and below.
  const lines = page.locator('.waterfall-grid-line');
  expect(await lines.count()).toBe(await labels.count());
  expect(await lines.first().evaluate(el => el.style.left))
    .toBe(await labels.first().evaluate(el => el.style.left));
  expect(viewer.pageErrors).toEqual([]);
});

test('a lane spawned by the run is marked with its role', async ({ page }) => {
  const viewer = new VizBrowserHarness(page);
  viewer.trajectory = demoRun();
  await viewer.install();
  await viewer.goto('#t=viz-1');
  await page.locator('.waterfall-row').first().waitFor();

  // One badge per lane, at the head of its rows: the run's own session, and
  // the agent it spawned.
  await expect(page.locator('.lane-role-main')).toHaveCount(1);
  await expect(page.locator('.lane-role-sub')).toHaveCount(1);
  await expect(page.locator('.lane-role-sub'))
    .toHaveAttribute('title', 'sub-agent viz-1-sr-1, spawned by viz-1');
  expect(viewer.pageErrors).toEqual([]);
});

test('a standalone export opens the run it baked, with no server', async ({ page }) => {
  const viewer = new VizBrowserHarness(page);
  viewer.trajectory = demoRun();
  await viewer.install({ standalone: true });
  await viewer.goto();
  await viewer.openSession();

  // The archive carried the run, so the link is offered and the waterfall
  // draws from the baked document — no request leaves the file.
  await page.getByRole('link', { name: 'Trajectory' }).click();
  await expect(page.locator('.waterfall-row')).toHaveCount(8);
  expect(viewer.apiCalls).toEqual([]);
  expect(viewer.pageErrors).toEqual([]);
});

test('a standalone export without that run does not offer the link', async ({ page }) => {
  const viewer = new VizBrowserHarness(page);
  // No `trajectory`: nothing was baked, and there is no server to fold one.
  await viewer.install({ standalone: true });
  await viewer.goto();
  await viewer.openSession();
  await expect(page.getByRole('link', { name: 'Trajectory' })).toHaveCount(0);
  expect(viewer.pageErrors).toEqual([]);
});

test('picking a session from the sidebar leaves the run behind', async ({ page }) => {
  const viewer = new VizBrowserHarness(page);
  viewer.trajectory = demoRun();
  await viewer.install();
  await viewer.goto('#t=viz-1');
  await page.locator('.waterfall-row').first().waitFor();

  await expect(page.locator('.session-item')).toHaveCount(0);
  await page.getByRole('button', { name: 'Show sessions' }).click();
  await page.locator('.session-item').first().click();
  await page.locator('.waterfall-row').first().waitFor({ state: 'detached' });
  // The run left the address bar too, so a refresh lands on the log the reader
  // chose instead of reopening the waterfall.
  expect(new URL(page.url()).hash).not.toContain('t=');
  expect(viewer.pageErrors).toEqual([]);
});

test('a run the server cannot fold says so instead of drawing an empty axis', async ({ page }) => {
  const viewer = new VizBrowserHarness(page);
  // `this.trajectory` stays null: the route answers 404, as it does for an id
  // with no session file behind it.
  await viewer.install();
  await viewer.goto('#t=viz-missing');
  await expect(page.locator('.trajectory-placeholder')).toContainText('could not load');
  await expect(page.locator('.waterfall-row')).toHaveCount(0);
});

test('a poll that changes nothing keeps the drawing and spends no document', async ({ page }) => {
  const viewer = new VizBrowserHarness(page);
  viewer.trajectoryCursor = 'c1';
  viewer.trajectory = demoRun({ live: true });
  await viewer.install({ watchMs: 60 });
  await viewer.goto('#t=viz-1');
  const rows = page.locator('.waterfall-row');
  await expect(rows).toHaveCount(8);

  // The viewer echoes the cursor the document carried…
  await expect
    .poll(() => viewer.trajectoryRequests.some(url => url.includes('cursor=c1')))
    .toBe(true);
  // …and the `unchanged` answer leaves the drawing exactly as it was.
  await page.waitForTimeout(200);
  await expect(rows).toHaveCount(8);
  await expect(rows.first().locator('.waterfall-name')).toHaveText('viz-1');
  expect(viewer.pageErrors).toEqual([]);
});

test('a row opens its session log at the event the span records', async ({ page }) => {
  const viewer = new VizBrowserHarness(page);
  await openRun(page, viewer);

  await page.getByRole('button', { name: 'Key steps' }).click();
  const link = page.locator('.waterfall-row')
    .filter({ has: page.locator('.waterfall-name', { hasText: 'model call' }) })
    .first()
    .locator('.waterfall-open');
  // The model call in the fixture is durable event 2 of `viz-1`.
  await expect(link).toHaveAttribute('href', '#s=viz-1&seq=2');
  await link.click();
  // The log replaces the waterfall, and the seq= it arrived with survives the
  // selection so the reader lands on that event.
  await expect(page.locator('.waterfall-row')).toHaveCount(0);
  await expect(page.locator('.header-id', { hasText: 'viz-1' })).toBeVisible();
  expect(new URL(page.url()).hash).toContain('seq=2');
  expect(viewer.pageErrors).toEqual([]);
});

test('folding a step hides its subtree and keeps the rest in place', async ({ page }) => {
  const viewer = new VizBrowserHarness(page);
  await openRun(page, viewer);

  const rows = page.locator('.waterfall-row');
  await expect(rows).toHaveCount(8);
  // Folding the first turn takes its job, subagent step and the whole child
  // lane with it — three rows — and leaves the run, the folded turn itself,
  // and the second turn with its two steps.
  const turn = page.locator('.waterfall-row', { has: page.locator('.waterfall-name', { hasText: /^Turn 1$/ }) }).first();
  await turn.locator('.waterfall-toggle').click();
  await expect(rows).toHaveCount(5);
  await expect(page.locator('.waterfall-row', { hasText: 'Audit the parser' })).toHaveCount(0);
  await expect(page.locator('.waterfall-row.collapsed')).toHaveCount(1);
  // A leaf has nothing to fold, so it keeps an empty slot instead of a chevron.
  const leaf = page.locator('.waterfall-row').filter({ has: page.locator('.waterfall-name', { hasText: /^shell$/ }) });
  await expect(leaf.locator('.waterfall-toggle.placeholder')).toHaveCount(1);

  // Unfolding brings it all back.
  await page.locator('.waterfall-row.collapsed .waterfall-toggle').click();
  await expect(rows).toHaveCount(8);
  expect(viewer.pageErrors).toEqual([]);
});

test('clickable legend items toggle visibility of their span kinds', async ({ page }) => {
  const viewer = new VizBrowserHarness(page);
  await openRun(page, viewer);
  const rows = page.locator('.waterfall-row');
  await page.getByRole('button', { name: 'Key steps' }).click();
  await expect(rows).toHaveCount(9);

  const modelChip = page.locator('.waterfall-legend-item', { hasText: 'model' });
  await modelChip.click();
  await expect(modelChip).toHaveClass(/\bmuted\b/);
  await expect(rows).toHaveCount(8);
  await expect(page.locator('.waterfall-row.kind-llm')).toHaveCount(0);

  await modelChip.click();
  await expect(modelChip).not.toHaveClass(/\bmuted\b/);
  await expect(rows).toHaveCount(9);
  expect(viewer.pageErrors).toEqual([]);
});

test('a night of idle folds away, and the axis can show it at scale', async ({ page }) => {
  const viewer = new VizBrowserHarness(page);
  // Two short bursts of work a day apart, inside one run.
  viewer.trajectory = traceDocument({
    rootId: 'viz-1',
    t0: 0,
    tEnd: 86_400_000,
    spans: [
      { id: 'run', kind: 'run', label: 'viz-1', start: 0, end: 86_400_000 },
      { id: 'a', kind: 'tool', label: 'first', start: 0, end: 60_000, parent: 'run' },
      { id: 'b', kind: 'tool', label: 'second', start: 86_340_000, end: 86_400_000, parent: 'run' },
    ],
  });
  await viewer.install();
  await viewer.goto('#t=viz-1');
  await page.locator('.waterfall-row').first().waitFor();

  const width = async () => page.locator('.waterfall-row')
    .filter({ has: page.locator('.waterfall-name', { hasText: /^first$/ }) })
    .locator('.waterfall-bar')
    .evaluate(bar => parseFloat(bar.style.width));

  // Folded: a minute of work is a real share of the frame, not a hairline.
  const folded = await width();
  expect(folded).toBeGreaterThan(20);
  await expect(page.locator('.trajectory-totals')).toContainText('idle folded');
  // The folded night sits directly inside the activity strip with its duration.
  await expect(page.locator('.activity-gap')).toHaveCount(1);
  await expect(page.locator('.activity-gap').first()).toContainText('23h');

  // At true scale the same minute is a sliver of the day, as it really is.
  const idleFolded = page.locator('.mode-button', { hasText: 'Idle folded' });
  await expect(idleFolded).toHaveClass(/\bactive\b/);
  await idleFolded.click();
  // Wait for the re-render before measuring: the width is read off the DOM.
  const idleScale = page.locator('.mode-button', { hasText: 'Idle at scale' });
  await expect(idleScale).toBeVisible();
  await expect(idleScale).not.toHaveClass(/\bactive\b/);
  await expect(page.locator('.trajectory-totals')).not.toContainText('idle folded');
  // At true scale nothing is folded, so no idle slot is drawn.
  await expect(page.locator('.activity-gap')).toHaveCount(0);
  expect(await width()).toBeLessThan(1);

  // Zooming to 1h clips the early burst and fills the axis with the trailing burst.
  await page.locator('.zoom-button', { hasText: '1h' }).click();
  await expect(page.locator('.waterfall-row', { has: page.locator('.waterfall-name', { hasText: /^first$/ }) })).toHaveCount(0);
  await expect(page.locator('.waterfall-row', { has: page.locator('.waterfall-name', { hasText: /^second$/ }) })).toBeVisible();
  expect(viewer.pageErrors).toEqual([]);
});

// A job's own output: the record and a page of the file it wrote, as
// `/api/sessions/<key>/jobs/<job>` serves them.
function jobReply({
  text = '',
  size = text.length,
  nextOffset = size,
  headOmitted = false,
  stale = false,
  outputBytes = size,
  outputTruncated = false,
  state = { kind: 'exited', code: 0 },
  error = null,
}) {
  return {
    found: true,
    job: {
      id: 'job-7',
      generation: 'gen-1',
      state,
      command: 'mbtx run build.mbtx',
      description: 'build the package',
      started_at_ms: 6_000,
      finished_at_ms: 24_000,
      output_bytes: outputBytes,
      output_file: 'fg-7.out',
      output_truncated: outputTruncated,
      invalid_utf8: false,
      output_error: null,
    },
    output: error === null
      ? { text, start_offset: size - text.length, next_offset: nextOffset, size, head_omitted: headOmitted, stale }
      : { error },
  };
}

test('a job row opens the log the job wrote', async ({ page }) => {
  const viewer = new VizBrowserHarness(page);
  viewer.trajectory = demoRun();
  viewer.jobLogs.set('viz-1/job-7', jobReply({
    text: 'building\nwarning: unused import\n',
  }));
  await viewer.install();
  await viewer.goto('#t=viz-1');
  await page.locator('.waterfall-row').first().waitFor();

  const jobRow = page.locator('.waterfall-row.kind-job');
  // The way in is on the row itself, not behind a hover: a job that ran for
  // forty minutes is the row a reader most wants to open.
  const button = jobRow.locator('.job-log-button');
  await expect(button).toBeVisible();
  await expect(button).toHaveAttribute('aria-expanded', 'false');
  await button.click();

  const block = page.locator('.job-log');
  await expect(block.locator('.job-log-text')).toContainText('warning: unused import');
  // The header says which job and how it ended, so a scrolled-past row still
  // reads.
  await expect(block.locator('.job-log-title')).toContainText('job job-7');
  await expect(block.locator('.job-log-title')).toContainText('exited 0');
  // The span's own start rides along, so a legacy job id reused by an earlier
  // engine run resolves to the record this row is about.
  expect(viewer.jobRequests).toEqual(['/api/sessions/viz-1/jobs/job-7?start=6000']);
  await expect(button).toHaveAttribute('aria-expanded', 'true');

  // Folding it away leaves the row, and opening it again does not re-read a
  // finished job.
  await block.locator('.job-log-close').click();
  await expect(page.locator('.job-log')).toHaveCount(0);
  await expect(button).toHaveAttribute('aria-expanded', 'false');
  expect(viewer.pageErrors).toEqual([]);
});

test('a job with no saved record says so instead of showing an empty log', async ({ page }) => {
  const viewer = new VizBrowserHarness(page);
  await openRun(page, viewer);

  await page.locator('.waterfall-row.kind-job .job-log-button').click();
  // A missing record and an empty file must not look alike: one is an error.
  const error = page.locator('.job-log-error');
  await expect(error).toHaveAttribute('role', 'alert');
  await expect(error).toContainText('no saved record');
  await expect(page.locator('.job-log-text')).toHaveCount(0);
  expect(viewer.pageErrors).toEqual([]);
});

test('a long job log says its earlier output is not shown', async ({ page }) => {
  const viewer = new VizBrowserHarness(page);
  viewer.trajectory = demoRun();
  viewer.jobLogs.set('viz-1/job-7', jobReply({
    text: 'tail line\n',
    size: 4_200_000,
    nextOffset: 4_200_000,
    outputBytes: 4_200_000,
    headOmitted: true,
  }));
  await viewer.install();
  await viewer.goto('#t=viz-1');
  await page.locator('.waterfall-row').first().waitFor();

  await page.locator('.waterfall-row.kind-job .job-log-button').click();
  await expect(page.locator('.job-log-text')).toContainText('tail line');
  await expect(page.locator('.job-log-note')).toContainText('earlier output is not shown');
  await expect(page.locator('.job-log-title')).toContainText('4 MB');
  expect(viewer.pageErrors).toEqual([]);
});

test('a running job appends what it printed since the last page', async ({ page }) => {
  const viewer = new VizBrowserHarness(page);
  viewer.trajectory = demoRun({ live: true });
  viewer.jobLogs.set('viz-1/job-7', url => {
    // The first page is the tail so far; a poll continuing from its end gets
    // the lines written since, exactly as the store would answer.
    if (url.searchParams.get('cursor') === String('12')) {
      return jobReply({
        text: 'second page\n',
        size: 24,
        nextOffset: 24,
        state: { kind: 'running' },
      });
    }
    return jobReply({
      text: 'first page\n',
      size: 12,
      nextOffset: 12,
      state: { kind: 'running' },
    });
  });
  await viewer.install({ watchMs: 60 });
  await viewer.goto('#t=viz-1');
  await page.locator('.waterfall-row').first().waitFor();

  await page.locator('.waterfall-row.kind-job .job-log-button').click();
  const text = page.locator('.job-log-text');
  await expect(text).toContainText('first page');
  // The open log follows its own file while the job runs, from where the last
  // page ended rather than from the top.
  await expect
    .poll(() => viewer.jobRequests.some(url => url.includes('cursor=12')))
    .toBe(true);
  await expect(text).toContainText('second page');
  expect(viewer.pageErrors).toEqual([]);
});

test('a standalone export offers no job log it cannot read', async ({ page }) => {
  const viewer = new VizBrowserHarness(page);
  // An archive bakes session logs and trajectories, not job outputs, so the
  // button would only fail on click; it is not offered.
  viewer.trajectory = demoRun();
  await viewer.install({ standalone: true });
  await viewer.goto();
  await viewer.openSession();
  await page.getByRole('link', { name: 'Trajectory' }).click();
  await expect(page.locator('.waterfall-row.kind-job')).toHaveCount(1);
  await expect(page.locator('.job-log-button')).toHaveCount(0);
  expect(viewer.pageErrors).toEqual([]);
});

test('multiple idle gaps keep activity gap blocks aligned with waterfall bars', async ({ page }) => {
  const viewer = new VizBrowserHarness(page);
  viewer.trajectory = traceDocument({
    rootId: 'viz-1',
    t0: 0,
    tEnd: 100_000_000,
    spans: [
      { id: 'run', kind: 'run', label: 'viz-1', start: 0, end: 100_000_000 },
      { id: 's1', kind: 'tool', label: 's1', start: 0, end: 10_000, parent: 'run' },
      { id: 's2', kind: 'tool', label: 's2', start: 20_000_000, end: 20_010_000, parent: 'run' },
      { id: 's3', kind: 'tool', label: 's3', start: 40_000_000, end: 40_010_000, parent: 'run' },
      { id: 's4', kind: 'tool', label: 's4', start: 60_000_000, end: 60_010_000, parent: 'run' },
      { id: 's5', kind: 'tool', label: 's5', start: 99_990_000, end: 100_000_000, parent: 'run' },
    ],
  });
  await viewer.install();
  await viewer.goto('#t=viz-1');
  await page.locator('.waterfall-row').first().waitFor();

  const lastGap = page.locator('.activity-gap').last();
  const bar = page.locator('.waterfall-row')
    .filter({ has: page.locator('.waterfall-name', { hasText: /^s5$/ }) })
    .locator('.waterfall-bar');
  const gapRight = await lastGap.evaluate(
    el => parseFloat(el.style.left) + parseFloat(el.style.width),
  );
  const barLeft = await bar.evaluate(el => parseFloat(el.style.left));
  expect(Math.abs(gapRight - barLeft)).toBeLessThan(0.2);
  expect(viewer.pageErrors).toEqual([]);
});

test('failures filter reveals a failed step inside a collapsed turn', async ({ page }) => {
  const viewer = new VizBrowserHarness(page);
  await openRun(page, viewer);
  const turn = page.locator('.waterfall-row', { has: page.locator('.waterfall-name', { hasText: /^Turn 2$/ }) }).first();
  await turn.locator('.waterfall-toggle').click();
  await expect(page.locator('.waterfall-row.status-failed')).toHaveCount(0);

  await page.getByRole('button', { name: /Failures/ }).click();
  await expect(page.locator('.waterfall-row.status-failed')).toHaveCount(1);
  expect(viewer.pageErrors).toEqual([]);
});

test('a multi-job wait row opens each waited job log independently', async ({ page }) => {
  const viewer = new VizBrowserHarness(page);
  viewer.trajectory = traceDocument({
    rootId: 'viz-1',
    t0: 0,
    tEnd: 10_000,
    spans: [
      { id: 'run', kind: 'run', label: 'viz-1', start: 0, end: 10_000 },
      { id: 'wait', kind: 'wait', label: 'job_wait', start: 1_000, end: 8_000, parent: 'run', job: 'job-1', jobs: ['job-1', 'job-2'] },
    ],
  });
  viewer.jobLogs.set('viz-1/job-1', jobReply({ text: 'output from one\n' }));
  viewer.jobLogs.set('viz-1/job-2', jobReply({ text: 'output from two\n' }));
  await viewer.install();
  await viewer.goto('#t=viz-1');
  await page.locator('.waterfall-row').first().waitFor();

  const waitRow = page.locator('.waterfall-row.kind-wait');
  await waitRow.getByRole('button', { name: /job-1\.out/ }).click();
  await waitRow.getByRole('button', { name: /job-2\.out/ }).click();
  await expect(page.locator('.job-log-text')).toHaveCount(2);
  await expect(page.locator('.job-log-text').nth(0)).toContainText('output from one');
  await expect(page.locator('.job-log-text').nth(1)).toContainText('output from two');
  expect(viewer.pageErrors).toEqual([]);
});

test('deep-linking #t=<root>&job=<id> highlights the job row and opens its log', async ({ page }) => {
  const viewer = new VizBrowserHarness(page);
  viewer.trajectory = demoRun();
  viewer.jobLogs.set('viz-1/job-7', jobReply({ text: 'focused output\n' }));
  await viewer.install();
  await viewer.goto('#t=viz-1&job=job-7');

  const focused = page.locator('.waterfall-row.job-focus');
  await expect(focused).toHaveCount(1);
  await expect(focused).toHaveClass(/kind-job/);
  await expect(page.locator('.job-log-text')).toContainText('focused output');
  expect(viewer.pageErrors).toEqual([]);
});

test('deep-linking #t=<root>&job=<id>&start=<ms> disambiguates repeated legacy job ids', async ({ page }) => {
  const viewer = new VizBrowserHarness(page);
  viewer.trajectory = traceDocument({
    rootId: 'viz-1',
    t0: 0,
    tEnd: 12_000,
    spans: [
      { id: 'run', kind: 'run', label: 'viz-1', start: 0, end: 12_000 },
      { id: 'job-old', kind: 'job', label: 'background job bg-1', start: 1_000, end: 3_000, parent: 'run', job: 'bg-1' },
      { id: 'job-new', kind: 'job', label: 'background job bg-1', start: 7_000, end: 10_000, parent: 'run', job: 'bg-1' },
    ],
  });
  await viewer.install();
  await viewer.goto('#t=viz-1&job=bg-1&start=7000');

  const focused = page.locator('.waterfall-row.job-focus');
  await expect(focused).toHaveCount(1);
  await expect(page.locator('.waterfall-row.kind-job').nth(1)).toHaveClass(/job-focus/);
  expect(viewer.pageErrors).toEqual([]);
});

test('desktop trajectory hides the session sidebar by default and jumps job rows to Background Jobs', async ({ page }) => {
  const viewer = new VizBrowserHarness(page);
  viewer.trajectory = traceDocument({
    rootId: 'viz-1',
    t0: 0,
    tEnd: 10_000,
    spans: [
      { id: 'run', kind: 'run', label: 'viz-1', start: 0, end: 10_000 },
      { id: 'job-1', kind: 'job', label: 'background job bg-1', start: 2_000, end: 6_000, parent: 'run', job: 'bg-1' },
    ],
  });
  await viewer.install();
  await page.addInitScript(() => {
    window.__OPENSEEK_DESKTOP_JOBS__ = true;
  });
  const desktopRequests = [];
  await page.route('**/api/desktop/open_job**', route => {
    desktopRequests.push(new URL(route.request().url()).search);
    return route.fulfill({ status: 200, contentType: 'application/json', body: '{"ok":true}' });
  });
  await viewer.goto('#t=viz-1');
  await page.locator('.waterfall-row').first().waitFor();

  await expect(page.getByRole('button', { name: 'Show sessions' })).toBeVisible();
  const jobButton = page.locator('.waterfall-row.kind-job .job-log-button');
  await expect(jobButton).toHaveText('Jobs ↗');
  await jobButton.click();
  await expect.poll(() => desktopRequests.length).toBe(1);
  expect(desktopRequests[0]).toBe('?session=viz-1&job=bg-1&start=2000');
  await expect(page.locator('.job-log')).toHaveCount(0);
  expect(viewer.pageErrors).toEqual([]);
});

test('lazy trajectory requests ?lazy=1 and expands folded historical turns on demand via ?turn=', async ({ page }) => {
  const viewer = new VizBrowserHarness(page);
  const lazyDoc = {
    schema_version: 1,
    root_session_id: 'viz-1',
    t0_ms: 0,
    t_end_ms: 30_000,
    live: false,
    sessions: [
      { session_id: 'viz-1', title: 'Lazy run', depth: 0, started_at_ms: 0, ended_at_ms: 30_000 },
    ],
    spans: [
      { id: 'run', session_id: 'viz-1', title: 'Lazy run', depth: 0, kind: 'run', status: 'succeeded', label: 'viz-1', started_at_ms: 0, ended_at_ms: 30_000 },
      { id: 't1', parent_id: 'run', session_id: 'viz-1', title: 'Lazy run', depth: 1, kind: 'turn', status: 'succeeded', label: 'Turn 1', started_at_ms: 0, ended_at_ms: 10_000 },
      { id: 't2', parent_id: 'run', session_id: 'viz-1', title: 'Lazy run', depth: 1, kind: 'turn', status: 'succeeded', label: 'Turn 2', started_at_ms: 20_000, ended_at_ms: 30_000 },
      { id: 't2-tool', parent_id: 't2', session_id: 'viz-1', depth: 2, kind: 'tool', status: 'succeeded', label: 'shell: build', started_at_ms: 20_000, ended_at_ms: 25_000 },
    ],
    stats: {
      wall_ms: 30_000, llm_ms: 0, tool_ms: 10_000, wait_ms: 0, job_ms: 0,
      prompt_tokens: 0, completion_tokens: 0, critical_path_ms: 5_000,
      critical_path: ['run', 't1'], span_count: 5, turn_count: 2, session_count: 1,
    },
    lazy_summary: {
      unloaded_turns: ['t1'],
      failed_count: 1,
      waiting_ms: 0,
      busy_segments: [[0, 10_000], [20_000, 25_000]],
      activity_buckets: [],
      turn_summaries: {
        t1: [1, 1000, 1, 5000, 1, 5000, 0],
        t2: [0, 0, 1, 5000, 0, 0, 0],
      },
    },
  };
  await viewer.install();
  await page.route('**/api/trajectory/**', route => {
    const url = new URL(route.request().url());
    viewer.trajectoryRequests.push(url.pathname + url.search);
    if (url.searchParams.get('turn') === 't1') {
      return route.fulfill({
        contentType: 'application/json',
        body: JSON.stringify({
          root_session_id: 'viz-1',
          turn_id: 't1',
          spans: [
            { id: 't1-tool', parent_id: 't1', session_id: 'viz-1', depth: 2, kind: 'tool', status: 'failed', label: 'shell: test', started_at_ms: 1_000, ended_at_ms: 6_000 },
          ],
        }),
      });
    }
    return route.fulfill({ contentType: 'application/json', body: JSON.stringify(lazyDoc) });
  });
  await viewer.goto('#t=viz-1');
  await page.locator('.waterfall-row').first().waitFor();

  expect(viewer.trajectoryRequests[0]).toContain('lazy=1');
  await expect(page.getByRole('button', { name: 'Failures · 1' })).toBeVisible();
  const t1Row = page.locator('.waterfall-row', { hasText: 'Turn 1' });
  await expect(t1Row.locator('.waterfall-toggle')).toHaveText('▸');
  await t1Row.locator('.waterfall-toggle').click();
  await expect.poll(() => viewer.trajectoryRequests.some(r => r.includes('turn=t1'))).toBe(true);
  await expect(page.locator('.waterfall-row', { hasText: 'shell: test' })).toBeVisible();
  await expect(t1Row.locator('.waterfall-toggle')).toHaveText('▾');
  expect(viewer.pageErrors).toEqual([]);
});

test('virtualized waterfall keeps spacer anchors stable during wheel scrolling', async ({ page }) => {
  const viewer = new VizBrowserHarness(page);
  const spans = [
    { id: 'run', kind: 'run', label: 'viz-1', start: 0, end: 200_000, depth: 0 },
  ];
  for (let i = 1; i <= 150; i += 1) {
    spans.push({
      id: `t-${i}`,
      kind: 'turn',
      label: `Turn ${i}`,
      start: (i - 1) * 1000,
      end: i * 1000,
      depth: 1,
      parent: 'run',
    });
  }
  viewer.trajectory = traceDocument({
    rootId: 'viz-1',
    t0: 0,
    tEnd: 200_000,
    spans,
  });
  await viewer.install();
  await viewer.goto('#t=viz-1');
  await page.locator('.waterfall-row').first().waitFor();

  await expect(page.locator('.waterfall-spacer')).toHaveCount(2);
  const before = await page.locator('.main').evaluate(el => ({
    scrollTop: el.scrollTop,
    scrollHeight: el.scrollHeight,
    anchor: getComputedStyle(el).overflowAnchor,
  }));
  expect(before.anchor).toBe('none');
  expect(before.scrollTop).toBe(0);

  // Hovering a virtualized row must still show its .waterfall-tip unclipped.
  const firstRow = page.locator('.waterfall-row').first();
  await firstRow.hover();
  const tip = firstRow.locator('.waterfall-tip');
  await expect(tip).toBeVisible();
  const tipBox = await tip.boundingBox();
  expect(tipBox && tipBox.height).toBeGreaterThan(20);

  await page.locator('.main').hover();
  await page.mouse.wheel(0, 240);
  await expect.poll(async () => page.locator('.main').evaluate(el => Math.round(el.scrollTop))).toBeGreaterThan(100);
  const after = await page.locator('.main').evaluate(el => ({
    scrollTop: el.scrollTop,
    scrollHeight: el.scrollHeight,
  }));
  // One moderate wheel gesture must advance near 240px instead of jumping toward the bottom.
  expect(after.scrollTop).toBeLessThan(800);
  expect(after.scrollHeight).toBe(before.scrollHeight);
  await expect(page.locator('.waterfall-spacer')).toHaveCount(2);
  expect(viewer.pageErrors).toEqual([]);
});
