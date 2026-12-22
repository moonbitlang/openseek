import React, { useEffect, useState } from 'react';
import { useApp } from '../../state/AppContext';
import { useDock } from '../../state/DockContext';
import type { ChangedFile, DiffHunk, DiffLayout, DiffMode } from '../../types/domain';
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
  const [hunkIndex, setHunkIndex] = useState(0);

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
    setHunkIndex(0);
    void client
      .getFileDiff(workspacePath, currentFile.path, selectedCommitSha ?? undefined)
      .then(setHunks);
  }, [client, workspacePath, currentFile, selectedCommitSha]);

  if (!currentFile) {
    return <p>No changed files to review.</p>;
  }

  const isReviewed = reviewedPaths.has(currentFile.path);

  return (
    <section aria-label="Review Changes">
      {/* Breadcrumb & actions */}
      <header>
        <nav aria-label="Breadcrumb">
          Workspace › {currentFile.path.split('/').join(' › ')}
        </nav>
        <button type="button" onClick={() => toggleReviewedPath(currentFile.path)}>
          {isReviewed ? 'Reviewed ✓' : 'Mark reviewed'}
        </button>
        <button type="button" onClick={() => setExplorerOpen((v) => !v)}>
          {explorerOpen ? 'Hide file tree' : 'Show file tree'}
        </button>
      </header>

      {/* Review mode, layout, noise filters, and navigation */}
      <div>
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
          aria-pressed={ignoreComments}
          onClick={() => setIgnoreComments((v) => !v)}
        >
          Comments: {ignoreComments ? 'ignored' : 'shown'}
        </button>
        <button
          type="button"
          aria-pressed={ignoreTests}
          onClick={() => setIgnoreTests((v) => !v)}
        >
          Tests: {ignoreTests ? 'ignored' : 'shown'}
        </button>

        <span>
          File {fileIndex + 1} of {files.length}
        </span>
        {hunks.length > 0 && (
          <>
            <span>
              Change {hunkIndex + 1} of {hunks.length}
            </span>
            <button
              type="button"
              disabled={hunkIndex <= 0}
              onClick={() => setHunkIndex((i) => Math.max(0, i - 1))}
            >
              Previous change
            </button>
            <button
              type="button"
              disabled={hunkIndex >= hunks.length - 1}
              onClick={() => setHunkIndex((i) => Math.min(hunks.length - 1, i + 1))}
            >
              Next change
            </button>
          </>
        )}
      </div>

      {/* Hunks */}
      <div>
        {hunks.map((hunk, i) => (
          <details key={hunk.id} open={!viewedHunks.has(hunk.id)}>
            <summary>
              <span>{hunk.symbolHeader ?? `Hunk ${i + 1}`}</span>
              <button
                type="button"
                onClick={(e) => {
                  e.preventDefault();
                  toggleViewedHunk(hunk.id);
                }}
              >
                {viewedHunks.has(hunk.id) ? 'Viewed ✓' : `Mark hunk ${i + 1} viewed`}
              </button>
            </summary>
            <div data-diff-layout={diffLayout}>
              <pre aria-label="Original file">{hunk.originalText}</pre>
              <pre aria-label="Modified file">{hunk.modifiedText}</pre>
            </div>
          </details>
        ))}
      </div>
    </section>
  );
}
