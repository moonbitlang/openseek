import React, { createContext, useCallback, useContext, useState } from 'react';
import type { DiffLayout, DiffMode, DockTab, DockTabKind, ExplorerViewKind } from '../types/domain';
import { useApp } from './AppContext';

interface DockContextValue {
  tabs: DockTab[];
  activeTabId: string | null;
  explorerOpen: boolean;
  activeExplorerView: ExplorerViewKind;

  // Review/Diff state shared between Changed Files explorer and Diff viewer
  reviewedPaths: Set<string>;
  viewedHunks: Set<string>;
  selectedCommitSha: string | null;
  diffMode: DiffMode;
  diffLayout: DiffLayout;
  ignoreComments: boolean;
  ignoreTests: boolean;

  openTab: (kind: DockTabKind, opts?: { title?: string; filePath?: string }) => void;
  closeTab: (tabId: string) => void;
  closeAllTabs: () => void;
  selectTab: (tabId: string) => void;
  setExplorerOpen: React.Dispatch<React.SetStateAction<boolean>>;
  setActiveExplorerView: (view: ExplorerViewKind) => void;

  toggleReviewedPath: (filePath: string) => void;
  toggleViewedHunk: (hunkId: string) => void;
  setSelectedCommitSha: (sha: string | null) => void;
  setDiffMode: (mode: DiffMode) => void;
  setDiffLayout: (layout: DiffLayout) => void;
  setIgnoreComments: React.Dispatch<React.SetStateAction<boolean>>;
  setIgnoreTests: React.Dispatch<React.SetStateAction<boolean>>;
}

const DockContext = createContext<DockContextValue | null>(null);

const DEFAULT_TAB_TITLES: Record<DockTabKind, string> = {
  search: 'Search',
  files: 'Files',
  review: 'Review Changes',
  github: 'GitHub',
  workflows: 'Workflows',
  jobs: 'Jobs',
};

export function DockProvider({ children }: { children: React.ReactNode }) {
  const { setRightPanelOpen } = useApp();
  const [tabs, setTabs] = useState<DockTab[]>([]);
  const [activeTabId, setActiveTabId] = useState<string | null>(null);
  const [explorerOpen, setExplorerOpen] = useState(true);
  const [activeExplorerView, setActiveExplorerView] = useState<ExplorerViewKind>('files');

  const [reviewedPaths, setReviewedPaths] = useState<Set<string>>(() => new Set());
  const [viewedHunks, setViewedHunks] = useState<Set<string>>(() => new Set());
  const [selectedCommitSha, setSelectedCommitSha] = useState<string | null>(null);
  const [diffMode, setDiffMode] = useState<DiffMode>('line');
  const [diffLayout, setDiffLayout] = useState<DiffLayout>('split');
  const [ignoreComments, setIgnoreComments] = useState(true);
  const [ignoreTests, setIgnoreTests] = useState(true);

  const openTab = useCallback(
    (kind: DockTabKind, opts?: { title?: string; filePath?: string }) => {
      setRightPanelOpen(true);
      setTabs((prev) => {
        const existing = prev.find(
          (t) => t.kind === kind && (opts?.filePath ? t.filePath === opts.filePath : !t.filePath),
        );
        if (existing) {
          setActiveTabId(existing.id);
          return prev;
        }
        const id = `${kind}-${opts?.filePath ?? Date.now()}`;
        const title = opts?.title ?? opts?.filePath?.split('/').pop() ?? DEFAULT_TAB_TITLES[kind];
        setActiveTabId(id);
        return [...prev, { id, kind, title, filePath: opts?.filePath }];
      });
    },
    [setRightPanelOpen],
  );

  const closeTab = useCallback((tabId: string) => {
    setTabs((prev) => {
      const next = prev.filter((t) => t.id !== tabId);
      setActiveTabId((cur) => (cur === tabId ? (next[next.length - 1]?.id ?? null) : cur));
      return next;
    });
  }, []);

  const closeAllTabs = useCallback(() => {
    setTabs([]);
    setActiveTabId(null);
  }, []);

  const toggleReviewedPath = useCallback((filePath: string) => {
    setReviewedPaths((prev) => {
      const next = new Set(prev);
      if (next.has(filePath)) next.delete(filePath);
      else next.add(filePath);
      return next;
    });
  }, []);

  const toggleViewedHunk = useCallback((hunkId: string) => {
    setViewedHunks((prev) => {
      const next = new Set(prev);
      if (next.has(hunkId)) next.delete(hunkId);
      else next.add(hunkId);
      return next;
    });
  }, []);

  return (
    <DockContext.Provider
      value={{
        tabs,
        activeTabId,
        explorerOpen,
        activeExplorerView,
        reviewedPaths,
        viewedHunks,
        selectedCommitSha,
        diffMode,
        diffLayout,
        ignoreComments,
        ignoreTests,
        openTab,
        closeTab,
        closeAllTabs,
        selectTab: setActiveTabId,
        setExplorerOpen,
        setActiveExplorerView,
        toggleReviewedPath,
        toggleViewedHunk,
        setSelectedCommitSha,
        setDiffMode,
        setDiffLayout,
        setIgnoreComments,
        setIgnoreTests,
      }}
    >
      {children}
    </DockContext.Provider>
  );
}

export function useDock(): DockContextValue {
  const ctx = useContext(DockContext);
  if (!ctx) throw new Error('useDock must be used within DockProvider');
  return ctx;
}
