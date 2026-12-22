import React, { useEffect, useState } from 'react';
import { useApp } from '../../state/AppContext';
import { useConversations } from '../../state/ConversationsContext';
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

  // Ephemeral UI state: whether user is currently editing the standing goal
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
      {/* Top Header Bar */}
      <header>
        {!sidebarOpen && (
          <button type="button" onClick={() => setSidebarOpen(true)}>
            Show sidebar
          </button>
        )}

        {sessionId && summary ? (
          <>
            <h1>
              {project ? `${project.name} / ` : ''}
              {summary.title}
            </h1>
            <span>• {detail?.status === 'running' ? 'Running' : 'Ready'}</span>
            <button
              type="button"
              onClick={() => openModal({ kind: 'export_conversation', sessionId })}
            >
              Export
            </button>
            <button
              type="button"
              aria-pressed={overviewVisible}
              onClick={() => setOverviewVisible((v) => !v)}
            >
              {overviewVisible ? 'Hide overview' : 'Show overview'}
            </button>
          </>
        ) : (
          <h1>New chat</h1>
        )}

        <button type="button" onClick={() => setTerminalOpen((v) => !v)}>
          {terminalOpen ? 'Hide terminal (Ctrl+`)' : 'Show terminal (Ctrl+`)'}
        </button>
        <button type="button" onClick={() => setRightPanelOpen((v) => !v)}>
          {rightPanelOpen ? 'Hide panel' : 'Show panel'}
        </button>
      </header>

      {/* Body: Empty state or Transcript */}
      <section>
        {sessionId && detail ? (
          <Transcript sessionId={sessionId} entries={detail.entries} />
        ) : (
          <div>
            <h2>What would you like to do?</h2>
          </div>
        )}
      </section>

      {/* Standing Goal Bar (visible when set on an active session) */}
      {sessionId && detail?.standingGoal && !editingGoal && (
        <div role="status">
          <span>Goal: {detail.standingGoal}</span>
          <button type="button" onClick={() => setEditingGoal(true)}>
            Edit
          </button>
          <button
            type="button"
            aria-label="Clear the standing goal"
            onClick={() => void updateStandingGoal(sessionId, null)}
          >
            ×
          </button>
        </div>
      )}

      {/* Composer */}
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
