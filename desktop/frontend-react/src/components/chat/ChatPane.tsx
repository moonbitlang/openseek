import React, { useEffect, useState } from 'react';
import { useApp } from '../../state/AppContext';
import { useConversations } from '../../state/ConversationsContext';
import {
  CloseIcon,
  ExportIcon,
  FolderIcon,
  ListIcon,
  PanelRightIcon,
  PixelMoonLogo,
  SidebarIcon,
  TargetIcon,
  TerminalIcon,
} from '../ui/Icons';
import { Composer } from './Composer';
import { Transcript } from './Transcript';

export function ChatPane({ sessionId }: { sessionId: string | null }) {
  const {
    projects,
    sessions,
    sidebarOpen,
    setSidebarOpen,
    rightPanelOpen,
    setRightPanelOpen,
    terminalOpen,
    setTerminalOpen,
    overviewVisible,
    setOverviewVisible,
    openModal,
  } = useApp();
  const { byId, loadConversation, updateStandingGoal } = useConversations();

  const [editingGoal, setEditingGoal] = useState(false);

  useEffect(() => {
    setEditingGoal(false);
    if (sessionId) void loadConversation(sessionId);
  }, [sessionId, loadConversation]);

  const summary = sessionId ? sessions.find((s) => s.id === sessionId) : null;
  const detail = sessionId ? byId[sessionId] : null;
  const project = summary?.projectPath
    ? projects.find((p) => p.path === summary.projectPath)
    : null;

  return (
    <main className="chat-pane">
      <header className="topbar">
        {!sidebarOpen && (
          <button
            type="button"
            className="btn-icon"
            aria-label="Show sidebar"
            onClick={() => setSidebarOpen(true)}
          >
            <SidebarIcon />
          </button>
        )}

        {sessionId && summary ? (
          <>
            <h1 className="topbar-title">
              {project && (
                <>
                  <FolderIcon size={15} />
                  <span className="topbar-workspace">{project.name} /</span>
                </>
              )}
              <span>{summary.title}</span>
            </h1>

            <span className="topbar-status">
              <span className="status-dot" />
              {detail?.status === 'running' ? 'Running' : 'Ready'}
            </span>

            <button
              type="button"
              className="btn-icon"
              aria-label="Export"
              title="Export"
              onClick={() => openModal({ kind: 'export_conversation', sessionId })}
            >
              <ExportIcon />
            </button>
            <button
              type="button"
              className="btn-icon"
              aria-label={terminalOpen ? 'Hide terminal (Ctrl+`)' : 'Show terminal (Ctrl+`)'}
              aria-pressed={terminalOpen}
              title="Toggle terminal (Ctrl+`)"
              onClick={() => setTerminalOpen((v) => !v)}
            >
              <TerminalIcon />
            </button>
            <button
              type="button"
              className="btn-icon"
              aria-label={overviewVisible ? 'Hide overview' : 'Show overview'}
              aria-pressed={overviewVisible}
              title="Toggle overview"
              onClick={() => setOverviewVisible((v) => !v)}
            >
              <ListIcon />
            </button>
            <button
              type="button"
              className="btn-icon"
              aria-label={rightPanelOpen ? 'Hide panel' : 'Show panel'}
              aria-pressed={rightPanelOpen}
              title="Toggle panel"
              onClick={() => setRightPanelOpen((v) => !v)}
            >
              <PanelRightIcon />
            </button>
          </>
        ) : (
          <>
            <h1 className="topbar-title">New chat</h1>
            <button
              type="button"
              className="btn-icon"
              aria-label={terminalOpen ? 'Hide terminal (Ctrl+`)' : 'Show terminal (Ctrl+`)'}
              aria-pressed={terminalOpen}
              title="Toggle terminal (Ctrl+`)"
              onClick={() => setTerminalOpen((v) => !v)}
            >
              <TerminalIcon />
            </button>
            <button
              type="button"
              className="btn-icon"
              aria-label={rightPanelOpen ? 'Hide panel' : 'Show panel'}
              aria-pressed={rightPanelOpen}
              title="Toggle panel"
              onClick={() => setRightPanelOpen((v) => !v)}
            >
              <PanelRightIcon />
            </button>
          </>
        )}
      </header>

      <section className="chat-scroll">
        {sessionId && detail ? (
          <Transcript sessionId={sessionId} entries={detail.entries} />
        ) : (
          <div className="empty-state">
            <PixelMoonLogo size={46} />
            <h2>What would you like to do?</h2>
          </div>
        )}
      </section>

      {sessionId && detail?.standingGoal && !editingGoal && (
        <div className="standing-goal-wrap">
          <div role="status" className="standing-goal-bar">
            <TargetIcon />
            <span className="standing-goal-text">Goal: {detail.standingGoal}</span>
            <button type="button" className="btn-outline" onClick={() => setEditingGoal(true)}>
              Edit
            </button>
            <button
              type="button"
              className="btn-outline"
              aria-label="Clear the standing goal"
              onClick={() => void updateStandingGoal(sessionId, null)}
            >
              <CloseIcon size={13} />
            </button>
          </div>
        </div>
      )}

      <Composer
        sessionId={sessionId}
        isRunning={detail?.status === 'running'}
        editingGoal={editingGoal}
        initialGoalText={detail?.standingGoal ?? ''}
        onCancelEditGoal={() => setEditingGoal(false)}
        onSubmitGoal={async (goal) => {
          if (!sessionId) return;
          await updateStandingGoal(sessionId, goal.trim() || null);
          setEditingGoal(false);
        }}
      />
    </main>
  );
}
