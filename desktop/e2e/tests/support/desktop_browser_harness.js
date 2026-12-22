import { posix } from 'node:path';
import { readFileSync } from 'node:fs';
import { extname, resolve, sep } from 'node:path';
import { installNativeBridge } from './native_bridge.js';

const officeFixtureCache = new Map();
const officeFixture = name => {
  let cached = officeFixtureCache.get(name);
  if (cached === undefined) {
    cached = readFileSync(new URL(`../../fixtures/office/${name}`, import.meta.url)).toString('base64');
    officeFixtureCache.set(name, cached);
  }
  return cached;
};

const defaultOfficeFiles = () => ({
  'docs/report.pdf': {
    data_base64: officeFixture('two-pages.pdf'),
    media_type: 'application/pdf',
    sig: 'office:pdf',
  },
  'docs/encrypted.pdf': {
    data_base64: officeFixture('encrypted.pdf'),
    media_type: 'application/pdf',
    sig: 'office:encrypted-pdf',
  },
  'docs/report.docx': {
    data_base64: officeFixture('single-paragraph.docx'),
    media_type: 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    sig: 'office:report',
  },
  'docs/book1.xlsx': {
    data_base64: officeFixture('book1.xlsx'),
    media_type: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    sig: 'office:book1',
  },
});

const defaultOfficePaths = new Set([
  'docs/report.pdf',
  'docs/encrypted.pdf',
  'docs/report.docx',
  'docs/book1.xlsx',
]);

export class DesktopBrowserHarness {
  constructor(page) {
    this.page = page;
    this.ticketStatus = 200;
    // `HostProtocolRevision` in desktop/protocol; another value is an
    // incompatible host build.
    this.hostProtocol = 32;
    this.pauseTicket = null;
    this.ticketRequests = [];
    this.issuedTickets = new Map();
    this.socketTickets = [];
    this.socketURLs = [];
    this.socket = null;
    this.requests = [];
    this.pageErrors = [];
    // Error and delay controls let tests exercise the product's real pending,
    // failed, and retry states without replacing its Rabbita update logic.
    this.rpcErrors = new Map();
    this.rpcHandlers = new Map();
    this.rpcMatchers = [];
    this.connectionAvailable = true;
    this.rpcDelays = new Map();
    this.systemDark = false;
    this._officeFiles = null;
    this._nativeBridge = null;
    // The `JobView`s `jobs.list` answers for session-1, newest first; other
    // sessions have none. Specs that read output use BackgroundJobsHarness.
    this.jobs = [];
    // What `git.branch` and `git.pull_request` answer for a conversation's
    // checkout: by default it is not a repository.
    this.gitBranch = {};
    this.gitPullRequest = {};
    // The pull requests and branches attached to each session, as
    // `session.artifacts_list` reads them and `session.artifacts_remove`
    // edits them.
    this.sessionArtifacts = {};
    // What `github.pull_request_summary` answers for each pull request address: by
    // default GitHub has nothing to say about it.
    this.githubPullRequestSummaries = {};
    this.textSearchMatches = [];
    this.semanticSearchMatches = [];
    this.textSearchMatchCount = undefined;
    this.directoryEntries = {};
    this.workspaces = ['/workspace'];
    this.chatRoot = '/Users/test/Library/Application Support/SeekMoon/workspaces';
    // Per-workspace settings the Workspace Settings page reads and patches,
    // mirroring the host's `.openseek/settings.json` store. Keyed by
    // workspace path so a second project can never inherit another's
    // snapshot or overwrite its identity.
    this.workspaceSettings = {
      '/workspace': {
        workspace: '/workspace',
        worktree_mode: false,
        checkout_submodules: false,
        submodule_checkout_timeout_seconds: 30,
      },
    };
    // Requests mutate the same fixture snapshots a real Desktop host would
    // return on the next list/read. That lets browser tests verify complete
    // UI -> RPC -> refreshed-DOM flows instead of stopping at button clicks.
    this.liveSessions = [
      {
        id: 'session-1',
        title: 'Rabbita browser fixture',
        updated_at_ms: 1,
      },
    ];
    this.archivedSessions = [];
    // Optional handler `(params) => SessionSearchReply` for `session.search`.
    this.sessionSearchHandler = null;
    // The worktree checkout a live chat runs in, as `session.delete_check`
    // reports it (`{worktree, dirty_paths, dirty_path_count}`); null for a
    // chat without one. `session.delete` stops unless the request names that
    // worktree and, for a dirty one, carries `force`.
    this.sessionCheckout = null;
    this.hostSettings = {
      revision: 1,
      provider: 'deepseek',
      providers: {
        deepseek: { has_api_key: true },
        moonbit365: { has_api_key: false },
        openai_oauth: { has_api_key: false },
        glm: { has_api_key: false },
        openrouter: { has_api_key: false },
        custom: { has_api_key: false },
      },
      followup_behavior: 'steer',
      prompt_source: 'builtin_moonbit_guide',
      custom_prompt: '',
    };
    this.openAIOAuthStatus = {
      signed_in: false,
      login_in_progress: false,
      loopback_listening: false,
      models: [],
    };
    this.openAIOAuthModelsAfterLogin = [
      {
        slug: 'gpt-6.2-sol',
        display_name: 'GPT-6.2-Sol',
        description: 'Flagship coding model',
        context_window: 500000,
        default_reasoning_level: 'high',
        supported_reasoning_levels: ['low', 'medium', 'high', 'xhigh'],
        supports_images: true,
      },
      {
        slug: 'gpt-6.1-terra',
        display_name: 'GPT-6.1-Terra',
        description: 'Fast coding model',
        context_window: 350000,
        supported_reasoning_levels: ['low', 'medium', 'high'],
        supports_images: false,
      },
    ];
    this.openAIOAuthModelsAfterRefresh = null;
    this.builtinSkillErrors = [];
    this.installedSkills = [
      {
        id: 'moonbit',
        name: 'MoonBit',
        description: 'Authoritative MoonBit guidance',
        source: '',
        enabled: true,
        builtin: false,
      },
    ];
    // Review and Git Graph share these immutable commit identities. Keeping
    // the file snapshots beside the graph data makes every fixture response
    // describe one coherent repository instead of isolated RPC examples.
    this.gitBaseline = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
    this.gitParent = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
    this.gitHead = 'cccccccccccccccccccccccccccccccccccccccc';
    this.gitMerge = 'dddddddddddddddddddddddddddddddddddddddd';
    // Tests may replace this inventory together with workingFiles and the
    // baseline snapshot to exercise repository states that the default Review
    // flow does not contain. The RPC still returns ordinary product data.
    this.gitChanges = [
      {
        path: 'src/main.mbt',
        index_status: ' ',
        worktree_status: 'M',
        kind: 'modified',
      },
      {
        path: 'src/lib.mbt',
        index_status: 'M',
        worktree_status: ' ',
        kind: 'modified',
      },
    ];
    this.workingFiles = {
      'src/main.mbt': [
        'fn main {',
        '  println("working tree")',
        '}',
        '',
      ].join('\n'),
      'src/lib.mbt': [
        'pub fn answer() -> Int {',
        '  43',
        '}',
        '',
      ].join('\n'),
    };
    this.searchFiles = ['src/main.mbt', 'README.md'];
    // `moon.package_graph` returns the command's JSON verbatim. The default
    // UML filter keeps branching nodes, so the fixture has one package with
    // two source dependencies and exercises the real renderer path.
    this.packageGraphSource = JSON.stringify({
      version: 2,
      status: 'success',
      error: null,
      root: [0],
      nodes: [
        {
          module: 'example/app',
          version: '0.1.0',
          source: { kind: 'local', path: '/workspace/app' },
          rel: 'main',
        },
        {
          module: 'example/lib',
          version: '0.1.0',
          source: { kind: 'local', path: '/workspace/lib' },
          rel: 'core',
        },
        {
          module: 'example/lib',
          version: '0.1.0',
          source: { kind: 'local', path: '/workspace/lib' },
          rel: 'util',
        },
      ],
      edges: [
        { from: 0, to: 1, alias: 'core', kinds: ['source'] },
        { from: 0, to: 2, alias: 'util', kinds: ['source'] },
      ],
      logs: [],
    });
    this.gitFilesByRevision = {
      [this.gitBaseline]: {
        'src/main.mbt': [
          'fn main {',
          '  println("baseline")',
          '}',
          '',
        ].join('\n'),
        'src/lib.mbt': [
          'pub fn answer() -> Int {',
          '  41',
          '}',
          '',
        ].join('\n'),
      },
      [this.gitParent]: {
        'src/main.mbt': [
          'fn main {',
          '  println("history parent")',
          '}',
          '',
        ].join('\n'),
        'src/lib.mbt': [
          'pub fn answer() -> Int {',
          '  42',
          '}',
          '',
        ].join('\n'),
      },
      [this.gitHead]: {
        'src/main.mbt': [
          'fn main {',
          '  println("history commit")',
          '}',
          '',
        ].join('\n'),
        'src/lib.mbt': [
          'pub fn answer() -> Int {',
          '  43',
          '}',
          '',
        ].join('\n'),
      },
      [this.gitMerge]: {
        'src/main.mbt': [
          'fn main {',
          '  println("history merge")',
          '}',
          '',
        ].join('\n'),
        'src/lib.mbt': [
          'pub fn answer() -> Int {',
          '  42',
          '}',
          '',
        ].join('\n'),
      },
    };
    this.sessionEvents = [
      {
        sequence: 1,
        item: {
          kind: 'user',
          payload: {
            content: 'Show the browser fixture at https://example.test/docs but keep `https://inside.example.test` inert.',
          },
        },
      },
      {
        sequence: 2,
        item: {
          kind: 'assistant',
          payload: {
            content: '# Browser result\n\nRendered **successfully** with `Rabbita 0.15`.',
          },
        },
      },
      {
        sequence: 3,
        item: {
          kind: 'assistant',
          payload: {
            content: '',
            tool_calls: [
              {
                id: 'plan-1',
                name: 'plan',
                arguments: JSON.stringify({
                  steps: [
                    { title: 'Inspect DOM', status: 'completed' },
                    { title: 'Run Playwright', status: 'in_progress' },
                    { title: 'Review layout', status: 'pending' },
                  ],
                }),
              },
            ],
          },
        },
      },
      {
        sequence: 4,
        item: {
          kind: 'tool_result',
          payload: {
            tool_call_id: 'plan-1',
            tool_name: 'plan',
            content: 'Plan updated.',
            is_error: false,
            brief: 'plan 1/3',
          },
        },
      },
      {
        sequence: 5,
        item: {
          kind: 'runtime_notice',
          payload: { content: '[goal]\nShip Rabbita 0.15 browser tests' },
        },
      },
      {
        sequence: 6,
        item: {
          kind: 'assistant',
          payload: {
            content: '',
            tool_calls: [
              {
                id: 'mbtx-1',
                name: 'mbtx',
                arguments: JSON.stringify({ source: 'fn main { println(42) }' }),
              },
            ],
          },
        },
      },
      {
        sequence: 7,
        item: {
          kind: 'tool_result',
          payload: {
            tool_call_id: 'mbtx-1',
            tool_name: 'mbtx',
            content: '42',
            is_error: false,
            brief: 'completed',
          },
        },
      },
      {
        sequence: 8,
        item: {
          kind: 'assistant',
          payload: {
            content: '',
            tool_calls: [
              {
                id: 'shell-1',
                name: 'shell',
                arguments: JSON.stringify({
                  cmd: 'moon test',
                  options: { cwd: '/workspace', targets: ['js', 'native'] },
                }),
              },
            ],
          },
        },
      },
      {
        sequence: 9,
        item: {
          kind: 'tool_result',
          payload: {
            tool_call_id: 'shell-1',
            tool_name: 'shell',
            content: 'all targets passed',
            is_error: false,
            brief: 'tests passed',
          },
        },
      },
      {
        sequence: 10,
        item: {
          kind: 'assistant',
          payload: {
            content: '',
            tool_calls: [
              {
                id: 'read-1',
                name: 'mbtx',
                arguments: JSON.stringify({ filename: '@builtin/read.mbtx', args: ['src/main.mbt:9:11'] }),
              },
            ],
          },
        },
      },
      {
        sequence: 11,
        item: {
          kind: 'tool_result',
          payload: {
            tool_call_id: 'read-1',
            tool_name: 'mbtx',
            content: [
              '=== "src/main.mbt" ===',
              ' 9 |fn main {',
              '10 |  println("hi")',
              '11 |}',
              '<system>start_line=9 shown_lines=3 total_lines=20 truncated=false</system>',
            ].join('\n'),
            is_error: false,
            brief: 'mbtx (exit=0)',
          },
        },
      },
      {
        sequence: 12,
        item: {
          kind: 'assistant',
          payload: {
            content: '',
            tool_calls: [
              {
                id: 'review-1',
                name: 'review',
                arguments: JSON.stringify({ focus: 'find the API' }),
              },
            ],
          },
        },
      },
      {
        sequence: 13,
        item: {
          kind: 'tool_result',
          payload: {
            tool_call_id: 'review-1',
            tool_name: 'review',
            content: 'Answer: use the browser fixture.',
            is_error: false,
            brief: 'review sr-2 (2 finding(s), 7 step(s))',
          },
        },
      },
      {
        sequence: 14,
        item: {
          kind: 'assistant',
          payload: {
            content: '',
            tool_calls: [
              {
                id: 'mbtx-build',
                name: 'mbtx',
                arguments: JSON.stringify({ source: 'fn main { compile_error }' }),
              },
              {
                id: 'mbtx-run',
                name: 'mbtx',
                arguments: JSON.stringify({ source: 'fn main { abort("runtime") }' }),
              },
              {
                id: 'mbtx-js',
                name: 'mbtx',
                arguments: JSON.stringify({
                  source: 'fn main { abort("single shot") }',
                  target: 'js',
                }),
              },
            ],
          },
        },
      },
      {
        sequence: 15,
        item: {
          kind: 'tool_result',
          payload: {
            tool_call_id: 'mbtx-build',
            tool_name: 'mbtx',
            content: 'type mismatch',
            is_error: true,
            brief: 'mbtx build',
          },
        },
      },
      {
        sequence: 16,
        item: {
          kind: 'tool_result',
          payload: {
            tool_call_id: 'mbtx-run',
            tool_name: 'mbtx',
            content: 'runtime trap',
            is_error: true,
            brief: 'mbtx run',
          },
        },
      },
      {
        sequence: 17,
        item: {
          kind: 'tool_result',
          payload: {
            tool_call_id: 'mbtx-js',
            tool_name: 'mbtx',
            content: 'single-shot diagnostic',
            is_error: true,
          },
        },
      },
    ];
  }

  sessionGroups(sessions) {
    const withPullRequests = sessions.map(session => {
      if (Array.isArray(session.pull_requests)) return session;
      const pullRequests = (this.sessionArtifacts[session.id] ?? [])
        .filter(item => item.type === 'pull_request' && item.url)
        .map(item => item.url);
      return pullRequests.length > 0
        ? { ...session, pull_requests: pullRequests }
        : session;
    });
    return {
      groups: [
        {
          workspace: '/workspace',
          name: 'Fixture',
          session_root: '/workspace/.openseek',
          sessions: withPullRequests,
          error: '',
        },
      ],
    };
  }

  async install({ offlineAssets = process.env.OPENSEEK_DESKTOP_OFFLINE_ASSETS } = {}) {
    this.page.on('pageerror', error => this.pageErrors.push(error.message));
    if (offlineAssets) {
      const root = resolve(offlineAssets);
      const types = { '.js': 'text/javascript', '.mjs': 'text/javascript', '.css': 'text/css', '.html': 'text/html', '.json': 'application/json', '.svg': 'image/svg+xml', '.png': 'image/png', '.woff2': 'font/woff2', '.wasm': 'application/wasm' };
      await this.page.route('http://127.0.0.1:5175/**', async route => {
        const pathname = decodeURIComponent(new URL(route.request().url()).pathname);
        const file = resolve(root, '.' + (pathname === '/' ? '/index.html' : pathname));
        if (!file.startsWith(root + sep)) return route.fulfill({ status: 404, body: '' });
        try { await route.fulfill({ contentType: types[extname(file)] || 'application/octet-stream', body: readFileSync(file) }); }
        catch { await route.fulfill({ status: 404, body: '' }); }
      });
    }
    // Match openseek-api: every page route (`/device/:device/*page`, `/cloud`
    // and `/cloud/*page`) serves the one current document.
    await this.page.route(url => url.pathname.startsWith('/device/') || url.pathname === '/cloud' ||
      url.pathname.startsWith('/cloud/'), async route => {
      if (!route.request().isNavigationRequest()) return route.continue();
      if (offlineAssets) return route.fulfill({ contentType: 'text/html', body: readFileSync(resolve(offlineAssets, 'index.html')) });
      const url = new URL('/index.html', route.request().url());
      const response = await route.fetch({ url: url.href });
      await route.fulfill({ response });
    });


    await this.page.route('https://cloud.moonbit365.com/**', route => route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify({ sessions: [] }) }));
    await this.page.route('**/v2/devices/*/connect-ticket', async route => {
      const request = { url: route.request().url(), headers: await route.request().allHeaders() };
      this.ticketRequests.push(request);
      if (this.pauseTicket) await this.pauseTicket;
      const ticket = `wst_fixture-${this.ticketRequests.length}`;
      if (this.ticketStatus === 200) this.issuedTickets.set(ticket, request);
      await route.fulfill({ status: this.ticketStatus, contentType: 'application/json', body: JSON.stringify({ ticket, expires_in: 60 }) });
    });
    await this.page.route('**/v2/auth/session', route => route.fulfill({ contentType: 'application/json', body: JSON.stringify({ token: 'ts_fixture-account', user: { user_id: '123', login: 'octocat', avatar_url: '' } }) }));
    await this.page.route('**/v2/auth/me', route => route.fulfill({
      contentType: 'application/json',
      body: JSON.stringify({ user_id: '123', login: 'octocat', avatar_url: '' }),
    }));
    await this.page.route('**/v2/devices', route => route.fulfill({
      contentType: 'application/json',
      body: JSON.stringify({
        devices: [
          {
            id: 'device-a',
            name: 'Test Mac',
            hostname: 'test.local',
            online: true,
          },
        ],
      }),
    }));

    // The product browser bundle normally talks to a selected Desktop host.
    // This route replaces only that transport and leaves Rabbita, the views,
    // browser layout, DOM events, and focus behavior running unchanged.
    await this.page.routeWebSocket('**/v2/devices/device-a/ws?*', socket => {
      const ticket = new URL(socket.url()).searchParams.get('ticket');
      if (!this.issuedTickets.has(ticket)) throw new Error('WebSocket requires a freshly issued account ticket');
      this.issuedTickets.delete(ticket);
      this.socketTickets.push(ticket);
      this.socketURLs.push(socket.url());
      if (!this.connectionAvailable) {
        socket.close({ code: 1001, reason: 'fixture offline' });
        return;
      }
      this.socket = socket;
      socket.onMessage(async message => {
        const request = JSON.parse(message.toString());
        this.requests.push(request);
        if (request.id === undefined) {
          return;
        }
        const errorMessage = this.rpcErrors.get(request.method);
        let response;
        if (errorMessage !== undefined) {
          response = {
            jsonrpc: '2.0',
            id: request.id,
            error: { code: -32000, message: errorMessage },
          };
        } else {
          try {
            response = {
              jsonrpc: '2.0',
              id: request.id,
              result: await this.dispatchRpc(request),
            };
          } catch (error) {
            response = {
              jsonrpc: '2.0',
              id: request.id,
              error: { code: -32000, message: error?.message || String(error) },
            };
          }
        }
        const delay = this.rpcDelays.get(request.method) || 0;
        if (delay > 0) {
          setTimeout(() => socket.send(JSON.stringify(response)), delay);
        } else {
          socket.send(JSON.stringify(response));
        }
      });
      socket.send(JSON.stringify({
        jsonrpc: '2.0',
        method: 'agent.connected',
        // The handshake: this host's `HostProtocolRevision`.
        params: this.connectedParams ?? { protocol: this.hostProtocol },
      }));
    });
  }

  // Small real packages keep the browser fixture on the same binary path as
  // Desktop's `fs.read_file` host reply. Lazily instantiate per harness so
  // specs that do not touch Office files avoid disk reads and base64 encoding.
  get officeFiles() {
    if (this._officeFiles === null) {
      this._officeFiles = defaultOfficeFiles();
    }
    return this._officeFiles;
  }

  set officeFiles(value) {
    this._officeFiles = value;
  }

  onRpc(matcher, handler) {
    if (typeof matcher === 'string') {
      const stack = this.rpcHandlers.get(matcher) || [];
      stack.push(handler);
      this.rpcHandlers.set(matcher, stack);
      return () => {
        const index = stack.lastIndexOf(handler);
        if (index >= 0) stack.splice(index, 1);
      };
    }
    const entry = {
      test: matcher instanceof RegExp ? method => matcher.test(method) : matcher,
      handler,
    };
    this.rpcMatchers.push(entry);
    return () => {
      const index = this.rpcMatchers.lastIndexOf(entry);
      if (index >= 0) this.rpcMatchers.splice(index, 1);
    };
  }

  mockRpc(handlers) {
    const cleanups = Object.entries(handlers).map(([method, handler]) =>
      this.onRpc(method, typeof handler === 'function' ? handler : () => handler),
    );
    return () => {
      for (const cleanup of cleanups) cleanup();
    };
  }

  async installNative({ onRequest, onNotification } = {}) {
    this._nativeBridge = await installNativeBridge(this.page, {
      hostProtocol: this.hostProtocol,
      onNotification,
      onRequest: async request => {
        this.requests.push(request);
        if (onRequest) {
          return onRequest(request, () => this.dispatchRpc(request));
        }
        return this.dispatchRpc(request);
      },
    });
    return this._nativeBridge;
  }

  async emitNative(name, payload) {
    if (this._nativeBridge) {
      return this._nativeBridge.emit(name, payload);
    }
    return this.page.evaluate(
      ([eventName, eventPayload]) => window.desktopEvent(eventName, eventPayload),
      [name, payload],
    );
  }

  dispatchRpc(request) {
    const methodStack = this.rpcHandlers.get(request.method) || [];
    const dispatchMethod = index => {
      if (index >= 0) {
        return methodStack[index](request, () => dispatchMethod(index - 1));
      }
      return this.replyFor(request);
    };
    const dispatchMatcher = index => {
      if (index >= 0) {
        const { test, handler } = this.rpcMatchers[index];
        if (test(request.method, request)) {
          return handler(request, () => dispatchMatcher(index - 1));
        }
        return dispatchMatcher(index - 1);
      }
      return dispatchMethod(methodStack.length - 1);
    };
    return dispatchMatcher(this.rpcMatchers.length - 1);
  }

  replyFor(request) {
    switch (request.method) {
      case 'app.system_appearance':
        return { dark: this.systemDark };
      case 'host.open_path':
      case 'host.open_path_preview':
        // File-open flows now ask the host to choose a surface before reading
        // content. The shared fixtures open text files in the editor.
        return {
          opened: false,
          editor_target: { path: posix.resolve(request.params.cwd, request.params.path) },
        };
      case 'session.list':
        return this.sessionGroups(this.liveSessions);
      case 'session.list_archived':
        return this.sessionGroups(this.archivedSessions);
      case 'session.search':
        if (this.sessionSearchHandler) {
          return this.sessionSearchHandler(request.params || {});
        }
        return {
          hits: [],
          errors: [],
          has_more: false,
          generation: request.params?.generation ?? 0,
          cancelled: false,
        };
      case 'session.cancel_search':
        return {};
      case 'session.load':
      case 'session.load_archived':
        return {
          session: {
            version: 1,
            id: 'session-1',
            events: this.sessionEvents,
          },
          prediction: null,
          watermark: this.sessionEvents.at(-1)?.sequence || 0,
        };
      case 'user_questions.list':
        return { generation: 0, requests: [] };
      case 'agent.runs':
        return { runs: [], settled: [], approvals: [], approval_generation: 0 };
      case 'workspace.list':
        return { workspaces: [...this.workspaces], chat_root: this.chatRoot };
      case 'workspace.add': {
        const path = request.params?.path;
        if (path && !this.workspaces.includes(path)) {
          this.workspaces.push(path);
        }
        return { workspaces: [...this.workspaces] };
      }
      case 'workspace.reorder': {
        const requested = Array.isArray(request.params?.paths)
          ? request.params.paths
          : [];
        const reordered = [];
        for (const path of requested) {
          if (this.workspaces.includes(path) && !reordered.includes(path)) {
            reordered.push(path);
          }
        }
        for (const path of this.workspaces) {
          if (!reordered.includes(path)) {
            reordered.push(path);
          }
        }
        this.workspaces = reordered;
        this.notify('workspace.changed', {
          workspaces: [...this.workspaces],
          chat_root: this.chatRoot,
        });
        return { workspaces: [...this.workspaces] };
      }
      case 'jobs.list': {
        const jobs = request.params.scope.session === 'session-1' ? this.jobs : [];
        const { offset } = request.params;
        return {
          jobs: jobs.slice(offset, offset + 100),
          next_offset: offset + 100 < jobs.length ? offset + 100 : null,
          errors: [],
          selected: null,
        };
      }
      case 'app.info':
        return { version: '0.0.0-fixture' };
      case 'app.set_titlebar_style':
        return { custom_overlay: false };
      case 'settings.get':
        return this.hostSettings;
      case 'settings.set': {
        const patch = request.params || {};
        if (patch.expected_revision != null && patch.expected_revision !== this.hostSettings.revision) {
          throw new Error('Settings changed elsewhere. Review the latest settings and try again.');
        }
        for (const key of ['provider', 'followup_behavior', 'prompt_source', 'custom_prompt', 'models']) {
          if (patch[key] != null) this.hostSettings[key] = patch[key];
        }
        for (const [name, edit] of Object.entries(patch.providers || {})) {
          const provider = this.hostSettings.providers[name] ??= { has_api_key: false };
          if (edit.api_url != null) {
            const value = edit.api_url.trim();
            if (value) provider.api_url = value;
            else delete provider.api_url;
          }
          if (edit.api_key != null) provider.has_api_key = edit.api_key.trim().length > 0;
        }
        this.hostSettings.revision += 1;
        return this.hostSettings;
      }
      case 'settings.balance':
        return { status: 'unsupported' };
      case 'openai_auth.status':
        return { ...this.openAIOAuthStatus };
      case 'openai_auth.login_start':
        this.openAIOAuthStatus = {
          signed_in: false,
          login_in_progress: true,
          authorize_url: 'https://auth.openai.com/oauth/authorize?client_id=app_EMoamEEZ73f0CkXaXp7hrann&state=fixture-state',
          loopback_listening: true,
          models: [],
        };
        if (this.socket) this.notify('openai_auth.changed', this.openAIOAuthStatus);
        return { ...this.openAIOAuthStatus };
      case 'openai_auth.login_submit_callback': {
        const input = (request.params?.input || '').trim();
        if (!input || input.includes('bad-state')) {
          throw new Error('OAuth state mismatch');
        }
        this.openAIOAuthStatus = {
          signed_in: true,
          account_id: 'acct-e2e-1',
          email: 'dev@example.com',
          plan_type: 'pro',
          login_in_progress: false,
          loopback_listening: false,
          models: [...this.openAIOAuthModelsAfterLogin],
        };
        this.hostSettings.providers.openai_oauth = { has_api_key: true };
        this.hostSettings.revision += 1;
        if (this.socket) {
          this.notify('openai_auth.changed', this.openAIOAuthStatus);
          this.notify('settings.changed', this.hostSettings);
        }
        return { ...this.openAIOAuthStatus };
      }
      case 'openai_auth.login_cancel':
        this.openAIOAuthStatus = {
          signed_in: false,
          login_in_progress: false,
          loopback_listening: false,
          models: [],
        };
        if (this.socket) this.notify('openai_auth.changed', this.openAIOAuthStatus);
        return { ...this.openAIOAuthStatus };
      case 'openai_auth.logout':
        this.openAIOAuthStatus = {
          signed_in: false,
          login_in_progress: false,
          loopback_listening: false,
          models: [],
        };
        this.hostSettings.providers.openai_oauth = { has_api_key: false };
        this.hostSettings.revision += 1;
        if (this.socket) {
          this.notify('openai_auth.changed', this.openAIOAuthStatus);
          this.notify('settings.changed', this.hostSettings);
        }
        return { ...this.openAIOAuthStatus };
      case 'openai_auth.models_refresh':
        if (this.openAIOAuthModelsAfterRefresh) {
          this.openAIOAuthStatus = {
            ...this.openAIOAuthStatus,
            models: [...this.openAIOAuthModelsAfterRefresh],
            models_error: null,
          };
        }
        if (this.socket) this.notify('openai_auth.changed', this.openAIOAuthStatus);
        return { ...this.openAIOAuthStatus };
      case 'skills.installed':
        return { skills: this.installedSkills, builtin_errors: this.builtinSkillErrors };
      case 'skills.catalog':
        return {
          skills: [
            {
              name: 'rabbita',
              module_name: 'moonbit-community/rabbita',
              version: '0.15.4',
              description: 'Elm-style browser UI',
              author: 'MoonBit',
              repository: 'https://github.com/moonbit-community/rabbita',
            },
          ],
        };
      case 'skills.content':
        return {
          kind: 'content',
          content: '---\nname: rabbita\n---\n\n# Rabbita\n\nBrowser UI guidance.',
          absolute: '/fixture/rabbita/SKILL.md',
          sig: 'catalog-fixture',
        };
      case 'skills.installed_content':
        return {
          kind: 'content',
          content: '# MoonBit\n\nAuthoritative MoonBit guidance.',
          absolute: '/fixture/moonbit/SKILL.md',
          sig: 'installed-fixture',
        };
      case 'skills.install': {
        const installed = {
          id: 'rabbita',
          name: 'Rabbita',
          description: 'Elm-style browser UI',
          source: 'moonbit-community/rabbita@0.15.4',
          registry: { module_name: 'moonbit-community/rabbita' },
          enabled: true,
          builtin: false,
        };
        if (!this.installedSkills.some(skill => skill.id === installed.id)) {
          this.installedSkills.push(installed);
        }
        return { installed };
      }
      case 'skills.uninstall':
        this.installedSkills = this.installedSkills.filter(
          skill => skill.id !== request.params?.id,
        );
        return { removed: true };
      case 'skills.set_enabled': {
        const skill = this.installedSkills.find(skill => skill.id === request.params.id);
        if (!skill) return { error: 'Skill is no longer installed' };
        skill.enabled = request.params.enabled;
        return { ok: true };
      }
      case 'agent.command':
        return {accepted: true};
      case 'agent.start':
        return { run_id: 'run-e2e', status: 'accepted', exit_code: 0 };
      case 'agent.queue':
        return { accepted: true };
      case 'agent.steer':
        return { steered: true, run_id: request.params?.run_id };
      case 'terminal.open':
        // One id per session, in open order, so a spec can address the PTY
        // it expects (`terminal-1` is the first one this page opened).
        return { id: `terminal-${this.requests.filter(r => r.method === 'terminal.open').length}` };
      case 'agent.cancel':
        return { run_id: request.params?.run_id || 'run-e2e' };
      case 'session.rename': {
        // Like the host: store the title, then announce the change.
        const renamed = this.liveSessions.find(
          session => session.id === request.params?.session,
        );
        if (renamed) {
          renamed.title = request.params.title;
        }
        this.notify('session.changed', {
          change: 'renamed',
          session: request.params?.session,
          workspace: request.params?.workspace,
        });
        return {};
      }
      case 'session.archive': {
        const index = this.liveSessions.findIndex(
          session => session.id === request.params?.session,
        );
        if (index >= 0) {
          this.archivedSessions.push(...this.liveSessions.splice(index, 1));
        }
        return this.sessionGroups(this.archivedSessions);
      }
      case 'session.unarchive': {
        const index = this.archivedSessions.findIndex(
          session => session.id === request.params?.session,
        );
        if (index >= 0) {
          const [restored] = this.archivedSessions.splice(index, 1);
          this.liveSessions.push(restored);
          // Like the host, announce the move once the record is live again,
          // naming the store this fixture lists it under. A desktop-bridge
          // fixture has no socket; its test delivers host events itself.
          if (this.socket) this.notify('session.changed', {
            change: 'unarchived',
            session: restored.id,
            workspace: this.sessionGroups([restored]).groups
              .find(group => group.sessions.length > 0)?.workspace,
          });
        }
        return this.sessionGroups(this.archivedSessions);
      }
      case 'session.delete_archived':
        this.archivedSessions = this.archivedSessions.filter(
          session => session.id !== request.params?.session,
        );
        if (this.socket) this.notify('session.changed', {
          change: 'deleted',
          session: request.params?.session,
          workspace: request.params?.workspace,
        });
        return this.sessionGroups(this.archivedSessions);
      case 'session.delete_check':
        return this.sessionCheckout ? { checkout: this.sessionCheckout } : {};
      case 'session.delete': {
        // Like the host: a checkout the request did not name, or changes it
        // did not agree to discard, stop it; a committed delete replies with
        // no list and announces the removed identity.
        const checkout = this.sessionCheckout;
        if (checkout && (
          request.params?.worktree !== checkout.worktree ||
          (checkout.dirty_path_count > 0 && !request.params?.force)
        )) {
          return { kind: 'unconfirmed', checkout };
        }
        this.liveSessions = this.liveSessions.filter(
          session => session.id !== request.params?.session,
        );
        this.notify('session.changed', {
          change: 'deleted',
          session: request.params?.session,
          workspace: request.params?.workspace,
        });
        return { kind: 'deleted' };
      }
      case 'worktree.list':
        return { worktrees: [] };
      case 'workspace.settings_get':
        return { ...this.workspaceSettingsFor(request.params?.workspace) };
      case 'workspace.settings_set': {
        const patch = request.params || {};
        const snapshot = this.workspaceSettingsFor(patch.workspace);
        for (const key of [
          'worktree_mode',
          'checkout_submodules',
          'submodule_checkout_timeout_seconds',
        ]) {
          if (patch[key] !== undefined) {
            snapshot[key] = patch[key];
          }
        }
        this.workspaceSettings[patch.workspace] = snapshot;
        return { ...snapshot };
      }
      case 'git.branch':
        return this.gitBranch;
      case 'git.pull_request':
        return this.gitPullRequest;
      case 'github.pull_request_summary': {
        const pullRequest = this.githubPullRequestSummaries[request.params?.url];
        return pullRequest ? { pull_request: pullRequest } : {};
      }
      case 'github.pull_request_summaries': {
        const pullRequests = {};
        for (const url of request.params?.urls ?? []) {
          const pullRequest = this.githubPullRequestSummaries[url];
          if (pullRequest) pullRequests[url] = pullRequest;
        }
        return { pull_requests: pullRequests };
      }
      case 'session.artifacts_list':
        return { artifacts: [...(this.sessionArtifacts[request.params?.session] ?? [])] };
      case 'session.artifacts_remove': {
        const { session, artifact } = request.params ?? {};
        const remaining = (this.sessionArtifacts[session] ?? []).filter(item =>
          item.type !== artifact?.type || item.url !== artifact?.url);
        this.sessionArtifacts[session] = remaining;
        return { artifacts: [...remaining] };
      }
      case 'github.checkout_status':
        return { branch: 'codex/browser-fixture', has_open_pull_request: false };
      case 'git.changes':
        return {
          repository: true,
          head: this.gitHead,
          baseline: this.gitBaseline,
          changes: this.gitChanges,
        };
      case 'git.history':
        return {
          repository: true,
          snapshot: {
            head: this.gitHead,
            branch: 'codex/browser-fixture',
            refs: [
              {
                name: 'codex/browser-fixture',
                revision: this.gitHead,
                kind: 'current',
              },
              {
                name: 'origin/main',
                revision: this.gitParent,
                kind: 'base',
              },
            ],
            tips: [this.gitHead, this.gitParent],
          },
          commits: [
            {
              id: this.gitHead,
              parent_ids: [this.gitMerge],
              subject: 'Cover Desktop Git flows',
              author: 'OpenSeek fixture',
              authored_at: '2026-09-01T09:30:00+08:00',
            },
            {
              id: this.gitMerge,
              parent_ids: [this.gitParent, this.gitBaseline],
              subject: 'Merge fixture lanes',
              author: 'OpenSeek fixture',
              authored_at: '2026-09-01T08:00:00+08:00',
            },
            {
              id: this.gitParent,
              parent_ids: [this.gitBaseline],
              subject: 'Add Review surface',
              author: 'OpenSeek fixture',
              authored_at: '2026-08-31T18:00:00+08:00',
            },
            {
              id: this.gitBaseline,
              parent_ids: [],
              subject: 'Initialize browser fixture',
              author: 'OpenSeek fixture',
              authored_at: '2026-08-30T10:00:00+08:00',
            },
          ],
          has_more: false,
        };
      case 'git.commit_changes':
        return {
          commit: request.params?.commit,
          parent: request.params?.commit === this.gitHead
            ? this.gitMerge
            : request.params?.commit === this.gitMerge
              ? this.gitParent
              : this.gitBaseline,
          changes: request.params?.commit === this.gitHead
            ? [
                {
                  path: 'src/main.mbt',
                  status: 'modified',
                  kind: 'file',
                },
                {
                  path: 'src/lib.mbt',
                  status: 'modified',
                  kind: 'file',
                },
              ]
            : [
                {
                  path: 'src/lib.mbt',
                  status: 'modified',
                  kind: 'file',
                },
              ],
        };
      case 'git.original_file':
        return this.gitOriginalFile(request.params || {});
      case 'moon.package_graph':
        return { kind: 'source', source: this.packageGraphSource };
      case 'fs.read_directory':
        return { entries: this.directoryEntries[request.params?.path] || [] };
      case 'fs.read_file':
        return this.readWorkingFile(request.params || {});
      case 'fs.stat_files':
        return {
          stats: (request.params?.paths || []).map(p => {
            const prefix = '/workspace/';
            const rel = p.startsWith(prefix) ? p.slice(prefix.length) : p;
            if (this.officeFiles[rel]) {
              return { path: p, signature: { kind: 'present', sig: this.officeFiles[rel].sig } };
            }
            if (Object.hasOwn(this.workingFiles, rel) || Object.hasOwn(this.workingFiles, p)) {
              return { path: p, signature: { kind: 'present', sig: `working:${rel}` } };
            }
            return { path: p, signature: { kind: 'missing' } };
          }),
        };
      case 'fs.inspect_pdf_text':
        return this.inspectPdfText(request.params || {});
      case 'fs.preview_pdf_text':
        return this.editPdfText(request.params, true);
      case 'fs.edit_pdf_text':
        return this.editPdfText(request.params || {});
      case 'fs.prepare_attachment': {
        const source = request.params.source;
        if (source.kind === 'path' && source.path.startsWith('/workspace/')) {
          return { kind: 'reference', path: source.path.slice('/workspace/'.length) };
        }
        return { kind: 'upload_required', name: source.name || source.path.split('/').at(-1) };
      }
      case 'fs.import_attachment': {
        const source = request.params.source;
        const name = source.name || source.path.split('/').at(-1);
        const id = this.requests.filter(r => r.method === 'fs.import_attachment').length;
        const path = `.openseek/attachments/upload-${id}/${name}`;
        const extension = name.split('.').at(-1).toLowerCase();
        const media_type = {
          pdf: 'application/pdf',
          docx: 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
          xlsx: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
          pptx: 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
          png: 'image/png',
          jpg: 'image/jpeg',
          jpeg: 'image/jpeg',
          webp: 'image/webp',
          gif: 'image/gif',
        }[extension];
        if (media_type) {
          this.officeFiles[path] = { data_base64: source.data_base64, media_type, sig: `upload:${id}` };
        } else {
          const bytes = Buffer.from(source.data_base64, 'base64');
          if (!bytes.includes(0)) {
            try {
              this.workingFiles[path] = new TextDecoder('utf-8', { fatal: true }).decode(bytes);
            } catch {}
          }
        }
        return { path };
      }
      case 'fs.stage_attachments':
        return {};
      case 'fs.browse':
        return {
          path: '/Users/test',
          parent: '/Users',
          entries: ['Projects', 'Workspace'],
        };
      case 'fs.search_files':
        return {
          files: [...this.searchFiles],
          from_cache: false,
          limit_hit: false,
          cancelled: false,
        };
      case 'fs.search_text':
        return {
          root: request.params?.root,
          generation: request.params?.generation,
          matches: this.textSearchMatches,
          match_count: this.textSearchMatchCount ?? this.textSearchMatches.length,
          file_count: new Set(this.textSearchMatches.map(match => match.path)).size,
          limit_hit: false,
          cancelled: false,
        };
      case 'fs.search_semantic':
        return {
          root: request.params?.root,
          generation: request.params?.generation,
          matches: this.semanticSearchMatches,
          match_count: this.semanticSearchMatches.length,
          file_count: new Set(this.semanticSearchMatches.map(match => match.path)).size,
          limit_hit: false,
          cancelled: false,
          partial: false,
        };
      case 'agent.approval':
        return { delivered: true };
      default:
        return {};
    }
  }

  async goto() {
    await this.page.goto('/index.html?device=device-a');
    await this.page.getByRole('main').waitFor();
  }

  // On the narrow layout every navigation closes the sidebar drawer, including
  // the new-chat home settling its project once `workspace.list` answers. Open
  // the drawer after that startup selection so it stays open.
  async showSidebar() {
    await this.page.getByRole('button', { name: /^Choose project/ }).first().waitFor();
    await this.page.getByRole('button', { name: 'Show sidebar', exact: true }).click();
  }

  projectRow(root, channel = 'remote.device-a') {
    // Match project identity, including its host, independently of tooltip text.
    const key = `project:openseek.projects:${channel}:${root}`;
    const trigger = this.page.locator(`[id=${JSON.stringify(key + ':context-trigger')}]`);
    return this.page.locator('.workspace-row').filter({ has: trigger });
  }

  async openSession(sessionId) {
    const fixture = sessionId
      ? this.liveSessions.find(session => session.id === sessionId)
      : this.liveSessions.find(session => session.title === 'Rabbita browser fixture') ?? this.liveSessions[0];
    const id = sessionId ?? fixture?.id ?? 'session-1';
    const title = fixture?.title ?? 'Rabbita browser fixture';
    await this.page.getByText(title, { exact: true }).first().click();
    await this.page.locator(`#transcript[data-transcript-session=${JSON.stringify(id)}]`).waitFor();
  }

  async openQuickOpen() {
    const shortcut = await this.page.evaluate(() =>
      navigator.platform.includes('Mac') ? 'Meta+P' : 'Control+P');
    await this.page.keyboard.press(shortcut);
    await this.page.locator('#quick-open-input').waitFor();
  }

  async openReview({ waitForHistory = true } = {}) {
    // Review has no global shortcut of its own. Open the real right-panel
    // picker through Search, then use the product's Changes tab so the test
    // exercises the same Rabbita messages as a pointer-driven Review launch.
    const shortcut = await this.page.evaluate(() =>
      navigator.platform.includes('Mac') ? 'Meta+Shift+F' : 'Control+Shift+F');
    await this.page.keyboard.press(shortcut);
    const tabs = this.page.getByRole('tablist', { name: 'Explorer views' });
    await tabs.getByRole('tab', { name: /Changes/ }).click();
    if (waitForHistory) {
      await this.page.getByRole('tree', { name: 'Git commit history' }).waitFor();
    }
  }

  readWorkingFile(params) {
    const absolute = params.path;
    const prefix = '/workspace/';
    const path = absolute?.startsWith(prefix) ? absolute.slice(prefix.length) : absolute;
    const office = this._officeFiles !== null || defaultOfficePaths.has(path)
      ? this.officeFiles[path]
      : undefined;
    if (office !== undefined) {
      return {
        kind: 'binary_content',
        data_base64: office.data_base64,
        media_type: office.media_type,
        sig: office.sig,
      };
    }
    const content = this.workingFiles[path];
    if (content === undefined) {
      return { kind: 'binary' };
    }
    return {
      kind: 'content',
      content,
      absolute,
      sig: `working:${path}`,
    };
  }

  defaultPdfLines() {
    return [
      {
        page: 1,
        line_id: 'p1:s0:o3-3:l0',
        min_x: 72,
        min_y: 705.5,
        max_x: 286.52,
        max_y: 728.62,
        baseline_x: 72,
        baseline_y: 710,
        text: 'OpenSeek PDF preview',
        font_size_user: 20,
        font_family: 'Helvetica',
        is_serif: false,
        is_monospace: false,
        is_bold: false,
        is_italic: false,
        text_color: '#000000',
        editable: true,
      },
      {
        page: 1,
        line_id: 'p1:s0:o5-5:l1',
        min_x: 72,
        min_y: 669.5,
        max_x: 291.0,
        max_y: 692.62,
        baseline_x: 72,
        baseline_y: 674,
        text: 'Selectable first page text',
        font_size_user: 20,
        font_family: 'Helvetica',
        is_serif: false,
        is_monospace: false,
        is_bold: false,
        is_italic: false,
        text_color: '#000000',
        editable: true,
      },
      {
        page: 2,
        line_id: 'p2:s0:o3-3:l0',
        min_x: 72,
        min_y: 705.5,
        max_x: 274.34,
        max_y: 728.62,
        baseline_x: 72,
        baseline_y: 710,
        text: 'Second page selection',
        font_size_user: 20,
        font_family: 'Helvetica',
        is_serif: false,
        is_monospace: false,
        is_bold: false,
        is_italic: false,
        text_color: '#000000',
        editable: true,
      },
      {
        page: 2,
        line_id: 'p2:s0:o5-5:l1',
        min_x: 72,
        min_y: 669.5,
        max_x: 447.7,
        max_y: 692.62,
        baseline_x: 72,
        baseline_y: 674,
        text: 'PDF attachments retain source references',
        font_size_user: 20,
        font_family: 'Helvetica',
        is_serif: false,
        is_monospace: false,
        is_bold: false,
        is_italic: false,
        text_color: '#000000',
        editable: true,
      },
    ];
  }

  buildTwoPagePdfBase64(lines, singlePage = false) {
    const esc = text => text.replaceAll('\\', '\\\\').replaceAll('(', '\\(').replaceAll(')', '\\)');
    const p1 = lines.filter(l => l.page === 1);
    const p2 = lines.filter(l => l.page === 2);
    const s1 = Buffer.from(`BT /F1 20 Tf 72 710 Td (${esc(p1[0]?.text ?? '')}) Tj 0 -36 Td (${esc(p1[1]?.text ?? '')}) Tj ET`, 'latin1');
    const s2 = Buffer.from(`BT /F1 20 Tf 72 710 Td (${esc(p2[0]?.text ?? '')}) Tj 0 -36 Td (${esc(p2[1]?.text ?? '')}) Tj ET`, 'latin1');
    const objects = [
      Buffer.from('<< /Type /Catalog /Pages 2 0 R >>'),
      Buffer.from(singlePage ? '<< /Type /Pages /Kids [3 0 R] /Count 1 >>' : '<< /Type /Pages /Kids [3 0 R 5 0 R] /Count 2 >>'),
      Buffer.from('<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 7 0 R >> >> /Contents 4 0 R >>'),
      Buffer.concat([Buffer.from(`<< /Length ${s1.length} >>\nstream\n`), s1, Buffer.from('\nendstream')]),
      Buffer.from('<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 7 0 R >> >> /Contents 6 0 R >>'),
      Buffer.concat([Buffer.from(`<< /Length ${s2.length} >>\nstream\n`), s2, Buffer.from('\nendstream')]),
      Buffer.from('<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>'),
      Buffer.from('<< /Title (OpenSeek PDF integration fixture) /Producer (OpenSeek tests) >>'),
    ];
    const chunks = [Buffer.from('%PDF-1.7\n%\x80\x80\x80\x80\n', 'binary')];
    let length = chunks[0].length;
    const offsets = [0];
    objects.forEach((body, idx) => {
      offsets.push(length);
      const chunk = Buffer.concat([Buffer.from(`${idx + 1} 0 obj\n`), body, Buffer.from('\nendobj\n')]);
      chunks.push(chunk);
      length += chunk.length;
    });
    const xrefOffset = length;
    const xrefLines = [`xref\n0 ${offsets.length}\n0000000000 65535 f \n`];
    for (const off of offsets.slice(1)) {
      xrefLines.push(`${String(off).padStart(10, '0')} 00000 n \n`);
    }
    xrefLines.push(`trailer\n<< /Size ${offsets.length} /Root 1 0 R /Info 8 0 R >>\nstartxref\n${xrefOffset}\n%%EOF\n`);
    chunks.push(Buffer.from(xrefLines.join('')));
    return Buffer.concat(chunks).toString('base64');
  }

  pdfLineWithStops(line) {
    const carets = Array.from({ length: line.text.length + 1 }, (_, i) =>
      [i, line.min_x + (line.max_x - line.min_x) * i / Math.max(1, line.text.length)]);
    return {
      ...line, source: [{ id: line.line_id, text: line.text }],
      trimmed_min_x: line.min_x, trimmed_max_x: line.max_x,
      trimmed_min_y: line.min_y, trimmed_max_y: line.max_y,
      wrap_width_user: line.max_x - line.min_x, line_leading_user: 24, is_multiline_paragraph: false,
      spans: [{ ...line, span_index: 0, line_index: 0, font_weight: 400, carets }],
    };
  }

  inspectPdfText(params) {
    const absolute = params.path || '';
    const prefix = '/workspace/';
    const rel = absolute.startsWith(prefix) ? absolute.slice(prefix.length) : absolute;
    const office = this.officeFiles[rel];
    if (!office) {
      return { kind: 'failed', message: 'PDF file not found' };
    }
    if (rel.endsWith('encrypted.pdf')) {
      return { kind: 'encrypted' };
    }
    if (!office.pdfLines) {
      office.pdfLines = this.defaultPdfLines();
    }
    if (!office.pdfSnapshots) {
      office.pdfSnapshots = new Map([
        [office.data_base64, office.pdfLines.map(line => ({ ...line }))],
      ]);
    }
    return {
      kind: 'lines',
      sig: office.sig,
      lines: office.pdfLines.map(line => this.pdfLineWithStops(line)),
    };
  }

  editPdfText(params, preview = false) {
    const absolute = params.path || '';
    const prefix = '/workspace/';
    const rel = absolute.startsWith(prefix) ? absolute.slice(prefix.length) : absolute;
    const office = this.officeFiles[rel];
    if (!office) {
      return { kind: 'refused', message: 'PDF file not found' };
    }
    if (office.sig !== params.expected_sig) {
      return { kind: 'conflict', current_sig: office.sig };
    }
    if (!office.pdfLines) {
      office.pdfLines = this.defaultPdfLines();
    }
    if (!office.pdfSnapshots) {
      office.pdfSnapshots = new Map([
        [office.data_base64, office.pdfLines.map(line => ({ ...line }))],
      ]);
    }
    let updatedLines;
    let updatedBase64;
    if (!preview && !['replace', 'restore'].includes(params.kind)) throw new Error('Missing PDF write kind');
    if (params.kind === 'restore') {
      const snapLines = office.pdfSnapshots.get(params.restore_data_base64);
      if (!snapLines) {
        return { kind: 'refused', message: 'Unknown PDF snapshot in harness' };
      }
      updatedLines = snapLines.map(line => ({ ...line }));
      updatedBase64 = params.restore_data_base64;
    } else {
      const idx = office.pdfLines.findIndex(l => l.page === params.page && l.line_id === params.source[0].id);
      if (idx < 0) {
        return { kind: 'refused', message: 'Target line not found' };
      }
      if (office.pdfLines[idx].text !== params.source[0].text) {
        return { kind: 'refused', message: 'Text mismatch' };
      }
      const nextText = params.segments.map(s => s.text).join('');
      updatedLines = office.pdfLines.map((line, i) => {
        if (i !== idx) return { ...line };
        const nextMaxX = line.min_x + Math.max(20, nextText.length * 10.5);
        return {
          ...line,
          text: nextText,
          max_x: nextMaxX,
          trimmed_max_x: nextMaxX,
        };
      });
      if (preview) {
        const lines = updatedLines.filter(l => l.page === params.page)
          .map(l => this.pdfLineWithStops({ ...l, page: 1 }));
        return { kind: 'preview', data_base64: this.buildTwoPagePdfBase64(lines, true), lines };
      }
      updatedBase64 = this.buildTwoPagePdfBase64(updatedLines);
      office.pdfSnapshots.set(
        updatedBase64,
        updatedLines.map(line => ({ ...line })),
      );
    }
    const nextEditCount = (office.editCount || 0) + 1;
    office.editCount = nextEditCount;
    office.pdfLines = updatedLines;
    office.sig = `${office.sig}:edit-${nextEditCount}`;
    office.data_base64 = updatedBase64;
    // Simulate real OS filesystem watcher notification triggered by write_atomic
    const watch = this.requests.filter(r => r.method === 'fs.watch').at(-1);
    if (watch?.params?.generation != null) {
      this.notify('fs.changed', {
        root: '/workspace',
        generation: watch.params.generation,
        baseline: false,
        events: [{ kind: 'modify', path: rel }],
      });
    }
    return {
      kind: 'saved',
      data_base64: office.data_base64,
      sig: office.sig,
      lines: updatedLines.map(line => this.pdfLineWithStops(line)),
    };
  }

  gitOriginalFile(params) {
    const revision = params.revision || this.gitBaseline;
    const content = this.gitFilesByRevision[revision]?.[params.path];
    if (content === undefined) {
      return { kind: 'missing' };
    }
    return { kind: 'content', content };
  }

  workspaceSettingsFor(path = '/workspace') {
    return this.workspaceSettings[path] ?? {
      workspace: path,
      worktree_mode: false,
      checkout_submodules: false,
      submodule_checkout_timeout_seconds: 30,
    };
  }

  notify(method, params) {
    this.socket.send(JSON.stringify({ jsonrpc: '2.0', method, params }));
  }
}
