// Core domain types modeled strictly from the observed MoonBit 365 Desktop/Cloud UI.

// --- Auth & Host Connection ---

export interface AccountUser {
  userId: string;
  login: string;
  avatarUrl?: string;
}

export interface Device {
  id: string;
  name: string;
  hostname?: string;
  online: boolean;
}

export type ConnectionStatus =
  | 'connected'
  | 'connecting'
  | 'disconnected'
  | 'protocol_mismatch';

// --- Routing ---

export type AppRoute =
  | { kind: 'cloud' }
  | { kind: 'device_new_chat'; deviceId: string }
  | { kind: 'device_session'; deviceId: string; sessionId: string }
  | { kind: 'not_found'; path: string };

// --- Browser-Profile Preferences (localStorage) ---

export type LanguageCode = 'system' | 'en' | 'zh-CN' | 'zh-TW' | 'ja' | 'es';
export type ThemeMode = 'system' | 'light' | 'dark';
export type NotificationPosition = 'bottom-right' | 'bottom-left' | 'top-right' | 'top-left';
export type SidebarLayout = 'overview' | 'focus';
export type FileTreePlacement = 'right' | 'bottom';
export type ConversationViewMode = 'minimal' | 'detail';

export interface UserPreferences {
  language: LanguageCode;
  theme: ThemeMode;
  fontSize: number; // 12..22, default 15
  notificationPosition: NotificationPosition;
  sidebarLayout: SidebarLayout;
  fileTreePlacement: FileTreePlacement;
  conversationView: ConversationViewMode;
}

// --- Host / Engine Settings ---

export type FollowupBehavior = 'steer' | 'queue';
export type PromptSource = 'builtin_moonbit_guide' | 'custom' | 'none';

export interface ProviderConfig {
  id: string;
  label: string;
  hasApiKey: boolean;
}

export interface EngineSettings {
  revision: number;
  provider: string;
  providers: Record<string, { hasApiKey: boolean }>;
  promptSource: PromptSource;
  customPrompt: string;
  maxSteps: number;
  followupBehavior: FollowupBehavior;
  balanceText?: string;
}

// --- Projects & Workspace Settings ---

export type WorkspaceMode = 'local' | 'worktree';

export interface Project {
  path: string;
  name: string;
  deviceId: string;
  deviceName: string;
  connected: boolean;
  branch?: string;
}

export interface WorkspaceSettings {
  workspace: string;
  worktreeMode: boolean;
  checkoutSubmodules: boolean;
  submoduleCheckoutTimeoutSeconds: 5 | 10 | 30 | 60;
}

// --- Conversations & Transcript ---

export type ApprovalMode = 'request_approval' | 'auto_review' | 'always_approve';
export type ReasoningEffort = 'off' | 'high' | 'max';

export interface SessionSummary {
  id: string;
  title: string;
  projectPath?: string; // undefined => standalone conversation
  pinned: boolean;
  archived: boolean;
  updatedAtMs: number;
  status: 'ready' | 'running' | 'error';
}

export interface ToolCallItem {
  id: string;
  name: string;
  summary: string; // e.g. "plan 1/3", "mbtx"
  status: 'running' | 'done' | 'error';
  details: string;
}

export type TranscriptEntry =
  | {
      kind: 'user';
      id: string;
      content: string;
      createdAtMs: number;
    }
  | {
      kind: 'assistant';
      id: string;
      markdown: string;
      toolCalls: ToolCallItem[];
      streaming?: boolean;
      createdAtMs: number;
    }
  | {
      kind: 'system_event';
      id: string;
      text: string; // e.g. "Goal set: Ship Rabbita 0.15 browser tests"
      createdAtMs: number;
    };

export interface ComposerConfig {
  environment: 'local' | 'cloud';
  projectPath: string | null;
  workspaceMode: WorkspaceMode;
  approvalMode: ApprovalMode;
  model: string;
  reasoningEffort: ReasoningEffort;
}

export interface ConversationDetail {
  sessionId: string;
  entries: TranscriptEntry[];
  standingGoal: string | null;
  status: 'ready' | 'running' | 'error';
}

// --- Right Dock, Explorer, Diff Review, GitHub, Workflows, Jobs ---

export type DockTabKind = 'search' | 'files' | 'review' | 'github' | 'workflows' | 'jobs';
export type ExplorerViewKind = 'files' | 'changes' | 'search';
export type DiffMode = 'file' | 'line' | 'token' | 'tree';
export type DiffLayout = 'split' | 'unified';

export interface DockTab {
  id: string;
  kind: DockTabKind;
  title: string;
  filePath?: string;
}

export interface FileNode {
  path: string;
  name: string;
  isDir: boolean;
  children?: FileNode[];
}

export interface ChangedFile {
  path: string;
  indexStatus: string;
  worktreeStatus: string;
  kind: 'modified' | 'added' | 'deleted' | 'renamed';
}

export interface GitCommit {
  sha: string;
  shortSha: string;
  subject: string;
  refs: string[]; // e.g. ["codex/browser-fixture", "origin/main"]
  changedPaths: string[];
}

export interface DiffHunk {
  id: string;
  symbolHeader?: string; // e.g. "fn main { L1-3 → L1-3"
  originalText: string;
  modifiedText: string;
}

export interface SearchMatch {
  path: string;
  line: number;
  preview: string;
}

export interface GitHubItem {
  number: number;
  title: string;
  author: string;
  state: 'open' | 'closed' | 'merged';
  kind: 'pr' | 'issue';
  createdByMe?: boolean;
}

export interface WorkflowRun {
  id: string;
  role: string;
  status: 'running' | 'done' | 'failed';
  summary: string;
}

export interface BackgroundJob {
  id: string;
  command: string;
  status: 'running' | 'exited' | 'failed';
  hostLabel: string;
  logOutput: string;
}

// --- Terminal ---

export interface TerminalTab {
  id: string;
  title: string;
  workspacePath: string;
}

// --- Skills & Scheduled Tasks ---

export interface SkillItem {
  id: string;
  name: string;
  packageRef?: string; // e.g. "moonbit-community/rabbita@0.15.4"
  description: string;
  installed: boolean;
  enabled: boolean;
  builtin: boolean;
  skillMarkdown?: string;
  metadata?: Record<string, string>;
}

export interface ScheduledTask {
  id: string;
  name: string;
  deviceId: string;
  workingDirectory: string | 'auto';
  taskPrompt: string;
  cadenceKind: 'every' | 'once';
  intervalMinutes: number;
  timeoutMinutes: number;
  model: string;
  enabled: boolean;
}

// --- Modals ---

export type SettingsTab = 'general' | 'appearance' | 'engine' | 'data';

export type ActiveModal =
  | null
  | { kind: 'settings'; tab?: SettingsTab }
  | { kind: 'shortcuts' }
  | { kind: 'add_project' }
  | { kind: 'workspace_settings'; workspacePath: string }
  | { kind: 'import_conversation'; workspacePath: string }
  | { kind: 'export_conversation'; sessionId: string }
  | { kind: 'skills' }
  | { kind: 'scheduled' }
  | { kind: 'quick_open_files' }
  | { kind: 'quick_open_symbols' }
  | { kind: 'download_apps' };
