import React, { useState } from 'react';
import { useApp } from '../../state/AppContext';
import type { TerminalTab } from '../../types/domain';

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

  // Terminal tabs are owned right here in the terminal drawer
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
      data-maximized={terminalMaximized ? 'true' : 'false'}
    >
      <header>
        <span>Terminal</span>
        <div role="tablist">
          {tabs.map((tab) => (
            <div key={tab.id} role="tab" aria-selected={tab.id === activeTabId}>
              <button type="button" onClick={() => setActiveTabId(tab.id)}>
                {tab.title}
              </button>
              <button
                type="button"
                aria-label={`Close ${tab.title}`}
                onClick={() => closeTab(tab.id)}
              >
                ×
              </button>
            </div>
          ))}
          <button type="button" aria-label="New terminal tab" onClick={addTab}>
            +
          </button>
        </div>

        <div>
          <button
            type="button"
            onClick={() => setTerminalMaximized((v) => !v)}
          >
            {terminalMaximized ? 'Restore terminal size' : 'Maximize terminal'}
          </button>
          <button
            type="button"
            aria-label="Close terminal"
            onClick={() => setTerminalOpen(false)}
          >
            ✕
          </button>
        </div>
      </header>

      <div data-terminal-viewport={activeTabId}>
        {/* xterm.js canvas mounts per activeTabId */}
      </div>
    </section>
  );
}
