import React, { useEffect, useState } from 'react';
import { useApp } from '../../state/AppContext';
import { useDock } from '../../state/DockContext';
import { usePreferences } from '../../state/PreferencesContext';
import type { BackgroundJob, DockTabKind, GitHubItem, WorkflowRun } from '../../types/domain';
import {
  CloseIcon,
  ExpandIcon,
  FileDiffIcon,
  FolderIcon,
  ListIcon,
  PanelRightIcon,
  PlusIcon,
  SearchIcon,
} from '../ui/Icons';
import { DropdownMenu } from '../ui/Primitives';
import { DiffReviewPane } from './DiffReviewPane';
import { ExplorerSidebar } from './ExplorerSidebar';

const LAUNCHER_ITEMS: Array<{
  kind: DockTabKind;
  label: string;
  description: string;
  icon: React.ReactNode;
}> = [
  { kind: 'search', label: 'Search', description: 'Search text across the workspace', icon: <SearchIcon /> },
  { kind: 'files', label: 'Files', description: 'Open a file from the workspace', icon: <FolderIcon /> },
  { kind: 'review', label: 'Review', description: 'Review changed files and diffs', icon: <FileDiffIcon /> },
  { kind: 'github', label: 'GitHub', description: 'Browse pull requests and issues', icon: <ListIcon /> },
  { kind: 'workflows', label: 'Workflows', description: 'Subagents this conversation delegated to', icon: <ListIcon /> },
  { kind: 'jobs', label: 'Jobs', description: 'Follow background commands and their logs', icon: <ListIcon /> },
];

export function RightDock({
  workspacePath,
  sessionId,
}: {
  workspacePath: string;
  sessionId: string | null;
}) {
  const { rightPanelOpen, setRightPanelOpen, rightPanelExpanded, setRightPanelExpanded } = useApp();
  const {
    tabs,
    activeTabId,
    explorerOpen,
    openTab,
    closeTab,
    closeAllTabs,
    selectTab,
    setActiveExplorerView,
    setExplorerOpen,
  } = useDock();
  const { preferences } = usePreferences();

  if (!rightPanelOpen) return null;

  const activeTab = tabs.find((t) => t.id === activeTabId) ?? null;

  const handleLaunch = (kind: DockTabKind) => {
    if (kind === 'search') {
      setExplorerOpen(true);
      setActiveExplorerView('search');
      return;
    }
    if (kind === 'files') {
      setExplorerOpen(true);
      setActiveExplorerView('files');
      return;
    }
    openTab(kind);
  };

  return (
    <aside
      aria-label="Right panel"
      className="right-dock"
      data-expanded={rightPanelExpanded ? 'true' : 'false'}
      data-file-tree-placement={preferences.fileTreePlacement}
    >
      <header className="dock-header">
        <div role="tablist" className="dock-tabs">
          {tabs.map((tab) => (
            <div key={tab.id} role="tab" className="dock-tab" aria-selected={tab.id === activeTabId}>
              <button
                type="button"
                style={{ padding: 0, background: 'transparent' }}
                onClick={() => selectTab(tab.id)}
              >
                {tab.title}
              </button>
              <button
                type="button"
                className="btn-icon"
                style={{ padding: 2 }}
                aria-label={`Close ${tab.title}`}
                onClick={() => closeTab(tab.id)}
              >
                <CloseIcon size={11} />
              </button>
            </div>
          ))}
          <DropdownMenu
            triggerClassName="btn-icon"
            triggerLabel={<PlusIcon size={14} />}
            items={LAUNCHER_ITEMS.map((item) => ({
              id: item.kind,
              label: item.label,
              description: item.description,
              onSelect: () => handleLaunch(item.kind),
            }))}
          />
        </div>

        {tabs.length > 0 && (
          <button
            type="button"
            className="btn-icon"
            aria-label="Close all tabs"
            title="Close all tabs"
            onClick={closeAllTabs}
          >
            <CloseIcon />
          </button>
        )}

        <button
          type="button"
          className="btn-icon"
          aria-label={rightPanelExpanded ? 'Restore panel' : 'Expand panel'}
          title={rightPanelExpanded ? 'Restore panel' : 'Expand panel'}
          onClick={() => setRightPanelExpanded((v) => !v)}
        >
          <ExpandIcon />
        </button>

        <button
          type="button"
          className="btn-icon"
          aria-label="Hide panel"
          title="Hide panel"
          onClick={() => setRightPanelOpen(false)}
        >
          <PanelRightIcon />
        </button>
      </header>

      <div className="dock-body">
        <div className="dock-main">
          {!activeTab && (
            <section aria-label="Dock launcher" className="dock-launcher">
              {LAUNCHER_ITEMS.map((item) => (
                <button
                  key={item.kind}
                  type="button"
                  className="dock-launcher-item"
                  onClick={() => handleLaunch(item.kind)}
                >
                  <span className="dock-launcher-left">
                    {item.icon}
                    <span>{item.label}</span>
                  </span>
                  <span className="dock-launcher-desc">{item.description}</span>
                </button>
              ))}
            </section>
          )}

          {activeTab?.kind === 'files' && activeTab.filePath && (
            <FileViewerPane workspacePath={workspacePath} filePath={activeTab.filePath} />
          )}

          {activeTab?.kind === 'review' && (
            <DiffReviewPane workspacePath={workspacePath} initialFilePath={activeTab.filePath} />
          )}

          {activeTab?.kind === 'github' && <GitHubPane workspacePath={workspacePath} />}

          {activeTab?.kind === 'workflows' && <WorkflowsPane sessionId={sessionId} />}

          {activeTab?.kind === 'jobs' && <JobsPane sessionId={sessionId} />}
        </div>

        {explorerOpen && <ExplorerSidebar workspacePath={workspacePath} />}
      </div>
    </aside>
  );
}

function FileViewerPane({ workspacePath, filePath }: { workspacePath: string; filePath: string }) {
  const { client } = useApp();
  const [content, setContent] = useState<string | null>(null);

  useEffect(() => {
    setContent(null);
    void client.readFile(workspacePath, filePath).then(setContent);
  }, [client, workspacePath, filePath]);

  return (
    <section aria-label={`File viewer: ${filePath}`}>
      <header className="diff-header">
        <span className="diff-breadcrumb">
          Workspace › <strong>{filePath}</strong>
        </span>
      </header>
      <pre style={{ padding: '12px 16px', margin: 0, fontFamily: 'ui-monospace, monospace', fontSize: '0.86em' }}>
        {content ?? 'Loading…'}
      </pre>
    </section>
  );
}

function GitHubPane({ workspacePath }: { workspacePath: string }) {
  const { client } = useApp();
  const [section, setSection] = useState<'prs' | 'issues'>('prs');
  const [prFilter, setPrFilter] = useState<'mine' | 'all'>('mine');
  const [items, setItems] = useState<GitHubItem[]>([]);
  const [error, setError] = useState<string | null>(null);

  const load = () => {
    setError(null);
    void client
      .listGitHubItems(workspacePath)
      .then(setItems)
      .catch((e) => setError(String(e)));
  };

  useEffect(load, [client, workspacePath]);

  const filtered = items.filter((item) => {
    if (section === 'issues') return item.kind === 'issue';
    if (item.kind !== 'pr') return false;
    return prFilter === 'mine' ? Boolean(item.createdByMe) : true;
  });

  return (
    <section aria-label="GitHub" style={{ padding: 14, display: 'flex', flexDirection: 'column', gap: 10 }}>
      <header style={{ display: 'flex', gap: 6, alignItems: 'center' }}>
        <button type="button" className="pill-toggle" aria-pressed={section === 'prs'} onClick={() => setSection('prs')}>
          Pull Requests
        </button>
        <button type="button" className="pill-toggle" aria-pressed={section === 'issues'} onClick={() => setSection('issues')}>
          Issues
        </button>
        <button type="button" className="btn-outline" style={{ marginLeft: 'auto' }} onClick={load}>
          Refresh GitHub
        </button>
      </header>

      {section === 'prs' && (
        <div style={{ display: 'flex', gap: 6 }}>
          <button type="button" className="pill-toggle" aria-pressed={prFilter === 'mine'} onClick={() => setPrFilter('mine')}>
            Created By Me
          </button>
          <button type="button" className="pill-toggle" aria-pressed={prFilter === 'all'} onClick={() => setPrFilter('all')}>
            All Open
          </button>
        </div>
      )}

      {error ? (
        <div role="alert">
          <span>{error}</span>
          <button type="button" className="btn-outline" onClick={load}>
            Retry
          </button>
        </div>
      ) : filtered.length === 0 ? (
        <p style={{ color: 'var(--text-muted)' }}>No items found.</p>
      ) : (
        <ul>
          {filtered.map((item) => (
            <li key={item.number}>
              #{item.number} {item.title} ({item.state})
            </li>
          ))}
        </ul>
      )}
    </section>
  );
}

function WorkflowsPane({ sessionId }: { sessionId: string | null }) {
  const { client } = useApp();
  const [runs, setRuns] = useState<WorkflowRun[]>([]);

  useEffect(() => {
    if (!sessionId) {
      setRuns([]);
      return;
    }
    void client.listWorkflows(sessionId).then(setRuns);
  }, [client, sessionId]);

  return (
    <section aria-label="Workflows" style={{ padding: 16 }}>
      {runs.length === 0 ? (
        <p style={{ color: 'var(--text-muted)' }}>No workflows in the loaded messages or background jobs.</p>
      ) : (
        <ul>
          {runs.map((r) => (
            <li key={r.id}>
              <strong>{r.role}</strong> ({r.status}): {r.summary}
            </li>
          ))}
        </ul>
      )}
    </section>
  );
}

function JobsPane({ sessionId }: { sessionId: string | null }) {
  const { client } = useApp();
  const [jobs, setJobs] = useState<BackgroundJob[]>([]);

  const load = () => {
    if (!sessionId) {
      setJobs([]);
      return;
    }
    void client.listJobs(sessionId).then(setJobs);
  };

  useEffect(load, [client, sessionId]);

  const inProgress = jobs.filter((j) => j.status === 'running').length;
  const inHistory = jobs.length - inProgress;

  return (
    <section aria-label="Background jobs" style={{ padding: 16, display: 'flex', flexDirection: 'column', gap: 10 }}>
      <header style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
        <h3 style={{ margin: 0, fontSize: '0.96em' }}>Background jobs</h3>
        <span style={{ color: 'var(--text-muted)', fontSize: '0.85em', marginRight: 'auto' }}>
          {inProgress} in progress · {inHistory} in history
        </span>
        <button type="button" className="btn-outline" onClick={load}>
          Refresh
        </button>
      </header>
      {jobs.length === 0 ? (
        <p style={{ color: 'var(--text-muted)' }}>
          No background jobs yet · Background commands appear here. Output files stay with this chat.
        </p>
      ) : (
        <ul>
          {jobs.map((job) => (
            <li key={job.id}>
              <code>{job.command}</code> ({job.status})
              <pre>{job.logOutput}</pre>
            </li>
          ))}
        </ul>
      )}
    </section>
  );
}
