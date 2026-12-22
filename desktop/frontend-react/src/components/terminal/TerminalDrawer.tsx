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
    <div
      aria-label="Terminal"
      className={`terminal-panel${terminalOpen ? ' open' : ''}`}
    >
      <div className="terminal-surface">
        <div className="terminal-titlebar">
          <span className="terminal-title">Terminal</span>
          <div role="tablist" style={{ display: 'flex', alignItems: 'center', gap: 'var(--space-2)' }}>
            {tabs.map((tab) => (
              <div
                key={tab.id}
                role="tab"
                className={`terminal-tab${tab.id === activeTabId ? ' active' : ''}`}
                aria-selected={tab.id === activeTabId}
              >
                <button
                  type="button"
                  className="terminal-tab-select"
                  onClick={() => setActiveTabId(tab.id)}
                >
                  {tab.title}
                </button>
                <button
                  type="button"
                  className="terminal-tab-close"
                  aria-label={`Close ${tab.title}`}
                  onClick={() => closeTab(tab.id)}
                >
                  ×
                </button>
              </div>
            ))}
            <button
              type="button"
              className="terminal-new"
              aria-label="New terminal tab"
              onClick={addTab}
            >
              <PlusIcon size={13} />
            </button>
          </div>

          <button
            type="button"
            className="terminal-maximize"
            aria-label={terminalMaximized ? 'Restore terminal size' : 'Maximize terminal'}
            onClick={() => setTerminalMaximized((v) => !v)}
          >
            <ExpandIcon />
          </button>
          <button
            type="button"
            className="terminal-close"
            aria-label="Close terminal"
            onClick={() => setTerminalOpen(false)}
          >
            <CloseIcon />
          </button>
        </div>

        <div className="terminal-host" id="terminal-host" style={{ padding: '12px 14px', fontFamily: 'var(--font-family-mono)' }}>
          <span
            style={{
              display: 'inline-block',
              width: 7,
              height: 15,
              background: 'var(--color-text-primary)',
            }}
          />
        </div>
      </div>
    </div>
  );
}
