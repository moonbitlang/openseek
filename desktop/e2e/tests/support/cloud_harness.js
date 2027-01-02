import { readFile } from 'node:fs/promises';
import { createHash } from 'node:crypto';
import { expect } from '@playwright/test';
import { DesktopBrowserHarness } from './desktop_browser_harness.js';
import { installNativeBridge } from './native_bridge.js';

export const authOrigin = 'https://moonbit365.com';
export const cloudOrigin = 'https://cloud.moonbit365.com';
export const sessionA = '11111111-1111-4111-8111-111111111111';
export const sessionB = '22222222-2222-4222-8222-222222222222';
export const sessionC = '33333333-3333-4333-8333-333333333333';
export const importedSession = '44444444-4444-4444-8444-444444444444';
const bundle = new URL('../../../dist/browser/', import.meta.url);

// Resolves with the first matching response once its request has ended, so the
// page has read the whole body. Use it instead of `response.finished()`, which
// never settles when the request ends as failed: the async HTTP client cancels
// the body stream after reading it, and Chromium can report that cancellation
// (net::ERR_ABORTED) before it reports the load as finished.
export function settledResponse(page, predicate) {
  return new Promise(resolve => {
    const settle = async request => {
      const response = await request.response();
      if (!response || !predicate(response)) return;
      page.off('requestfinished', settle);
      page.off('requestfailed', settle);
      resolve(response);
    };
    page.on('requestfinished', settle);
    page.on('requestfailed', settle);
  });
}

export const guest = { token: 'ts_fixture-guest', user: { user_id: '789', login: 'Guest', avatar_url: '' } };

export async function domesticGuest(page, { claimStatus = 201, Harness = CloudHarness } = {}) {
  const cloud = new Harness(page, { cached: false, domestic: true });
  cloud.sessionIds = [];
  const claims = [];
  // Keep all requests on the fixture, including optional release metadata.
  await page.route('https://moonbit365.cn/**', route => route.fulfill({ status: 404, body: '' }));
  await cloud.install();
  await page.route('https://moonbit365.cn/v1/auth/guest', async route => {
    claims.push({ method: route.request().method(), headers: await route.request().allHeaders() });
    await route.fulfill({ status: claimStatus, json: claimStatus === 201
      ? { ...guest, expires_at: new Date(Date.now() + 86400000).toISOString() }
      : { error: 'guest_limited' } });
  });
  return { cloud, claims };
}

export class CloudHarness {
  constructor(page, { desktop = false, cached = true, allowShell = false, domestic = false } = {}) {
    this.page = page;
    this.authOrigin = domestic ? 'https://moonbit365.cn' : authOrigin;
    this.cloudOrigin = domestic ? 'https://cloud.moonbit365.cn' : cloudOrigin;
    this.desktop = desktop;
    this.allowShell = allowShell;
    this.cached = cached;
    this.accountSignedIn = cached;
    this.device = new DesktopBrowserHarness(page);
    this.requests = [];
    this.hostRequests = [];
    this.notifications = [];
    this.userId = '123';
    this.listStatus = 200;
    this.importStatus = 201;
    this.createStatus = 201;
    this.pauseCreate = null;
    this.shareStatus = 200;
    this.exportSnapshots = new Map();
    // The account's Cloud skills library and the registry catalog it installs
    // from, as the Cloud service serves them.
    this.cloudSkills = [{
      id: 'moonbitlang-typst', name: 'typst', description: 'Compile Typst documents.',
      source: 'moonbitlang/typst@0.1.10',
      registry: { module_name: 'moonbitlang/typst' },
      enabled: true, builtin: true,
    }];
    this.skillCatalog = [];
    this.pauseSkillPatch = null;
    this.logoutStatus = 204;
    this.listOffline = false;
    this.streamCancellations = 0;
    this.pauseSessionEvents = null;
    this.controlSnapshots = new Map();
    this.manualTasks = false;
    this.pauseHistory = null;
    this.sessionIds = [sessionA, sessionB];
    this.generating = new Set();
    this.archived = new Set();
    this.approvals = new Map();
    this.sessionSettings = new Map();
    this.projects = [];
    this.worktreeProjects = new Set();
    this.worktrees = new Map();
    this.histories = new Map();
    this.historyTurns = new Map();
    this.nativeNotices = new Map();
    this.titles = new Map([[sessionA, 'Cloud fixture A'], [sessionB, 'Cloud fixture B']]);
    this.postCount = 0;
    this.completedPromptStreams = 0;
    this.exchangeCount = 0;
    this.authorization = null;
    this.pauseAuthorizationCancel = null;
    this.taskCount = 0;
    this.mcpSockets = new Map();
    this.mcpFrames = [];
  }

  async install() {
    const { authOrigin, cloudOrigin } = this;
    await this.device.install();
    await this.page.exposeFunction('cloudWaitForEvent', index => this.eventPauses?.get(index));
    await this.page.exposeFunction('cloudStreamCancelled', () => this.streamCancellations++);
    await this.page.addInitScript(({ cached, cloudOrigin }) => {
      if (window !== window.top) return;
      window.cloudUnhandledRejections = [];
      window.addEventListener('unhandledrejection', event => window.cloudUnhandledRejections.push(String(event.reason)));
      if (cached && !sessionStorage.getItem('fixture-cloud-seeded')) {
        sessionStorage.setItem('fixture-cloud-seeded', 'true');
        localStorage.setItem('seekmoon.account.v1', JSON.stringify({ token: 'ts_fixture-123', user: { user_id: '123', login: 'octocat', avatar_url: '' } }));
      }
      const original = window.fetch;
      window.cloudSessionStreams = new Map();
      window.cloudSessionEvent = (session, frame) => {
        for (const controller of window.cloudSessionStreams.get(session) || []) {
          controller.enqueue(new TextEncoder().encode(frame));
        }
      };
      window.cloudFileStreams = new Map();
      window.cloudInvalidateFiles = (session, events) => {
        for (const controller of window.cloudFileStreams.get(session) || []) {
          controller.enqueue(new TextEncoder().encode(`event: workspace_invalidated\ndata: ${JSON.stringify(events ? { events } : {})}\n\n`));
        }
      };
      window.cloudCloseFileEvents = session => {
        for (const controller of window.cloudFileStreams.get(session) || []) controller.close();
        window.cloudFileStreams.delete(session);
      };
      window.fetch = async (...args) => {
        const response = await original(...args);
        const sessionEvents = String(args[0]).match(/\/v1\/sessions\/([^/]+)\/events$/);
        if (String(args[0]).startsWith(cloudOrigin) && sessionEvents && response.ok) {
          const initial = new TextEncoder().encode(await response.text());
          const session = decodeURIComponent(sessionEvents[1]);
          let current;
          return new Response(new ReadableStream({ start(controller) {
            current = controller;
            const streams = window.cloudSessionStreams.get(session) || new Set();
            streams.add(controller);
            window.cloudSessionStreams.set(session, streams);
            controller.enqueue(initial);
          }, cancel() {
            window.cloudSessionStreams.get(session)?.delete(current);
            window.cloudStreamCancelled();
          } }), { status: response.status, headers: response.headers });
        }
        const fileEvents = String(args[0]).match(/\/v1\/sessions\/([^/]+)\/files\/events$/);
        if (String(args[0]).startsWith(cloudOrigin) && fileEvents && response.ok) {
          const initial = new TextEncoder().encode(await response.text());
          const session = decodeURIComponent(fileEvents[1]);
          let current;
          return new Response(new ReadableStream({ start(controller) {
            current = controller;
            const streams = window.cloudFileStreams.get(session) || new Set();
            streams.add(controller);
            window.cloudFileStreams.set(session, streams);
            controller.enqueue(initial);
          }, cancel() {
            window.cloudFileStreams.get(session)?.delete(current);
          } }), { status: response.status, headers: response.headers });
        }
        if (String(args[0]).startsWith(cloudOrigin) && response.headers.get('content-type')?.startsWith('text/event-stream')) {
          const bytes = new TextEncoder().encode(await response.text());
          let cancelled = false;
          return new Response(new ReadableStream({ async start(controller) {
            // Stream byte-sized chunks to split UTF-8 and SSE fields.
            const boundaries = JSON.parse(response.headers.get('x-fixture-event-boundaries') || '[]');
            let eventIndex = 0;
            for (let i = 0; i < bytes.length;) {
              if (cancelled) return;
              const end = boundaries[eventIndex] > i
                ? Math.min(bytes.length, i + 1, boundaries[eventIndex])
                : Math.min(bytes.length, i + 1);
              controller.enqueue(bytes.slice(i, end));
              i = end;
              if (i === boundaries[eventIndex]) {
                await window.cloudWaitForEvent(eventIndex);
                eventIndex++;
              }
            }
            if (!cancelled) controller.close();
          }, cancel() {
            cancelled = true;
            window.cloudStreamCancelled();
          } }), { status: response.status, headers: response.headers });
        }
        return response;
      };
    }, { cached: this.cached, cloudOrigin });
    await this.page.route(`${authOrigin}/console/**`, async route => {
      const path = new URL(route.request().url()).pathname.replace(/^\/console\/(?:releases\/v[^/]+\/)?/, '') || 'index.html';
      const contentType = path.endsWith('.js') ? 'text/javascript' : path.endsWith('.css') ? 'text/css' : path.endsWith('.html') ? 'text/html' : 'application/octet-stream';
      await route.fulfill({ contentType, body: await readFile(new URL(path, bundle)) });
    });
    await this.page.route(`${authOrigin}/assets/**`, async route => {
      const path = new URL(route.request().url()).pathname.slice(1);
      const contentType = path.endsWith('.js') || path.endsWith('.mjs') ? 'text/javascript' : path.endsWith('.css') ? 'text/css' : path.endsWith('.html') ? 'text/html' : 'application/octet-stream';
      await route.fulfill({ contentType, body: await readFile(new URL(path, bundle)) });
    });
    await this.page.route(url => url.origin === authOrigin && (url.pathname.startsWith('/device/') || url.pathname === '/cloud' || url.pathname.startsWith('/cloud/')), async route => {
      if (!route.request().isNavigationRequest()) return route.continue();
      const html = await readFile(new URL('index.html', bundle), 'utf8');
      await route.fulfill({ contentType: 'text/html', body: html });
    });
    // Intercept legacy requests too, so accidental downgrades fail locally.
    await this.page.route(`${authOrigin}/{v1,v2}/auth/**`, async route => {
      const request = route.request();
      const path = new URL(request.url()).pathname;
      this.requests.push({ side: 'api', url: request.url(), path, method: request.method(), body: request.postData(), headers: await request.allHeaders() });
      if (path === '/v2/auth/me') {
        const signed = this.accountSignedIn || (request.headers().cookie || '').includes('fixture-account');
        return route.fulfill({ status: signed ? 200 : 401, contentType: 'application/json', body: JSON.stringify({ user_id: this.userId, login: 'octocat', avatar_url: '' }) });
      }
      if (path === '/v2/auth/session') {
        this.accountSignedIn = true;
        return route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify(this.account()) });
      }
      if (path === '/v2/auth/logout') {
        this.accountSignedIn = false;
        return route.fulfill({ status: this.logoutStatus, contentType: 'application/json', body: '{"error":"Fixture logout failed"}' });
      }
      if (path === '/v2/auth/login') {
        if (new URL(request.url()).searchParams.get('prompt') !== 'select_account') throw new Error('Explicit login must allow account selection');
        this.accountSignedIn = true;
        const destination = new URL(request.url()).searchParams.get('return_to') || '/console/';
        // Start a fresh navigation: HTTP redirects can bypass page-scoped mocks.
        return route.fulfill({ contentType: 'text/html', body: `<script>location.replace(${JSON.stringify(destination)})</script>` });
      }
      throw new Error(`Unexpected account request: ${path}`);
    });
    await this.page.route(`${cloudOrigin}/**`, route => this.cloudRequest(route));
    await this.page.routeWebSocket(cloudOrigin.replace('https:', 'wss:') + '/v1/sessions/*/mcp', socket => {
      const session = new URL(socket.url()).pathname.split('/')[3];
      this.mcpSockets.set(session, socket);
      socket.onMessage(async raw => {
        const frame = JSON.parse(raw);
        this.mcpFrames.push({ session, frame });
        if (frame.type === 'auth') {
          if (this.pauseMcpReady) await this.pauseMcpReady;
          socket.send(JSON.stringify({ type: 'ready' }));
        } else {
          this.onMcpReply?.(session, frame);
        }
      });
      socket.onClose(() => {
        if (this.mcpSockets.get(session) === socket) this.mcpSockets.delete(session);
      });
    });
    if (this.desktop) {
      await this.installDesktopBridge();
    }
  }

  account() { return { token: `ts_fixture-${this.userId}`, user: { user_id: this.userId, login: 'octocat', avatar_url: '' } }; }

  async installDesktopBridge() {
    await installNativeBridge(this.page, {
      hostProtocol: this.device.hostProtocol,
      onNotification: (method, params) => {
        this.notifications.push({ method, params });
      },
      onRequest: async request => {
        this.hostRequests.push(request);
        if (request.method === 'auth.status') return { connected: false, server_url: authOrigin };
        if (request.method === 'account.session') return this.accountSignedIn ? { session: this.account() } : {};
        if (request.method === 'auth.connect') {
          const authorization = this.authorization;
          if (authorization) {
            const settled = await authorization.promise;
            if (settled?.status || settled?.error) return settled;
          }
          if (this.authorizationError) {
            return typeof this.authorizationError === 'string'
              ? { error: this.authorizationError }
              : this.authorizationError;
          }
          this.accountSignedIn = true;
          return { connected: false, server_url: authOrigin, user: { login: 'octocat', avatar_url: '' } };
        }
        if (request.method === 'auth.cancel') {
          const authorization = this.authorization;
          if (this.pauseAuthorizationCancel) await this.pauseAuthorizationCancel;
          authorization?.resolve({ status: 'cancelled' });
          return { connected: false, server_url: authOrigin };
        }
        if (request.method === 'auth.disconnect') { this.accountSignedIn = false; return { connected: false, server_url: authOrigin }; }
        if (request.method === 'remote.access_set') return { connected: false, server_url: authOrigin };
        if (request.method === 'cloud.history_cache') return this.historyCache?.(request.params) ?? { kind: 'done' };
        if (request.method === 'cloud.mcp') return this.clientMcp?.(request.params) ?? { generation: 0, requests: [] };
        if (request.method === 'cloud.key') throw new Error('Cloud must not read local credentials');
        return this.device.dispatchRpc(request);
      },
    });
  }

  async cloudRequest(route) {
    const request = route.request();
    const path = new URL(request.url()).pathname;
    const headers = { 'Access-Control-Allow-Origin': this.authOrigin, 'Access-Control-Allow-Headers': 'Authorization, Content-Type, If-None-Match', 'Access-Control-Allow-Methods': 'GET, POST, PATCH, DELETE, OPTIONS', 'Access-Control-Expose-Headers': 'ETag, x-fixture-event-boundaries' };
    if (request.method() === 'OPTIONS') return route.fulfill({ status: 204, headers });
    this.requests.push({ side: 'cloud', url: request.url(), path, method: request.method(), body: request.postData(), headers: await request.allHeaders() });
    const json = (data, status = 200) => route.fulfill({ status, headers, contentType: 'application/json', body: JSON.stringify(data) });
    if (path === '/v1/schedules' && request.method() === 'GET') return json({ entries: [], runs: [] });
    if (path.endsWith('/questions/answer') && request.method() === 'POST') {
      const {session, id} = request.postDataJSON();
      const previous = this.controlState(session).data.questions;
      const questions = {generation: previous.generation + 1, requests: previous.requests.filter(q => q.id !== id)};
      await this.publishControl(session, {questions});
      return json(questions);
    }
    const github = path.match(/^\/v1\/sessions\/([^/]+)\/github\/([^/]+)$/);
    if (github && request.method() === 'POST') {
      return json(await this.device.dispatchRpc({ method: github[2], params: request.postDataJSON() }));
    }
    const artifacts = path.match(/^\/v1\/sessions\/([^/]+)\/artifacts$/);
    if (artifacts) {
      const remove = request.method() === 'DELETE';
      return json(this.device.replyFor({ method: remove ? 'session.artifacts_remove' : 'session.artifacts_list',
        params: { session: artifacts[1], artifact: remove ? request.postDataJSON() : undefined } }));
    }
    if (path === '/v1/me/github/repos') return json({ connected: true, repos: [], has_more: false, authorize_url: null });
    if (path === '/v1/me/connectors/list') return json({ connectors: [], authorization: null, error: null });
    const moonide = path.match(/^\/v1\/sessions\/[^/]+\/moonide\/(hover|definition|references|diagnostics|codelens)$/);
    if (moonide && request.method() === 'POST') {
      const empty = {
        hover: { value: '', markdown: false, has_range: false, start_line: 0, start_character: 0, end_line: 0, end_character: 0 },
        definition: { kind: 'locations', locations: [] },
        references: { kind: 'locations', locations: [] },
        diagnostics: { diagnostics: [] },
        codelens: { lenses: [] },
      };
      return json(empty[moonide[1]]);
    }
    if (/^\/v1\/sessions\/[^/]+\/files\/events$/.test(path)) {
      return route.fulfill({ status: 200, headers, contentType: 'text/event-stream', body: 'event: workspace_invalidated\ndata: {}\n\n' });
    }
    const control = path.match(/^\/v1\/sessions\/([^/]+)\/(control|events|commands|queue)$/);
    if (control) {
      const session = decodeURIComponent(control[1]);
      let operation = control[2];
      const snapshot = this.controlState(session);
      if (operation === 'control') return json(snapshot);
      if (operation === 'events') {
        if (this.pauseSessionEvents) await this.pauseSessionEvents;
        return route.fulfill({ status: 200, headers, contentType: 'text/event-stream', body: this.sseFrame('control_state', this.controlState(session)) });
      }
      const envelope = request.postDataJSON();
      if (operation === 'commands' && 'settings' in envelope) return json({}, 422);
      if (operation === 'commands' && envelope.command.command === 'prompt') {
        return this.promptCommand(route, json, headers, session, envelope.command);
      }
      if (operation === 'commands' && ['goal', 'compact'].includes(envelope.command.command)) {
        const rejected = envelope.task_id !== undefined && envelope.task_id !== snapshot.data.active_task_id ? 'task_mismatch' : null;
        if (rejected) return route.fulfill({ status: 409, headers, contentType: 'text/plain', body: rejected });
        if (envelope.command.command === 'compact') {
          if (snapshot.data.compact_queued || snapshot.data.compacting) return route.fulfill({ status: 409, headers, contentType: 'text/plain', body: 'compaction_busy' });
          await this.publishControl(session, { compact_queued: true });
        }
        return json({ accepted: true }, 202);
      }
      const body = operation === 'commands' ? { task_id: envelope.task_id, ...envelope.command } : envelope;
      if (operation === 'commands') operation = body.command === 'cancel' ? 'stop' : body.command;
      const current = this.controlState(session);
      const idleQueueEdit = operation === 'queue' && ['edit', 'withdraw'].includes(body.action)
        && current.data.status === 'idle' && current.data.paused;
      const rejected = (current.task_id !== body.task_id ? 'task_mismatch' : null)
        || (!current.data.active_task_id && !idleQueueEdit ? 'task_not_running' : null)
        || (operation !== 'stop' && current.data.status === 'stopping' ? 'task_stopping' : null);
      if (rejected) return control[2] === 'commands'
        ? route.fulfill({ status: 409, headers, contentType: 'text/plain', body: rejected })
        : json({ accepted: false, error: rejected, task_id: body.task_id }, 409);
      if (operation === 'stop') {
        await this.publishControl(session, { status: 'stopping' });
        return json({ accepted: true }, 202);
      }
      if (operation === 'steer') {
        if (!current.data.steers.some(item => item.submission_id === body.submission_id)) {
          await this.publishControl(session, { steers: [...current.data.steers, { submission_id: body.submission_id, status: 'pending' }] });
        }
        return json({ accepted: true }, 202);
      }
      const index = current.data.queue.findIndex(item => item.id === body.id);
      if (body.action !== 'add' && index < 0) return json({ accepted: false, error: 'queue_item_missing', task_id: body.task_id }, 409);
      const queue = current.data.queue.slice();
      const steers = current.data.steers.slice();
      if (body.action === 'add') {
        if (index < 0) queue.push({ id: body.id, content: body.content });
        else if (JSON.stringify(queue[index].content) !== JSON.stringify(body.content)) return json({ accepted: false, error: 'input_id_conflict', task_id: body.task_id }, 409);
      } else if (body.action === 'edit') queue[index] = { id: body.id, content: body.content };
      else {
        queue.splice(index, 1);
        if (body.action === 'steer') steers.push({ submission_id: body.id, status: 'pending' });
      }
      await this.publishControl(session, { queue, steers });
      return json({ accepted: true, task_id: body.task_id, action: body.action, id: body.id });
    }
    if (path === '/v1/me/preferences') return json({ allow_content_improvement: false });
    if (path === '/v1/skills/catalog') return json({ skills: this.skillCatalog });
    const preview = path.match(/^\/v1\/skills\/catalog\/([^/]+)\/([^/]+)$/);
    if (preview) return json({ content: `# ${decodeURIComponent(preview[2])}` });
    if (path === '/v1/me/skills' && request.method() === 'GET') return json({ skills: this.cloudSkills });
    if (path === '/v1/me/skills' && request.method() === 'POST') {
      const { module_name, version } = request.postDataJSON();
      const market = this.skillCatalog.find(skill => skill.module_name === module_name);
      if (!market) return route.fulfill({ status: 404, headers, contentType: 'text/plain', body: 'skill not found' });
      const id = module_name.toLowerCase().replace(/[^a-z0-9]+/g, '-');
      const previous = this.cloudSkills.find(skill => skill.id === id);
      const skill = {
        id, name: market.name, description: market.description, source: `${module_name}@${version}`,
        registry: { module_name }, enabled: previous?.enabled ?? true, builtin: false,
      };
      this.cloudSkills = [...this.cloudSkills.filter(item => item.id !== id), skill];
      return json(skill);
    }
    const skill = path.match(/^\/v1\/me\/skills\/([^/]+)(\/content)?$/);
    if (skill) {
      const item = this.cloudSkills.find(entry => entry.id === decodeURIComponent(skill[1]));
      if (!item) return route.fulfill({ status: 404, headers, contentType: 'text/plain', body: 'skill not found' });
      if (skill[2]) return json({ content: `# ${item.name}` });
      if (item.builtin) return route.fulfill({ status: 409, headers, contentType: 'text/plain', body: 'built-in skills are always enabled' });
      if (request.method() === 'PATCH') {
        item.enabled = request.postDataJSON().enabled;
        const snapshot = { ...item };
        if (this.pauseSkillPatch) await this.pauseSkillPatch;
        return json(snapshot);
      }
      if (request.method() === 'DELETE') {
        this.cloudSkills = this.cloudSkills.filter(entry => entry !== item);
        return route.fulfill({ status: 204, headers });
      }
    }
    if (path === '/v1/projects') {
      if (request.method() === 'POST') {
        const project = { id: crypto.randomUUID(), name: request.postDataJSON().name };
        this.projects.push(project);
        return json(project, 201);
      }
      return json({ projects: this.projects });
    }
    if (path.startsWith('/v1/projects/') && path.endsWith('/worktrees')) {
      const id = decodeURIComponent(path.split('/')[3]);
      return json({ worktrees: this.worktrees.get(id) ?? [], can_create: this.worktreeProjects.has(id) });
    }
    if (path.endsWith('/worktree') && request.method() === 'POST') {
      const session = path.split('/')[3];
      const rows = this.worktrees.get(this.sessionSettings.get(session)?.project_id);
      const row = rows?.find(item => item.sessions.includes(session));
      if (!row) return json({}, 404);
      row.present = true;
      return json({ name: row.name, worktrees: rows });
    }
    if (path.startsWith('/v1/projects/')) {
      const project = this.projects.find(p => path === '/v1/projects/' + p.id);
      if (!project) return json({}, 404);
      if (request.method() === 'PATCH') {
        project.name = request.postDataJSON().name;
        return json(project);
      }
      if (request.method() === 'DELETE' && new URL(request.url()).searchParams.get('confirm') === 'true') {
        this.projects = this.projects.filter(p => p !== project);
        this.sessionIds = this.sessionIds.filter(id => this.sessionSettings.get(id)?.project_id !== project.id);
        return route.fulfill({ status: 204, headers });
      }
      return json({}, 400);
    }
    if (path === '/v1/sessions/import' && request.method() === 'POST') {
      if (this.importStatus !== 201) {
        return route.fulfill({ status: this.importStatus, headers, contentType: 'text/plain', body: '' });
      }
      this.sessionIds = [importedSession, ...this.sessionIds.filter(id => id !== importedSession)];
      return json({ id: importedSession }, 201);
    }
    if (path === '/v1/sessions') {
      if (request.method() === 'POST') {
        if (this.pauseCreate) await this.pauseCreate;
        if (this.createStatus !== 201) return json({}, this.createStatus);
        this.approvals.set(sessionC, request.postDataJSON().approval);
        const { model = 'deepseek-flash', thinking = 'high', project_id, worktree } = request.postDataJSON();
        const settings = { model, thinking, project_id };
        if (worktree) {
          const rows = this.worktrees.get(project_id) ?? [];
          settings.worktree_id = `wt-${rows.length + 1}`;
          this.worktrees.set(project_id, [...rows, { name: settings.worktree_id, base: 'abc', sessions: [sessionC], path: '/repo/.worktrees/' + settings.worktree_id, present: true }]);
        }
        this.sessionSettings.set(sessionC, settings);
        this.sessionIds = [sessionC, ...this.sessionIds.filter(id => id !== sessionC)];
        return json({ id: sessionC }, 201);
      }
      if (this.listOffline) return route.abort('failed');
      if (this.pauseList) await this.pauseList;
      const status = this.listStatus;
      if (status === 401) this.listStatus = 200;
      return json({ allow_shell: this.allowShell, sessions: this.sessionIds.map(id => ({ id, title: this.titles.get(id) ?? null, pull_requests: (this.device.sessionArtifacts[id] ?? []).filter(a => a.type === 'pull_request').map(a => a.url), updated_at: 1000, generating: this.generating.has(id), archived: this.archived.has(id), approval: this.approvals.get(id) ?? 'ask', model: 'deepseek-flash', thinking: 'high', ...this.sessionSettings.get(id) })) }, status);
    }
    if (request.method() === 'PATCH' && /^\/v1\/sessions\/[^/]+$/.test(path)) {
      const body = request.postDataJSON();
      const session = decodeURIComponent(path.split('/').pop());
      const state = this.controlState(session).data;
      if (['model', 'thinking', 'approval'].some(key => key in body) && (this.generating.has(session) || state.compacting || state.compact_queued)) return json({}, 409);
      if (body.title !== undefined) this.titles.set(session, body.title);
      if (body.archived === true) this.archived.add(session);
      if (body.archived === false) this.archived.delete(session);
      if (body.approval !== undefined) this.approvals.set(session, body.approval);
      const settings = { model: 'deepseek-flash', thinking: 'high', ...this.sessionSettings.get(session) };
      if (body.model !== undefined) settings.model = body.model;
      if (body.thinking !== undefined) settings.thinking = body.thinking;
      this.sessionSettings.set(session, settings);
      return route.fulfill({ status: 204, headers });
    }
    if (request.method() === 'DELETE' && /^\/v1\/sessions\/[^/]+$/.test(path)) {
      const session = decodeURIComponent(path.split('/').pop());
      this.sessionIds = this.sessionIds.filter(id => id !== session);
      this.histories.delete(session);
      return route.fulfill({ status: 204, headers });
    }
    if (/^\/v1\/sessions\/[^/]+\/export$/.test(path)) {
      const session = decodeURIComponent(path.split('/')[3]);
      return json(this.exportSnapshots.get(session));
    }
    if (/^\/v1\/sessions\/[^/]+\/share$/.test(path)) {
      const body = request.postDataJSON();
      if (Object.keys(body).join(',') !== 'idempotency_key') throw new Error('Share accepts only the operation key');
      return json({ url: `${authOrigin}/v1/shares/sh_fixture` }, this.shareStatus);
    }
    const match = path.match(/^\/v1\/sessions\/([^/]+)\/messages$/);
    if (!match) throw new Error(`Unexpected Cloud request: ${path}`);
    const session = match[1];
    if (request.method() === 'GET') {
      const query = new URL(request.url()).searchParams;
      const turns = this.historyTurns.get(session);
      const limit = Number(query.get('limit'));
      let history = this.histories.get(session) || { messages: [], generating: false, outcome: null };
      if (turns && limit > 0) {
        const offset = query.has('offset')
          ? Math.min(Number(query.get('offset')), turns.length)
          : Math.max(0, turns.length - limit);
        const page = turns.slice(offset, offset + limit);
        history = {
          ...history,
          messages: page.flatMap(turn => turn.messages),
          session: { events: page.flatMap(turn => turn.events) },
          page: { offset },
        };
      }
      const body = JSON.stringify(history.session ? history : { ...history, ...this.nativeHistory(session, history) });
      const etag = '"' + createHash('sha256').update(body).digest('hex') + '"';
      if (this.pauseHistory) await this.pauseHistory;
      const cacheHeaders = { ...headers, ETag: etag, 'Cache-Control': 'no-store' };
      // WebKit routing rejects all 3xx, including 304. Send the full history
      // there; Chromium retains conditional-response coverage.
      if (this.page.context().browser()?.browserType().name() !== 'webkit'
          && (await request.headerValue('If-None-Match')) === etag) {
        return route.fulfill({ status: 304, headers: cacheHeaders });
      }
      return route.fulfill({ headers: cacheHeaders, contentType: 'application/json', body });
    }
    throw new Error('Messages are read-only; use the native commands endpoint');
  }

  async promptCommand(route, json, headers, session, body) {
    this.postCount++;
    const text = typeof body.content === 'string' ? body.content : body.content.filter(part => part.type === 'text').map(part => part.text).join('');
    if (!this.titles.get(session) && text.trim()) this.titles.set(session, text.trim().split('\n')[0].trim());
    const task = `fixture-task-${++this.taskCount}`;
    const data = this.manualTasks ? [['task_started', {}]] : this.streamEvents || [
      ['task_started', {}],
      ['tool_call', { id: `calc-${task}`, name: 'mbtx', arguments: '{"source":"println(2)"}' }],
      ['tool_result', { tool_call_id: `calc-${task}`, tool_name: 'mbtx', content: '2', is_error: false }],
      ['assistant_message', { content: '您好 🌙 — calculation complete.' }],
      ['task_finished', { status: 'completed', result: { output: { answer: '您好 🌙 — calculation complete.' } } }],
    ];
    const previous = this.histories.get(session)?.messages || [];
    const messages = [...previous, { task_id: task, kind: 'user', data: { content: body.content }, created_at: 1000 }];
    this.histories.set(session, { messages, generating: true, outcome: null });
    await json({ accepted: true }, 202);
    await this.publishTaskStream(session, task, data);
    this.completedPromptStreams++;
  }

  // Fixtures retain their compact message builders; the wire response is the
  // native document used by the Local projector, including non-message records.
  nativeHistory(session, history) {
    const items = [];
    const messages = history.messages.map(record => {
      if (record.kind === 'user') {
        const mapped = { ...record, engine_sequence: items.length + 1 };
        items.push({ kind: record.kind, payload: record.data });
        return mapped;
      }
      const payload = record.data;
      if (['tool_result', 'runtime_notice', 'summary'].includes(record.kind)) items.push({ kind: record.kind, payload });
      if (record.kind === 'assistant_message') {
        items.push({ kind: 'assistant', payload });
      }
      if (record.kind === 'tool_call') {
        const call = payload.function ? { id: payload.id, name: payload.function.name, arguments: payload.function.arguments } : payload;
        items.push({ kind: 'assistant', payload: { content: '', tool_calls: [call] } });
      }
      if (record.kind === 'task_finished') {
        const result = payload.result || {};
        const status = result.status || payload.status;
        const kinds = { completed: 'finished', aborted: 'aborted', interrupted: 'interrupted', context_yield: 'context_yield', max_steps_exhausted: 'max_steps_exhausted' };
        items.push({ kind: 'terminal', payload: { kind: kinds[status] || 'failed', message: result.output?.answer || result.reason || '' } });
      }
      return record;
    });
    items.push(...(this.nativeNotices.get(session) || []));
    return { messages, session: { events: items.map((item, index) => ({ sequence: index + 1, ts: 1000 + index, item })) } };
  }

  controlState(session) {
    return this.controlSnapshots.get(session) || {
      session_id: session, task_id: null, seq: 0,
      data: { active_task_id: null, status: 'idle', paused: false, queue: [], steers: [], compacting: false, compact_queued: false },
    };
  }

  sseFrame(kind, value) {
    return `event: ${kind}\ndata: ${JSON.stringify(value)}\n\n`;
  }

  async disconnectSession(session, { error = false } = {}) {
    await this.page.evaluate(({ session, error }) => {
      for (const controller of window.cloudSessionStreams.get(session) || []) {
        if (error) controller.error(new Error('Fixture session stream disconnected'));
        else controller.close();
      }
      window.cloudSessionStreams.delete(session);
    }, { session, error });
  }

  async publishControl(session, change = {}, { kind = 'queue_changed' } = {}) {
    const old = this.controlState(session);
    const snapshot = { ...old, seq: old.seq + 1, kind, data: { ...old.data, ...change } };
    this.controlSnapshots.set(session, snapshot);
    await this.page.evaluate(({ session, frame }) => window.cloudSessionEvent(session, frame), { session, frame: this.sseFrame(kind, snapshot) });
    return snapshot;
  }

  async emitSessionEvent(session, kind, data, { task, seq, silent = false } = {}) {
    const old = this.controlState(session);
    if (task === undefined) task = old.task_id;
    const event = { session_id: session, task_id: task, seq: seq ?? old.seq + 1, kind, data };
    let queueAdvanced = false;
    if (kind === 'task_started') {
      const queued = old.data.queue.find(item => item.id === data.submission_id);
      if (queued) {
        queueAdvanced = true;
        const history = this.histories.get(session) || { messages: [] };
        this.histories.set(session, { ...history, generating: true, messages: [...history.messages, { task_id: task, kind: 'user', data: { content: queued.content }, created_at: 1010 }] });
      }
      this.generating.add(session);
      this.controlSnapshots.set(session, { session_id: session, task_id: task, seq: event.seq,
        data: { ...old.data, active_task_id: task, status: 'running', paused: false, queue: old.data.queue.filter(item => item.id !== data.submission_id), steers: [] } });
    } else if (task === old.task_id && event.seq > old.seq) {
      const state = { ...old.data };
      if (kind === 'task_finished') {
        this.generating.delete(session);
        state.active_task_id = null;
        state.status = 'idle';
        state.paused = old.data.paused || data.status !== 'completed' || old.data.status === 'stopping';
      }
      if (kind === 'steer_applied' || kind === 'steer_dropped') {
        state.steers = state.steers.filter(item => item.submission_id !== data.submission_id);
        state.steers.push({ submission_id: data.submission_id, status: kind === 'steer_applied' ? 'applied' : 'dropped' });
      }
      this.controlSnapshots.set(session, { ...old, seq: event.seq, data: state });
    }
    if (kind === 'goal_updated') {
      const notices = this.nativeNotices.get(session) || [];
      notices.push({ kind: 'runtime_notice', payload: { content: data.goal === null ? '[goal cleared]' : `[goal]\n${data.goal}` } });
      this.nativeNotices.set(session, notices);
    }
    if (kind === 'compaction_started') {
      const snapshot = this.controlState(session);
      this.controlSnapshots.set(session, { ...snapshot, data: { ...snapshot.data, compact_queued: false, compacting: true } });
    }
    if (['compaction_finished', 'compaction_failed'].includes(kind)) {
      const snapshot = this.controlState(session);
      this.controlSnapshots.set(session, { ...snapshot, data: { ...snapshot.data, compacting: false } });
    }
    const history = this.histories.get(session) || { messages: [], generating: false };
    const transient = ['jobs_snapshot', 'job_stop_result', 'prediction_result', 'session_title_updated', 'task_started', 'assistant_delta', 'reasoning_delta', 'reasoning_message', 'stream_retry', 'step', 'agent_finished', 'usage', 'compaction_started', 'compaction_finished', 'compaction_failed', 'auto_compaction_failed', 'auto_compaction_started', 'auto_compaction_finished', 'steer_applied', 'steer_dropped', 'goal_updated', 'goal_blocked', 'goal_unblocked', 'command_error', 'session_error', 'engine_failed'];
    if (!transient.includes(kind)) {
      this.histories.set(session, { ...history,
        messages: [...history.messages, { task_id: task, kind, data, created_at: 1000 + event.seq }],
        generating: kind !== 'task_finished', outcome: kind === 'task_finished' ? data : history.outcome });
    }
    if (event.seq > this.controlState(session).seq) {
      this.controlSnapshots.set(session, { ...this.controlState(session), seq: event.seq });
    }
    if (!silent && !['user', 'tool_call'].includes(kind)) {
      const lifecycle = ['task_started', 'task_finished', 'engine_failed'].includes(kind);
      const frame = lifecycle ? event : { ...event, kind: 'engine_event', data: { ...data, event: kind === 'step' ? 'agent_step' : kind } };
      await this.page.evaluate(({ session, frame }) => window.cloudSessionEvent(session, frame), { session, frame: this.sseFrame(frame.kind, frame) });
      if (queueAdvanced) await this.publishControl(session);
    }
    return event;
  }

  async publishTaskStream(session, task, events) {
    for (let index = 0; index < events.length; index++) {
      const [kind, data] = events[index];
      await this.emitSessionEvent(session, kind, data, { task });
      if (this.eventPauses?.get(index)) await this.eventPauses.get(index);
    }
  }

  async finishTask(session = sessionA, status = 'completed') {
    const snapshot = this.controlState(session);
    const task = snapshot.task_id;
    await this.publishControl(session, {
      active_task_id: null, status: 'idle',
      paused: status !== 'completed' || snapshot.data.status === 'stopping',
    });
    const result = { version: 1, request_id: task, session, status: status === 'completed' ? 'ok' : 'aborted', reason: status === 'completed' ? undefined : 'interrupted', usage: {}, steps: 1 };
    const data = { status, result };
    await this.emitSessionEvent(session, 'task_finished', data);
  }

  async goto() {
    await this.page.goto(`${authOrigin}/console/index.html?device=device-a`);
    const dismiss = this.page.getByRole('button', { name: 'Not now', exact: true });
    const hasCookie = (await this.page.context().cookies(authOrigin)).some(cookie => cookie.name === 'session');
    if (!this.device.hostSettings.providers.deepseek.has_api_key && (this.desktop || this.accountSignedIn || hasCookie)) {
      await expect(dismiss).toBeVisible();
      await dismiss.click();
    } else {
      await expect(dismiss).toHaveCount(0);
    }
    await this.page.locator('#session-tray-env-trigger').click();
    await this.page.locator('.session-tray-popover').getByRole('button', { name: /^Cloud/ }).click();
    if (this.cached && !this.archived.has(sessionA)) await this.row(sessionA).waitFor();
  }

  row(id) {
    return this.page.locator(`[id="conversation:cloud.live:${this.userId}:${id}::open"], [id="conversation:cloud.archived:${this.userId}:${id}::open"]`);
  }

  rowContainer(id) {
    return this.page.locator('.conversation-row').filter({ has: this.row(id) });
  }

  async open(id = sessionA) {
    await this.row(id).click();
    // Wait on the mounted transcript session rather than sidebar or localized
    // title text so every Cloud spec stays independent of copy and locale.
    await this.page.locator(`#transcript[data-transcript-session=${JSON.stringify(id)}]`).waitFor();
    await this.page.locator('#task').waitFor();
  }

  async create() {
    if (!new URL(this.page.url()).pathname.startsWith('/cloud')) {
      const envTrigger = this.page.locator('#session-tray-env-trigger');
      if (await envTrigger.count() === 0) {
        await this.page.locator('aside').getByRole('button', { name: 'New', exact: true }).click();
      }
      await envTrigger.click();
      await this.page.locator('.session-tray-popover').getByRole('button', { name: /^Cloud/ }).click();
    } else {
      await this.page.locator('aside').getByRole('button', { name: 'New', exact: true }).click();
    }
    const existing = new Set([...this.sessionIds, sessionA, sessionB, sessionC, importedSession]);
    await expect.poll(async () => {
      const id = await this.page.locator('#transcript').getAttribute('data-transcript-session');
      return !id || !existing.has(id);
    }).toBe(true);
    await expect(this.page.locator('#task')).toBeEnabled();
  }

}
