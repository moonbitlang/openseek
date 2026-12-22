import React, { useEffect, useState } from 'react';
import { useApp } from '../../state/AppContext';
import { useDock } from '../../state/DockContext';
import { usePreferences } from '../../state/PreferencesContext';
import type { BackgroundJob, DockTabKind, GitHubItem, WorkflowRun } from '../../types/domain';
import { DropdownMenu } from '../ui/Primitives';
import { DiffReviewPane } from './DiffReviewPane';
import { ExplorerSidebar } from './ExplorerSidebar';

const LAUNCHER_ITEMS: Array<{ kind: DockTabKind; label: string; description: string }> = [
  { kind: 'search', label: 'Search', description: 'Search text across the workspace' },
  { kind: 'files', label: 'Files', description: 'Open a file from the workspace' },
  { kind: 'review', label: 'Review', description: 'Review changed files and diffs' },
  { kind: 'github', label: 'GitHub', description: 'Browse pull requests and issues' },
  { kind: 'workflows', label: 'Workflows', description: 'Subagents this conversation delegated to' },
  { kind: 'jobs', label: 'Jobs', description: 'Follow background commands and their logs' },
];

export function RightDock({
  workspacePath,
  sessionId,
}: {
  workspacePath: string;
  sessionId: string | null;
}) {
  const { rightPanelOpen, rightPanelExpanded, setRightPanelExpanded } = useApp();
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
      data-expanded={rightPanelExpanded ? 'true' : 'false'}
      data-file-tree-placement={preferences.fileTreePlacement}
    >
      {/* Top Tab Strip */}
      <header>
        <div role="tablist">
          {tabs.map((tab) => (
            <div key={tab.id} role="tab" aria-selected={tab.id === activeTabId}>
              <button type="button" onClick={() => selectTab(tab.id)}>
                {tab.title}
              </button>
              <button type="button" aria-label={`Close ${tab.title}`} onClick={() => closeTab(tab.id)}>
                ×
              </button>
            </div>
          ))}
        </div>

        <DropdownMenu
          triggerLabel="+"
          items={LAUNCHER_ITEMS.map((item) => ({
            id: item.kind,
            label: item.label,
            description: item.description,
            onSelect: () => handleLaunch(item.kind),
          }))}
        />

        {tabs.length > 0 && (
          <button type="button" onClick={closeAllTabs}>
            Close all tabs
          </button>
        )}

        <button type="button" onClick={() => setRightPanelExpanded((v) => !v)}>
          {rightPanelExpanded ? 'Restore panel' : 'Expand panel'}
        </button>
      </header>

      {/* Main Content + Explorer Sub-sidebar */}
      <div>
        <div>
          {!activeTab && (
            <section aria-label="Dock launcher">
              {LAUNCHER_ITEMS.map((item) => (
                <button key={item.kind} type="button" onClick={() => handleLaunch(item.kind)}>
                  <strong>{item.label}</strong>
                  <span>{item.description}</span>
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
      <header>
        <span>{filePath}</span>
      </header>
      <pre>{content ?? 'Loading…'}</pre>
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
    <section aria-label="GitHub">
      <header>
        <button type="button" aria-pressed={section === 'prs'} onClick={() => setSection('prs')}>
          Pull Requests
        </button>
        <button type="button" aria-pressed={section === 'issues'} onClick={() => setSection('issues')}>
          Issues
        </button>
        <button type="button" onClick={load}>
          Refresh GitHub
        </button>
      </header>

      {section === 'prs' && (
        <div>
          <button type="button" aria-pressed={prFilter === 'mine'} onClick={() => setPrFilter('mine')}>
            Created By Me
          </button>
          <button type="button" aria-pressed={prFilter === 'all'} onClick={() => setPrFilter('all')}>
            All Open
          </button>
        </div>
      )}

      {error ? (
        <div role="alert">
          <span>{error}</span>
          <button type="button" onClick={load}>
            Retry
          </button>
        </div>
      ) : filtered.length === 0 ? (
        <p>No items found.</p>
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
    <section aria-label="Workflows">
      {runs.length === 0 ? (
        <p>No workflows in the loaded messages or background jobs.</p>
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
    <section aria-label="Background jobs">
      <header>
        <h3>Background jobs</h3>
        <span>
          {inProgress} in progress · {inHistory} in history
        </span>
        <button type="button" onClick={load}>
          Refresh
        </button>
      </header>
      {jobs.length === 0 ? (
        <p>No background jobs yet · Background commands appear here. Output files stay with this chat.</p>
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
