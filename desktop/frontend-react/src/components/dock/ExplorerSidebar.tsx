import React, { useEffect, useMemo, useState } from 'react';
import { useApp } from '../../state/AppContext';
import { useDock } from '../../state/DockContext';
import type { ChangedFile, FileNode, GitCommit, SearchMatch } from '../../types/domain';

export function ExplorerSidebar({ workspacePath }: { workspacePath: string }) {
  const { client } = useApp();
  const { activeExplorerView, setActiveExplorerView } = useDock();
  const [changedCount, setChangedCount] = useState(0);

  useEffect(() => {
    void client.listChangedFiles(workspacePath).then((files) => setChangedCount(files.length));
  }, [client, workspacePath]);

  return (
    <section aria-label="Explorer views">
      <div role="tablist">
        <button
          type="button"
          role="tab"
          aria-selected={activeExplorerView === 'files'}
          onClick={() => setActiveExplorerView('files')}
        >
          Workspace files
        </button>
        <button
          type="button"
          role="tab"
          aria-selected={activeExplorerView === 'changes'}
          onClick={() => setActiveExplorerView('changes')}
        >
          Changed files {changedCount > 0 ? `(${changedCount})` : ''}
        </button>
        <button
          type="button"
          role="tab"
          aria-selected={activeExplorerView === 'search'}
          onClick={() => setActiveExplorerView('search')}
        >
          Search across the workspace
        </button>
      </div>

      {activeExplorerView === 'files' && <FileTreeView workspacePath={workspacePath} />}
      {activeExplorerView === 'changes' && <ChangedFilesAndGraphView workspacePath={workspacePath} />}
      {activeExplorerView === 'search' && <WorkspaceSearchView workspacePath={workspacePath} />}
    </section>
  );
}

function FileTreeView({ workspacePath }: { workspacePath: string }) {
  const { client } = useApp();
  const { openTab } = useDock();
  const [tree, setTree] = useState<FileNode[]>([]);

  useEffect(() => {
    void client.listFiles(workspacePath).then(setTree);
  }, [client, workspacePath]);

  if (tree.length === 0) return <p>This workspace is empty.</p>;

  const renderNodes = (nodes: FileNode[]) => (
    <ul>
      {nodes.map((node) => (
        <li key={node.path}>
          {node.isDir ? (
            <details open>
              <summary>{node.name}</summary>
              {node.children && renderNodes(node.children)}
            </details>
          ) : (
            <button
              type="button"
              onClick={() => openTab('files', { filePath: node.path, title: node.name })}
            >
              {node.name}
            </button>
          )}
        </li>
      ))}
    </ul>
  );

  return <div>{renderNodes(tree)}</div>;
}

function ChangedFilesAndGraphView({ workspacePath }: { workspacePath: string }) {
  const { client } = useApp();
  const {
    reviewedPaths,
    toggleReviewedPath,
    selectedCommitSha,
    setSelectedCommitSha,
    openTab,
  } = useDock();

  const [changes, setChanges] = useState<ChangedFile[]>([]);
  const [branch, setBranch] = useState('');
  const [commits, setCommits] = useState<GitCommit[]>([]);
  const [pathFilter, setPathFilter] = useState('');

  const loadGraph = () => {
    void client.listGitGraph(workspacePath).then((res) => {
      setBranch(res.branch);
      setCommits(res.commits);
    });
  };

  useEffect(() => {
    void client
      .listChangedFiles(workspacePath, selectedCommitSha ?? undefined)
      .then(setChanges);
  }, [client, workspacePath, selectedCommitSha]);

  useEffect(loadGraph, [client, workspacePath]);

  const filteredChanges = useMemo(() => {
    const q = pathFilter.trim().toLowerCase();
    return changes.filter((c) => (!q ? true : c.path.toLowerCase().includes(q)));
  }, [changes, pathFilter]);

  const reviewedCount = filteredChanges.filter((c) => reviewedPaths.has(c.path)).length;

  return (
    <div>
      {/* Filter bar */}
      <div>
        <input
          type="search"
          placeholder="Filter files by path"
          value={pathFilter}
          onChange={(e) => setPathFilter(e.target.value)}
        />
        {pathFilter && (
          <button type="button" onClick={() => setPathFilter('')}>
            Clear
          </button>
        )}
      </div>

      {/* Changes section */}
      <section>
        <header>
          <h4>Changes ({filteredChanges.length})</h4>
          <span>
            {reviewedCount} / {filteredChanges.length} reviewed
          </span>
          {selectedCommitSha && (
            <button type="button" onClick={() => setSelectedCommitSha(null)}>
              Filtering commit {selectedCommitSha.slice(0, 7)} ×
            </button>
          )}
        </header>
        <ul>
          {filteredChanges.map((file) => (
            <li key={file.path}>
              <input
                type="checkbox"
                aria-label={`Mark ${file.path} reviewed`}
                checked={reviewedPaths.has(file.path)}
                onChange={() => toggleReviewedPath(file.path)}
              />
              <button
                type="button"
                onClick={() => openTab('review', { filePath: file.path, title: file.path.split('/').pop() })}
              >
                {file.path} · {file.worktreeStatus.trim() || file.indexStatus.trim()}
              </button>
            </li>
          ))}
        </ul>
      </section>

      {/* Git Graph section */}
      <section>
        <header>
          <h4>Graph</h4>
          <span>{branch}</span>
          <button type="button" onClick={loadGraph}>
            Refresh Git Graph
          </button>
        </header>
        <ul>
          {commits.map((commit) => (
            <li key={commit.sha}>
              <button
                type="button"
                aria-pressed={selectedCommitSha === commit.sha}
                onClick={() =>
                  setSelectedCommitSha(selectedCommitSha === commit.sha ? null : commit.sha)
                }
              >
                <code>{commit.shortSha}</code> {commit.subject}
                {commit.refs.map((ref) => (
                  <span key={ref}> [{ref}]</span>
                ))}
              </button>
            </li>
          ))}
        </ul>
      </section>
    </div>
  );
}

function WorkspaceSearchView({ workspacePath }: { workspacePath: string }) {
  const { client } = useApp();
  const { openTab } = useDock();

  const [mode, setMode] = useState<'text' | 'code'>('text');
  const [query, setQuery] = useState('');
  const [caseSensitive, setCaseSensitive] = useState(false);
  const [wholeWord, setWholeWord] = useState(false);
  const [regex, setRegex] = useState(false);
  const [showGlobs, setShowGlobs] = useState(false);
  const [includeGlob, setIncludeGlob] = useState('');
  const [excludeGlob, setExcludeGlob] = useState('');
  const [matches, setMatches] = useState<SearchMatch[]>([]);

  const runSearch = () => {
    if (!query.trim()) {
      setMatches([]);
      return;
    }
    void client
      .searchWorkspace(workspacePath, {
        mode,
        query,
        caseSensitive,
        wholeWord,
        regex,
        includeGlob,
        excludeGlob,
      })
      .then(setMatches);
  };

  useEffect(runSearch, [client, workspacePath, mode, query, caseSensitive, wholeWord, regex, includeGlob, excludeGlob]);

  const fileCount = new Set(matches.map((m) => m.path)).size;

  return (
    <div>
      <div>
        <button type="button" aria-pressed={mode === 'text'} onClick={() => setMode('text')}>
          Text
        </button>
        <button type="button" aria-pressed={mode === 'code'} onClick={() => setMode('code')}>
          Code
        </button>
      </div>

      <div>
        <input
          type="search"
          placeholder="Search"
          value={query}
          onChange={(e) => setQuery(e.target.value)}
        />
        <button type="button" aria-pressed={caseSensitive} onClick={() => setCaseSensitive((v) => !v)}>
          Aa
        </button>
        <button type="button" aria-pressed={wholeWord} onClick={() => setWholeWord((v) => !v)}>
          ab
        </button>
        <button type="button" aria-pressed={regex} onClick={() => setRegex((v) => !v)}>
          .*
        </button>
        <button type="button" aria-expanded={showGlobs} onClick={() => setShowGlobs((v) => !v)}>
          …
        </button>
      </div>

      {showGlobs && (
        <div>
          <input
            placeholder="files to include"
            value={includeGlob}
            onChange={(e) => setIncludeGlob(e.target.value)}
          />
          <input
            placeholder="files to exclude"
            value={excludeGlob}
            onChange={(e) => setExcludeGlob(e.target.value)}
          />
        </div>
      )}

      <div>
        <span>
          {matches.length} matches in {fileCount} files
          {matches.length === 0 ? ' · No matches found.' : ''}
        </span>
        <button type="button" onClick={runSearch}>
          Refresh
        </button>
        <button type="button" onClick={() => setQuery('')}>
          Clear
        </button>
      </div>

      <ul>
        {matches.map((m, idx) => (
          <li key={`${m.path}:${m.line}:${idx}`}>
            <button
              type="button"
              onClick={() => openTab('files', { filePath: m.path, title: m.path.split('/').pop() })}
            >
              {m.path}:{m.line} — {m.preview}
            </button>
          </li>
        ))}
      </ul>
    </div>
  );
}
