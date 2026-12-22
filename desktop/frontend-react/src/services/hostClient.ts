import type {
  AccountUser,
  BackgroundJob,
  ChangedFile,
  ComposerConfig,
  ConversationDetail,
  Device,
  DiffHunk,
  EngineSettings,
  FileNode,
  GitCommit,
  GitHubItem,
  Project,
  ScheduledTask,
  SearchMatch,
  SessionSummary,
  SkillItem,
  WorkflowRun,
  WorkspaceSettings,
} from '../types/domain';

/**
 * HostClient abstracts the backend transport (native Proton IPC, local loopback
 * WebSocket, or authenticated relay WebSocket + Cloud REST API).
 * UI components never deal with JSON-RPC framing or transport reconnects.
 */
export interface HostClient {
  // Auth & Devices
  getAccount(): Promise<AccountUser | null>;
  signIn(): Promise<AccountUser>;
  signOut(): Promise<void>;
  listDevices(): Promise<Device[]>;

  // Projects & Workspace Settings
  listProjects(): Promise<Project[]>;
  addProject(path: string): Promise<Project>;
  detachProject(path: string): Promise<void>;
  browseDirectory(dirPath: string): Promise<{ current: string; entries: string[] }>;
  createDirectory(parentPath: string, name: string): Promise<string>;
  getWorkspaceSettings(workspacePath: string): Promise<WorkspaceSettings>;
  updateWorkspaceSettings(patch: Partial<WorkspaceSettings> & { workspace: string }): Promise<WorkspaceSettings>;

  // Sessions & Transcripts
  listSessions(): Promise<SessionSummary[]>;
  getConversation(sessionId: string): Promise<ConversationDetail>;
  createAndSend(prompt: string, config: ComposerConfig, attachments: File[]): Promise<SessionSummary>;
  sendMessage(sessionId: string, prompt: string, config: ComposerConfig, attachments: File[]): Promise<void>;
  editMessage(sessionId: string, messageId: string, newContent: string): Promise<void>;
  cancelTurn(sessionId: string): Promise<void>;
  setStandingGoal(sessionId: string, goal: string | null): Promise<void>;
  pinSession(sessionId: string, pinned: boolean): Promise<void>;
  renameSession(sessionId: string, title: string): Promise<void>;
  archiveSession(sessionId: string, archived: boolean): Promise<void>;
  deleteSession(sessionId: string): Promise<void>;
  importConversationFromJson(workspacePath: string, jsonText: string): Promise<SessionSummary>;
  importConversationFromLink(workspacePath: string, shareUrl: string): Promise<SessionSummary>;
  exportConversation(sessionId: string, mode: 'download_html' | 'share_link'): Promise<{ url?: string; html?: string }>;

  // Workspace Files, Changes, Git Graph, Search
  listFiles(workspacePath: string): Promise<FileNode[]>;
  listFlatFiles(workspacePath: string): Promise<string[]>;
  searchSymbols(workspacePath: string, query: string): Promise<Array<{ name: string; path: string; line: number }>>;
  readFile(workspacePath: string, filePath: string): Promise<string>;
  listChangedFiles(workspacePath: string, commitSha?: string): Promise<ChangedFile[]>;
  getFileDiff(workspacePath: string, filePath: string, commitSha?: string): Promise<DiffHunk[]>;
  listGitGraph(workspacePath: string): Promise<{ branch: string; commits: GitCommit[] }>;
  searchWorkspace(
    workspacePath: string,
    opts: {
      mode: 'text' | 'code';
      query: string;
      caseSensitive: boolean;
      wholeWord: boolean;
      regex: boolean;
      includeGlob: string;
      excludeGlob: string;
    },
  ): Promise<SearchMatch[]>;

  // GitHub, Workflows, Jobs
  listGitHubItems(workspacePath: string): Promise<GitHubItem[]>;
  listWorkflows(sessionId: string): Promise<WorkflowRun[]>;
  listJobs(sessionId: string): Promise<BackgroundJob[]>;

  // Engine Settings, Skills, Schedules
  getEngineSettings(): Promise<EngineSettings>;
  saveEngineSettings(patch: Partial<EngineSettings> & { apiKey?: string }): Promise<EngineSettings>;
  testProviderConnection(provider: string, apiKey: string): Promise<{ ok: boolean; message: string }>;
  listSkills(deviceId: string): Promise<SkillItem[]>;
  installSkill(deviceId: string, skillId: string): Promise<SkillItem>;
  setSkillEnabled(deviceId: string, skillId: string, enabled: boolean): Promise<SkillItem>;
  listSchedules(deviceId: string): Promise<ScheduledTask[]>;
  saveSchedule(task: Omit<ScheduledTask, 'id'>, runNow: boolean): Promise<ScheduledTask>;
}

/**
 * Lightweight in-memory HostClient mirroring the observed local desktop session
 * so the React model is self-contained and immediately runnable.
 */
export function createDemoHostClient(): HostClient {
  let account: AccountUser | null = null;
  let projects: Project[] = [
    {
      path: '/workspace',
      name: 'workspace',
      deviceId: 'host',
      deviceName: 'Local MacBook Pro',
      connected: true,
      branch: 'codex/browser-fixture',
    },
  ];
  let sessions: SessionSummary[] = [
    {
      id: 'session-1',
      title: 'Rabbita browser fixture',
      projectPath: '/workspace',
      pinned: false,
      archived: false,
      updatedAtMs: Date.now(),
      status: 'ready',
    },
  ];
  const conversations = new Map<string, ConversationDetail>([
    [
      'session-1',
      {
        sessionId: 'session-1',
        standingGoal: 'Ship Rabbita 0.15 browser tests',
        status: 'ready',
        entries: [
          {
            kind: 'user',
            id: 'msg-1',
            content: 'Check the workspace changes and run the browser tests.',
            createdAtMs: Date.now() - 60_000,
          },
          {
            kind: 'assistant',
            id: 'msg-2',
            markdown: '### Browser result\nAll fixture checks passed on `src/main.mbt` and `src/lib.mbt`.',
            toolCalls: [
              { id: 'tc-1', name: 'plan', summary: 'plan 1/3', status: 'done', details: '1. Inspect git status\n2. Run browser tests\n3. Report summary' },
              { id: 'tc-2', name: 'mbtx', summary: 'mbtx', status: 'done', details: 'moon test --target js -> ok' },
            ],
            createdAtMs: Date.now() - 30_000,
          },
          {
            kind: 'system_event',
            id: 'evt-1',
            text: 'Goal set: Ship Rabbita 0.15 browser tests',
            createdAtMs: Date.now() - 10_000,
          },
        ],
      },
    ],
  ]);

  let engineSettings: EngineSettings = {
    revision: 1,
    provider: 'deepseek',
    providers: {
      deepseek: { hasApiKey: true },
      moonbit365: { hasApiKey: false },
      openai_oauth: { hasApiKey: false },
      glm: { hasApiKey: false },
      openrouter: { hasApiKey: false },
      custom: { hasApiKey: false },
    },
    promptSource: 'builtin_moonbit_guide',
    customPrompt: '',
    maxSteps: 1000,
    followupBehavior: 'steer',
  };

  const workspaceSettingsMap = new Map<string, WorkspaceSettings>([
    [
      '/workspace',
      {
        workspace: '/workspace',
        worktreeMode: false,
        checkoutSubmodules: false,
        submoduleCheckoutTimeoutSeconds: 30,
      },
    ],
  ]);

  let skills: SkillItem[] = [
    {
      id: 'moonbit',
      name: 'MoonBit',
      description: 'Authoritative MoonBit guidance',
      installed: true,
      enabled: true,
      builtin: false,
      skillMarkdown: '# MoonBit Skill\nUse block-style `///|` separators.',
    },
    {
      id: 'rabbita',
      name: 'rabbita',
      packageRef: 'moonbit-community/rabbita@0.15.4',
      description: 'Elm-architecture UI framework for MoonBit',
      installed: false,
      enabled: false,
      builtin: false,
      skillMarkdown: '# Rabbita\nModel-Update-View architecture in MoonBit.',
      metadata: { Version: '0.15.4', License: 'Apache-2.0' },
    },
  ];

  let schedules: ScheduledTask[] = [];

  return {
    async getAccount() {
      return account;
    },
    async signIn() {
      account = { userId: 'demo-user', login: 'demo-user' };
      return account;
    },
    async signOut() {
      account = null;
    },
    async listDevices() {
      return [
        { id: 'host', name: 'Local MacBook Pro', hostname: 'macbook.local', online: true },
        { id: 'office', name: 'Office Desktop', hostname: 'office.local', online: false },
      ];
    },

    async listProjects() {
      return [...projects];
    },
    async addProject(projectPath) {
      const name = projectPath.split('/').filter(Boolean).pop() || projectPath;
      const proj: Project = {
        path: projectPath,
        name,
        deviceId: 'host',
        deviceName: 'Local MacBook Pro',
        connected: true,
      };
      projects = [...projects.filter((p) => p.path !== projectPath), proj];
      return proj;
    },
    async detachProject(projectPath) {
      projects = projects.filter((p) => p.path !== projectPath);
    },
    async browseDirectory(dirPath) {
      return { current: dirPath || '/Users/test', entries: ['workspace', 'docs', 'projects'] };
    },
    async createDirectory(parentPath, name) {
      return `${parentPath.replace(/\/$/, '')}/${name}`;
    },
    async getWorkspaceSettings(workspacePath) {
      return (
        workspaceSettingsMap.get(workspacePath) ?? {
          workspace: workspacePath,
          worktreeMode: false,
          checkoutSubmodules: false,
          submoduleCheckoutTimeoutSeconds: 30,
        }
      );
    },
    async updateWorkspaceSettings(patch) {
      const prev = await this.getWorkspaceSettings(patch.workspace);
      const next = { ...prev, ...patch };
      workspaceSettingsMap.set(patch.workspace, next);
      return next;
    },

    async listSessions() {
      return [...sessions];
    },
    async getConversation(sessionId) {
      return (
        conversations.get(sessionId) ?? {
          sessionId,
          entries: [],
          standingGoal: null,
          status: 'ready',
        }
      );
    },
    async createAndSend(prompt, config) {
      const id = `session-${Date.now()}`;
      const summary: SessionSummary = {
        id,
        title: prompt.slice(0, 48) || 'New conversation',
        projectPath: config.projectPath ?? undefined,
        pinned: false,
        archived: false,
        updatedAtMs: Date.now(),
        status: 'ready',
      };
      sessions = [summary, ...sessions];
      conversations.set(id, {
        sessionId: id,
        standingGoal: null,
        status: 'ready',
        entries: [
          { kind: 'user', id: `u-${Date.now()}`, content: prompt, createdAtMs: Date.now() },
        ],
      });
      return summary;
    },
    async sendMessage(sessionId, prompt) {
      const conv = await this.getConversation(sessionId);
      conv.entries = [
        ...conv.entries,
        { kind: 'user', id: `u-${Date.now()}`, content: prompt, createdAtMs: Date.now() },
      ];
      conversations.set(sessionId, conv);
    },
    async editMessage(sessionId, messageId, newContent) {
      const conv = await this.getConversation(sessionId);
      conv.entries = conv.entries.map((e) =>
        e.kind === 'user' && e.id === messageId ? { ...e, content: newContent } : e,
      );
      conversations.set(sessionId, conv);
    },
    async cancelTurn() {},
    async setStandingGoal(sessionId, goal) {
      const conv = await this.getConversation(sessionId);
      conv.standingGoal = goal;
      conversations.set(sessionId, conv);
    },
    async pinSession(sessionId, pinned) {
      sessions = sessions.map((s) => (s.id === sessionId ? { ...s, pinned } : s));
    },
    async renameSession(sessionId, title) {
      sessions = sessions.map((s) => (s.id === sessionId ? { ...s, title } : s));
    },
    async archiveSession(sessionId, archived) {
      sessions = sessions.map((s) => (s.id === sessionId ? { ...s, archived } : s));
    },
    async deleteSession(sessionId) {
      sessions = sessions.filter((s) => s.id !== sessionId);
      conversations.delete(sessionId);
    },
    async importConversationFromJson(workspacePath) {
      const id = `imported-${Date.now()}`;
      const summary: SessionSummary = {
        id,
        title: 'Imported conversation',
        projectPath: workspacePath,
        pinned: false,
        archived: false,
        updatedAtMs: Date.now(),
        status: 'ready',
      };
      sessions = [summary, ...sessions];
      return summary;
    },
    async importConversationFromLink(workspacePath, shareUrl) {
      return this.importConversationFromJson(workspacePath, shareUrl);
    },
    async exportConversation(_sessionId, mode) {
      return mode === 'share_link'
        ? { url: 'https://moonbit365.com/share/demo' }
        : { html: '<html><body>Exported conversation</body></html>' };
    },

    async listFiles() {
      return [
        {
          path: 'src',
          name: 'src',
          isDir: true,
          children: [
            { path: 'src/main.mbt', name: 'main.mbt', isDir: false },
            { path: 'src/lib.mbt', name: 'lib.mbt', isDir: false },
          ],
        },
        { path: 'README.md', name: 'README.md', isDir: false },
      ];
    },
    async listFlatFiles() {
      return ['src/main.mbt', 'src/lib.mbt', 'README.md'];
    },
    async searchSymbols(_workspacePath, query) {
      const all = [
        { name: 'main', path: 'src/main.mbt', line: 1 },
        { name: 'answer', path: 'src/lib.mbt', line: 1 },
      ];
      return all.filter((s) => s.name.toLowerCase().includes(query.toLowerCase()));
    },
    async readFile(_workspacePath, filePath) {
      if (filePath === 'src/main.mbt') return 'fn main {\n  println("working tree")\n}\n';
      if (filePath === 'src/lib.mbt') return 'pub fn answer() -> Int {\n  43\n}\n';
      return '# Workspace\n';
    },
    async listChangedFiles() {
      return [
        { path: 'src/main.mbt', indexStatus: ' ', worktreeStatus: 'M', kind: 'modified' },
        { path: 'src/lib.mbt', indexStatus: 'M', worktreeStatus: ' ', kind: 'modified' },
      ];
    },
    async getFileDiff(_workspacePath, filePath) {
      return [
        {
          id: `${filePath}#hunk-1`,
          symbolHeader: filePath === 'src/main.mbt' ? 'fn main { L1-3 → L1-3' : 'pub fn answer() L1-3 → L1-3',
          originalText: 'fn main {\n  println("baseline")\n}',
          modifiedText: 'fn main {\n  println("working tree")\n}',
        },
      ];
    },
    async listGitGraph() {
      return {
        branch: 'codex/browser-fixture',
        commits: [
          {
            sha: 'cccccccccccccccccccccccccccccccccccccccc',
            shortSha: 'ccccccc',
            subject: 'Update working tree output',
            refs: ['codex/browser-fixture'],
            changedPaths: ['src/main.mbt'],
          },
          {
            sha: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
            shortSha: 'aaaaaaa',
            subject: 'Initial fixture baseline',
            refs: ['origin/main'],
            changedPaths: ['src/main.mbt', 'src/lib.mbt'],
          },
        ],
      };
    },
    async searchWorkspace() {
      return [];
    },
    async listGitHubItems() {
      return [];
    },
    async listWorkflows() {
      return [];
    },
    async listJobs() {
      return [];
    },
    async getEngineSettings() {
      return engineSettings;
    },
    async saveEngineSettings(patch) {
      engineSettings = { ...engineSettings, ...patch, revision: engineSettings.revision + 1 };
      return engineSettings;
    },
    async testProviderConnection() {
      return { ok: true, message: 'Connection succeeded' };
    },
    async listSkills() {
      return [...skills];
    },
    async installSkill(_deviceId, skillId) {
      skills = skills.map((s) => (s.id === skillId ? { ...s, installed: true, enabled: true } : s));
      return skills.find((s) => s.id === skillId)!;
    },
    async setSkillEnabled(_deviceId, skillId, enabled) {
      skills = skills.map((s) => (s.id === skillId ? { ...s, enabled } : s));
      return skills.find((s) => s.id === skillId)!;
    },
    async listSchedules() {
      return [...schedules];
    },
    async saveSchedule(task) {
      const created: ScheduledTask = { ...task, id: `sched-${Date.now()}` };
      schedules = [created, ...schedules];
      return created;
    },
  };
}
