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
    return <p style={{ padding: 16, color: 'var(--text-muted)' }}>No changed files to review.</p>;
  }

  const isReviewed = reviewedPaths.has(currentFile.path);
  const parts = currentFile.path.split('/');
  const fileName = parts.pop();

  return (
    <section aria-label="Review Changes">
      <header className="diff-header">
        <nav aria-label="Breadcrumb" className="diff-breadcrumb">
          Workspace › {parts.length > 0 ? `${parts.join(' › ')} › ` : ''}
          <strong>{fileName}</strong>
        </nav>
        <button
          type="button"
          className={isReviewed ? 'pill-toggle' : 'btn-outline'}
          aria-pressed={isReviewed}
          onClick={() => toggleReviewedPath(currentFile.path)}
        >
          {isReviewed ? 'Reviewed ✓' : 'Mark reviewed'}
        </button>
        <button
          type="button"
          className="btn-icon"
          aria-label={explorerOpen ? 'Hide file tree' : 'Show file tree'}
          onClick={() => setExplorerOpen((v) => !v)}
        >
          <FolderIcon size={15} />
        </button>
      </header>

      <div className="diff-toolbar">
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
          className="pill-toggle"
          aria-pressed={ignoreComments}
          onClick={() => setIgnoreComments((v) => !v)}
        >
          Comments: {ignoreComments ? 'ignored' : 'shown'}
        </button>
        <button
          type="button"
          className="pill-toggle"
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
            <details key={hunk.id} className="diff-hunk" open={!viewedHunks.has(hunk.id)}>
              <summary className="diff-hunk-summary">
                <span>{hunk.symbolHeader ?? `Hunk ${i + 1}`}</span>
                <button
                  type="button"
                  className="btn-outline"
                  onClick={(e) => {
                    e.preventDefault();
                    toggleViewedHunk(hunk.id);
                  }}
                >
                  {viewedHunks.has(hunk.id) ? 'Viewed ✓' : `Mark hunk ${i + 1} viewed`}
                </button>
              </summary>
              <div className="diff-grid" data-diff-layout={diffLayout}>
                <div className="diff-pane" aria-label="Original file">
                  {origLines.map((line, idx) => (
                    <div
                      key={idx}
                      className={`diff-line${line !== modLines[idx] ? ' del' : ''}`}
                    >
                      {idx + 1}
                      {line !== modLines[idx] ? '− ' : '  '}
                      {line}
                    </div>
                  ))}
                </div>
                <div className="diff-pane" aria-label="Modified file">
                  {modLines.map((line, idx) => (
                    <div
                      key={idx}
                      className={`diff-line${line !== origLines[idx] ? ' add' : ''}`}
                    >
                      {idx + 1}
                      {line !== origLines[idx] ? '+ ' : '  '}
                      {line}
                    </div>
                  ))}
                </div>
              </div>
            </details>
          );
        })}
      </div>
    </section>
  );
}
