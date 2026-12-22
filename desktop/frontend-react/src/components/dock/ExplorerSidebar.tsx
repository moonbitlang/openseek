import React, { useEffect, useMemo, useState } from 'react';
import { useApp } from '../../state/AppContext';
import { useDock } from '../../state/DockContext';
import type { ChangedFile, FileNode, GitCommit, SearchMatch } from '../../types/domain';
import { FileDiffIcon, FileIcon, FolderIcon, SearchIcon } from '../ui/Icons';

export function ExplorerSidebar({ workspacePath }: { workspacePath: string }) {
  const { client } = useApp();
  const { activeExplorerView, setActiveExplorerView } = useDock();
  const [changedCount, setChangedCount] = useState(0);

  useEffect(() => {
    void client.listChangedFiles(workspacePath).then((files) => setChangedCount(files.length));
  }, [client, workspacePath]);

  return (
    <section
      aria-label="Explorer views"
      style={{
        width: 230,
        borderLeft: '1px solid var(--color-seam)',
        background: 'var(--color-bg-canvas)',
        display: 'flex',
        flexDirection: 'column',
        overflow: 'hidden',
        fontSize: 'var(--font-size-xs)',
      }}
    >
      <div
        role="tablist"
        style={{
          display: 'flex',
          alignItems: 'center',
          gap: 'var(--space-2)',
          padding: 'var(--space-3) var(--space-4)',
          borderBottom: '1px solid var(--color-border)',
        }}
      >
        <button
          type="button"
          role="tab"
          className="ghost-control"
          style={
            activeExplorerView === 'files'
              ? { background: 'var(--color-accent-soft)', color: 'var(--color-accent)' }
              : undefined
          }
          aria-label="Workspace files"
          aria-selected={activeExplorerView === 'files'}
          onClick={() => setActiveExplorerView('files')}
        >
          <FolderIcon size={14} />
        </button>
        <button
          type="button"
          role="tab"
          className="ghost-control"
          style={
            activeExplorerView === 'changes'
              ? { background: 'var(--color-accent-soft)', color: 'var(--color-accent)' }
              : undefined
          }
          aria-label={`Changed files (${changedCount})`}
          aria-selected={activeExplorerView === 'changes'}
          onClick={() => setActiveExplorerView('changes')}
        >
          <FileDiffIcon size={14} />
          {changedCount > 0 && <span>{changedCount}</span>}
        </button>
        <button
          type="button"
          role="tab"
          className="ghost-control"
          style={
            activeExplorerView === 'search'
              ? { background: 'var(--color-accent-soft)', color: 'var(--color-accent)' }
              : undefined
          }
          aria-label="Search across the workspace"
          aria-selected={activeExplorerView === 'search'}
          onClick={() => setActiveExplorerView('search')}
        >
          <SearchIcon size={14} />
        </button>
      </div>

      <div style={{ flex: 1, overflowY: 'auto', padding: 'var(--space-4)', display: 'flex', flexDirection: 'column', gap: 'var(--space-4)' }}>
        {activeExplorerView === 'files' && <FileTreeView workspacePath={workspacePath} />}
        {activeExplorerView === 'changes' && <ChangedFilesAndGraphView workspacePath={workspacePath} />}
        {activeExplorerView === 'search' && <WorkspaceSearchView workspacePath={workspacePath} />}
      </div>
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

  if (tree.length === 0) return <p style={{ color: 'var(--color-text-muted)' }}>This workspace is empty.</p>;

  const renderNodes = (nodes: FileNode[]) => (
    <ul style={{ listStyle: 'none', margin: 0, paddingLeft: 10 }}>
      {nodes.map((node) => (
        <li key={node.path}>
          {node.isDir ? (
            <details open>
              <summary style={{ cursor: 'pointer', padding: '3px 4px' }}>{node.name}</summary>
              {node.children && renderNodes(node.children)}
            </details>
          ) : (
            <button
              type="button"
              style={{
                width: '100%',
                display: 'flex',
                alignItems: 'center',
                gap: 6,
                padding: '4px 6px',
                textAlign: 'left',
              }}
              onClick={() => openTab('files', { filePath: node.path, title: node.name })}
            >
              <FileIcon size={13} />
              <span>{node.name}</span>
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
    <>
      <span style={{ color: 'var(--color-text-muted)' }}>
        {selectedCommitSha ? `Filtering commit ${selectedCommitSha.slice(0, 7)}` : 'Filtering working tree'}
      </span>

      <input
        type="search"
        className="field-surface"
        style={{ padding: '5px 8px', width: '100%' }}
        placeholder="Filter files by path"
        value={pathFilter}
        onChange={(e) => setPathFilter(e.target.value)}
      />

      <section style={{ display: 'flex', flexDirection: 'column', gap: 6 }}>
        <div
          style={{
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'space-between',
            padding: '4px 6px',
            background: 'var(--color-bg-subtle)',
            borderRadius: 'var(--radius-control)',
            fontWeight: 600,
          }}
        >
          <span>Changes {filteredChanges.length}</span>
          {selectedCommitSha && (
            <button type="button" onClick={() => setSelectedCommitSha(null)}>
              Clear
            </button>
          )}
        </div>
        <span style={{ color: 'var(--color-text-muted)' }}>
          {reviewedCount} / {filteredChanges.length} reviewed
        </span>
        <ul style={{ listStyle: 'none', margin: 0, padding: 0 }}>
          {filteredChanges.map((file) => (
            <li
              key={file.path}
              style={{ display: 'flex', alignItems: 'center', gap: 6, padding: '3px 4px' }}
            >
              <input
                type="checkbox"
                aria-label={`Mark ${file.path} reviewed`}
                checked={reviewedPaths.has(file.path)}
                onChange={() => toggleReviewedPath(file.path)}
              />
              <button
                type="button"
                style={{ flex: 1, textAlign: 'left', padding: '2px 4px' }}
                onClick={() => openTab('review', { filePath: file.path, title: file.path.split('/').pop() })}
              >
                {file.path}
              </button>
              <span style={{ color: 'var(--color-warning)', fontWeight: 600 }}>
                {file.worktreeStatus.trim() || file.indexStatus.trim()}
              </span>
            </li>
          ))}
        </ul>
      </section>

      <section style={{ display: 'flex', flexDirection: 'column', gap: 6, marginTop: 'auto' }}>
        <div
          style={{
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'space-between',
            padding: '4px 6px',
            background: 'var(--color-bg-subtle)',
            borderRadius: 'var(--radius-control)',
            fontWeight: 600,
          }}
        >
          <span>Graph · {branch}</span>
          <button type="button" onClick={loadGraph}>
            ↻
          </button>
        </div>
        <ul style={{ listStyle: 'none', margin: 0, padding: 0 }}>
          {commits.map((commit) => (
            <li key={commit.sha}>
              <button
                type="button"
                aria-pressed={selectedCommitSha === commit.sha}
                style={{
                  width: '100%',
                  display: 'flex',
                  alignItems: 'center',
                  gap: 6,
                  padding: '4px 6px',
                  textAlign: 'left',
                }}
                onClick={() =>
                  setSelectedCommitSha(selectedCommitSha === commit.sha ? null : commit.sha)
                }
              >
                <span className="ellipsis-label" style={{ flex: 1 }}>
                  {commit.subject}
                </span>
                {commit.refs[0] && (
                  <span
                    style={{
                      padding: '1px 6px',
                      borderRadius: 'var(--radius-pill)',
                      background: 'var(--color-accent)',
                      color: 'var(--color-on-accent)',
                      fontSize: 'var(--font-size-micro)',
                    }}
                  >
                    {commit.refs[0]}
                  </span>
                )}
              </button>
            </li>
          ))}
        </ul>
      </section>
    </>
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
    <>
      <div style={{ display: 'flex', gap: 4 }}>
        <button type="button" className="button" aria-pressed={mode === 'text'} onClick={() => setMode('text')}>
          Text
        </button>
        <button type="button" className="button" aria-pressed={mode === 'code'} onClick={() => setMode('code')}>
          Code
        </button>
      </div>

      <input
        type="search"
        className="field-surface"
        style={{ padding: '5px 8px', width: '100%' }}
        placeholder="Search"
        value={query}
        onChange={(e) => setQuery(e.target.value)}
      />

      <div style={{ display: 'flex', gap: 4 }}>
        <button type="button" className="button" aria-pressed={caseSensitive} onClick={() => setCaseSensitive((v) => !v)}>
          Aa
        </button>
        <button type="button" className="button" aria-pressed={wholeWord} onClick={() => setWholeWord((v) => !v)}>
          ab
        </button>
        <button type="button" className="button" aria-pressed={regex} onClick={() => setRegex((v) => !v)}>
          .*
        </button>
        <button type="button" className="button" aria-expanded={showGlobs} onClick={() => setShowGlobs((v) => !v)}>
          …
        </button>
      </div>

      {showGlobs && (
        <div style={{ display: 'flex', flexDirection: 'column', gap: 6 }}>
          <input
            type="text"
            className="field-surface"
            style={{ padding: '5px 8px' }}
            placeholder="files to include"
            value={includeGlob}
            onChange={(e) => setIncludeGlob(e.target.value)}
          />
          <input
            type="text"
            className="field-surface"
            style={{ padding: '5px 8px' }}
            placeholder="files to exclude"
            value={excludeGlob}
            onChange={(e) => setExcludeGlob(e.target.value)}
          />
        </div>
      )}

      <span style={{ color: 'var(--color-text-muted)' }}>
        {matches.length} matches in {fileCount} files
        {matches.length === 0 ? ' · No matches found.' : ''}
      </span>

      <ul style={{ listStyle: 'none', margin: 0, padding: 0 }}>
        {matches.map((m, idx) => (
          <li key={`${m.path}:${m.line}:${idx}`}>
            <button
              type="button"
              style={{ width: '100%', textAlign: 'left', padding: '4px 6px' }}
              onClick={() => openTab('files', { filePath: m.path, title: m.path.split('/').pop() })}
            >
              {m.path}:{m.line} — {m.preview}
            </button>
          </li>
        ))}
      </ul>
    </>
  );
}
