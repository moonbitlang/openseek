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
  TargetIcon,
  TerminalIcon,
} from '../ui/Icons';
import { Composer } from './Composer';
import { Transcript } from './Transcript';

export function ChatPane({ sessionId }: { sessionId: string | null }) {
  const {
    projects,
    sessions,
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
    <main>
      <header className="topbar">
        {sessionId && summary ? (
          <>
            {project && (
              <span className="topbar-workspace">
                <span className="icon">
                  <FolderIcon size={15} />
                </span>
                <span className="topbar-workspace-label">{project.name}</span>
                <span className="topbar-workspace-separator">/</span>
              </span>
            )}
            <h1 className="topbar-title">{summary.title}</h1>

            <span className="run-status">
              <span className="session-tray-status-dot online" />
              <span className="run-text">
                {detail?.status === 'running' ? 'Running' : 'Ready'}
              </span>
            </span>

            <button
              type="button"
              className="panel-toggle"
              aria-label="Export"
              title="Export"
              onClick={() => openModal({ kind: 'export_conversation', sessionId })}
            >
              <span className="icon">
                <ExportIcon />
              </span>
            </button>

            <button
              type="button"
              className={`panel-toggle${terminalOpen ? ' active' : ''}`}
              aria-label={terminalOpen ? 'Hide terminal (Ctrl+`)' : 'Show terminal (Ctrl+`)'}
              aria-pressed={terminalOpen}
              title="Toggle terminal (Ctrl+`)"
              onClick={() => setTerminalOpen((v) => !v)}
            >
              <span className="icon">
                <TerminalIcon />
              </span>
            </button>

            <button
              type="button"
              className={`panel-toggle${overviewVisible ? ' active' : ''}`}
              aria-label={overviewVisible ? 'Hide overview' : 'Show overview'}
              aria-pressed={overviewVisible}
              title="Toggle overview"
              onClick={() => setOverviewVisible((v) => !v)}
            >
              <span className="icon">
                <ListIcon />
              </span>
            </button>

            {!rightPanelOpen && (
              <button
                type="button"
                className="panel-toggle"
                aria-label="Show panel"
                title="Show panel (⌘⇧B)"
                onClick={() => setRightPanelOpen(true)}
              >
                <span className="icon">
                  <PanelRightIcon />
                </span>
              </button>
            )}
          </>
        ) : (
          <>
            <h1 className="topbar-title">New chat</h1>
            <button
              type="button"
              className={`panel-toggle${terminalOpen ? ' active' : ''}`}
              aria-label={terminalOpen ? 'Hide terminal (Ctrl+`)' : 'Show terminal (Ctrl+`)'}
              aria-pressed={terminalOpen}
              title="Toggle terminal (Ctrl+`)"
              onClick={() => setTerminalOpen((v) => !v)}
            >
              <span className="icon">
                <TerminalIcon />
              </span>
            </button>
            {!rightPanelOpen && (
              <button
                type="button"
                className="panel-toggle"
                aria-label="Show panel"
                title="Show panel (⌘⇧B)"
                onClick={() => setRightPanelOpen(true)}
              >
                <span className="icon">
                  <PanelRightIcon />
                </span>
              </button>
            )}
          </>
        )}
      </header>

      <div className="transcript-stage">
        <div className="transcript">
          <div className="stream" id="stream">
            {sessionId && detail ? (
              <Transcript sessionId={sessionId} entries={detail.entries} />
            ) : (
              <div className="empty">
                <div className="empty-badge">
                  <PixelMoonLogo size={48} />
                </div>
                <div className="empty-title">What would you like to do?</div>
              </div>
            )}
          </div>
        </div>
      </div>

      <Composer
        sessionId={sessionId}
        isRunning={detail?.status === 'running'}
        standingGoal={detail?.standingGoal ?? null}
        editingGoal={editingGoal}
        onStartEditGoal={() => setEditingGoal(true)}
        onClearGoal={() => sessionId && void updateStandingGoal(sessionId, null)}
        onCancelEditGoal={() => setEditingGoal(false)}
        onSubmitGoal={async (goal) => {
          if (!sessionId) return;
          await updateStandingGoal(sessionId, goal.trim() || null);
          setEditingGoal(false);
        }}
        goalIcon={<TargetIcon />}
        clearGoalIcon={<CloseIcon size={13} />}
      />
    </main>
  );
}
