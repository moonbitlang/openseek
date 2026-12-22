import React, { useEffect, useState } from 'react';
import { useApp } from '../../state/AppContext';
import { useDock } from '../../state/DockContext';
import type { ChangedFile, DiffHunk, DiffLayout, DiffMode } from '../../types/domain';
import { FolderIcon } from '../ui/Icons';
import { SegmentedControl } from '../ui/Primitives';

export function DiffReviewPane({
  workspacePath,
  initialFilePath,
}: {
  workspacePath: string;
  initialFilePath?: string;
}) {
  const { client } = useApp();
  const {
    explorerOpen,
    setExplorerOpen,
    reviewedPaths,
    toggleReviewedPath,
    viewedHunks,
    toggleViewedHunk,
    selectedCommitSha,
    diffMode,
    setDiffMode,
    diffLayout,
    setDiffLayout,
    ignoreComments,
    setIgnoreComments,
    ignoreTests,
    setIgnoreTests,
  } = useDock();

  const [files, setFiles] = useState<ChangedFile[]>([]);
  const [fileIndex, setFileIndex] = useState(0);
  const [hunks, setHunks] = useState<DiffHunk[]>([]);

  useEffect(() => {
    void client.listChangedFiles(workspacePath, selectedCommitSha ?? undefined).then((list) => {
      setFiles(list);
      if (initialFilePath) {
        const idx = list.findIndex((f) => f.path === initialFilePath);
        if (idx >= 0) setFileIndex(idx);
      }
    });
  }, [client, workspacePath, selectedCommitSha, initialFilePath]);

  const currentFile = files[fileIndex] ?? null;

  useEffect(() => {
    if (!currentFile) {
      setHunks([]);
      return;
    }
    void client
      .getFileDiff(workspacePath, currentFile.path, selectedCommitSha ?? undefined)
      .then(setHunks);
  }, [client, workspacePath, currentFile, selectedCommitSha]);

  if (!currentFile) {
    return <p style={{ padding: 16, color: 'var(--color-text-muted)' }}>No changed files to review.</p>;
  }

  const isReviewed = reviewedPaths.has(currentFile.path);
  const parts = currentFile.path.split('/');
  const fileName = parts.pop();

  return (
    <section aria-label="Review Changes" style={{ display: 'flex', flexDirection: 'column', flex: 1 }}>
      <header
        style={{
          display: 'flex',
          alignItems: 'center',
          gap: 'var(--space-4)',
          padding: 'var(--space-3) var(--space-5)',
          borderBottom: '1px solid var(--color-border)',
          fontSize: 'var(--font-size-sm)',
        }}
      >
        <nav aria-label="Breadcrumb" style={{ marginRight: 'auto', color: 'var(--color-text-muted)' }}>
          Workspace › {parts.length > 0 ? `${parts.join(' › ')} › ` : ''}
          <strong style={{ color: 'var(--color-text-primary)' }}>{fileName}</strong>
        </nav>
        <button
          type="button"
          className={`button${isReviewed ? ' primary' : ''}`}
          aria-pressed={isReviewed}
          onClick={() => toggleReviewedPath(currentFile.path)}
        >
          {isReviewed ? 'Reviewed ✓' : 'Mark reviewed'}
        </button>
        <button
          type="button"
          className="icon-button"
          aria-label={explorerOpen ? 'Hide file tree' : 'Show file tree'}
          onClick={() => setExplorerOpen((v) => !v)}
        >
          <span className="icon">
            <FolderIcon size={15} />
          </span>
        </button>
      </header>

      <div
        style={{
          display: 'flex',
          alignItems: 'center',
          flexWrap: 'wrap',
          gap: 'var(--space-3)',
          padding: 'var(--space-3) var(--space-5)',
          borderBottom: '1px solid var(--color-border)',
          background: 'var(--color-bg-surface)',
          fontSize: 'var(--font-size-xs)',
        }}
      >
        <SegmentedControl<DiffMode>
          label="Diff mode"
          value={diffMode}
          options={[
            { value: 'file', label: 'File' },
            { value: 'line', label: 'Line' },
            { value: 'token', label: 'Token' },
            { value: 'tree', label: 'Tree' },
          ]}
          onChange={setDiffMode}
        />

        <SegmentedControl<DiffLayout>
          label="Diff layout"
          value={diffLayout}
          options={[
            { value: 'split', label: 'Split', disabled: diffMode === 'file' },
            { value: 'unified', label: 'Unified', disabled: diffMode === 'file' },
          ]}
          onChange={setDiffLayout}
        />

        <button
          type="button"
          className="button"
          style={
            ignoreComments
              ? { background: 'var(--color-accent-soft)', color: 'var(--color-accent)', borderColor: 'transparent' }
              : undefined
          }
          aria-pressed={ignoreComments}
          onClick={() => setIgnoreComments((v) => !v)}
        >
          Comments: {ignoreComments ? 'ignored' : 'shown'}
        </button>
        <button
          type="button"
          className="button"
          style={
            ignoreTests
              ? { background: 'var(--color-accent-soft)', color: 'var(--color-accent)', borderColor: 'transparent' }
              : undefined
          }
          aria-pressed={ignoreTests}
          onClick={() => setIgnoreTests((v) => !v)}
        >
          Tests: {ignoreTests ? 'ignored' : 'shown'}
        </button>
      </div>

      <div>
        {hunks.map((hunk, i) => {
          const origLines = hunk.originalText.split('\n');
          const modLines = hunk.modifiedText.split('\n');
          return (
            <details key={hunk.id} open={!viewedHunks.has(hunk.id)} style={{ borderBottom: '1px solid var(--color-border)' }}>
              <summary
                style={{
                  display: 'flex',
                  alignItems: 'center',
                  justifyContent: 'space-between',
                  padding: '6px 12px',
                  background: 'var(--color-bg-surface)',
                  borderBottom: '1px solid var(--color-border)',
                  fontFamily: 'var(--font-family-code)',
                  fontSize: 'var(--font-size-xs)',
                  cursor: 'pointer',
                }}
              >
                <span>{hunk.symbolHeader ?? `Hunk ${i + 1}`}</span>
                <button
                  type="button"
                  className="button"
                  onClick={(e) => {
                    e.preventDefault();
                    toggleViewedHunk(hunk.id);
                  }}
                >
                  {viewedHunks.has(hunk.id) ? 'Viewed ✓' : `Mark hunk ${i + 1} viewed`}
                </button>
              </summary>
              <div
                style={{
                  display: diffLayout === 'split' ? 'grid' : 'block',
                  gridTemplateColumns: '1fr 1fr',
                  fontFamily: 'var(--font-family-code)',
                  fontSize: 'var(--font-size-xs)',
                  lineHeight: 1.65,
                }}
              >
                <div aria-label="Original file" style={{ borderRight: diffLayout === 'split' ? '1px solid var(--color-border)' : 'none' }}>
                  {origLines.map((line, idx) => {
                    const changed = line !== modLines[idx];
                    return (
                      <div
                        key={idx}
                        style={{
                          padding: '1px 10px',
                          whiteSpace: 'pre',
                          background: changed ? 'var(--color-danger-soft)' : 'transparent',
                        }}
                      >
                        {idx + 1}
                        {changed ? '− ' : '  '}
                        {line}
                      </div>
                    );
                  })}
                </div>
                <div aria-label="Modified file">
                  {modLines.map((line, idx) => {
                    const changed = line !== origLines[idx];
                    return (
                      <div
                        key={idx}
                        style={{
                          padding: '1px 10px',
                          whiteSpace: 'pre',
                          background: changed ? 'color-mix(in srgb, var(--color-success) 16%, transparent)' : 'transparent',
                        }}
                      >
                        {idx + 1}
                        {changed ? '+ ' : '  '}
                        {line}
                      </div>
                    );
                  })}
                </div>
              </div>
            </details>
          );
        })}
      </div>
    </section>
  );
}
