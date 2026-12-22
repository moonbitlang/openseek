import React, { useState } from 'react';
import { useApp } from '../../state/AppContext';
import type { TerminalTab } from '../../types/domain';
import { CloseIcon, ExpandIcon, PlusIcon } from '../ui/Icons';

export function TerminalDrawer() {
  const {
    projects,
    terminalOpen,
    setTerminalOpen,
    terminalMaximized,
    setTerminalMaximized,
  } = useApp();

  const defaultWorkspace = projects[0]?.path ?? '/workspace';
  const defaultTitle = projects[0]?.name ?? 'workspace';

  const [tabs, setTabs] = useState<TerminalTab[]>([
    { id: 'term-1', title: defaultTitle, workspacePath: defaultWorkspace },
  ]);
  const [activeTabId, setActiveTabId] = useState('term-1');

  if (!terminalOpen) return null;

  const addTab = () => {
    const id = `term-${Date.now()}`;
    setTabs((prev) => [...prev, { id, title: defaultTitle, workspacePath: defaultWorkspace }]);
    setActiveTabId(id);
  };

  const closeTab = (id: string) => {
    setTabs((prev) => {
      const next = prev.filter((t) => t.id !== id);
      if (next.length === 0) {
        setTerminalOpen(false);
        return prev;
      }
      if (activeTabId === id) setActiveTabId(next[next.length - 1].id);
      return next;
    });
  };

  return (
    <section
      aria-label="Terminal"
      className="terminal-drawer"
      data-maximized={terminalMaximized ? 'true' : 'false'}
    >
      <header className="terminal-header">
        <span className="terminal-title">Terminal</span>
        <div role="tablist" className="terminal-tabs">
          {tabs.map((tab) => (
            <div key={tab.id} role="tab" className="terminal-tab" aria-selected={tab.id === activeTabId}>
              <button
                type="button"
                style={{ padding: 0, background: 'transparent' }}
                onClick={() => setActiveTabId(tab.id)}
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
          <button
            type="button"
            className="btn-icon"
            aria-label="New terminal tab"
            onClick={addTab}
          >
            <PlusIcon size={13} />
          </button>
        </div>

        <button
          type="button"
          className="btn-icon"
          aria-label={terminalMaximized ? 'Restore terminal size' : 'Maximize terminal'}
          onClick={() => setTerminalMaximized((v) => !v)}
        >
          <ExpandIcon />
        </button>
        <button
          type="button"
          className="btn-icon"
          aria-label="Close terminal"
          onClick={() => setTerminalOpen(false)}
        >
          <CloseIcon />
        </button>
      </header>

      <div className="terminal-body" data-terminal-viewport={activeTabId}>
        <span className="terminal-cursor" />
      </div>
    </section>
  );
}
