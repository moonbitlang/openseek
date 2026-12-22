import React from 'react';
import { useGlobalShortcuts } from '../hooks/useGlobalShortcuts';
import { useApp } from '../state/AppContext';
import { usePreferences } from '../state/PreferencesContext';
import { ChatPane } from './chat/ChatPane';
import { RightDock } from './dock/RightDock';
import { DownloadAppsModal, SettingsModal, ShortcutsModal } from './modals/SettingsModal';
import { ScheduledModal, SkillsModal } from './modals/SkillsAndSchedulesModals';
import {
  AddProjectModal,
  ExportConversationModal,
  ImportConversationModal,
  QuickOpenModal,
  WorkspaceSettingsModal,
} from './modals/WorkspaceModals';
import { Sidebar } from './sidebar/Sidebar';
import { TerminalDrawer } from './terminal/TerminalDrawer';
import { PixelMoonLogo, SidebarIcon } from './ui/Icons';

export function AppShell() {
  useGlobalShortcuts();

  const { account, route, projects, sidebarOpen, setSidebarOpen, signIn, activeModal } = useApp();
  const { preferences } = usePreferences();

  const activeWorkspacePath = projects[0]?.path ?? '/workspace';
  const activeSessionId = route.kind === 'device_session' ? route.sessionId : null;

  return (
    <div
      className="app-shell"
      data-theme={preferences.theme}
      style={{ fontSize: `${preferences.fontSize}px` }}
    >
      {sidebarOpen && <Sidebar />}

      <div className="app-center">
        {route.kind === 'cloud' && !account ? (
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
              <h1 className="topbar-title">Chats</h1>
            </header>
            <section className="chat-scroll">
              <div className="empty-state">
                <PixelMoonLogo />
                <h2>Sign in to view conversations</h2>
                <button type="button" className="btn-primary" onClick={() => void signIn()}>
                  Sign in
                </button>
              </div>
            </section>
          </main>
        ) : route.kind === 'not_found' ? (
          <main className="chat-pane">
            <header className="topbar">
              <h1 className="topbar-title">MoonBit 365</h1>
            </header>
            <section className="chat-scroll">
              <div className="empty-state">
                <p>This page address is invalid.</p>
              </div>
            </section>
          </main>
        ) : (
          <ChatPane sessionId={activeSessionId} />
        )}

        <TerminalDrawer />
      </div>

      <RightDock workspacePath={activeWorkspacePath} sessionId={activeSessionId} />

      {activeModal?.kind === 'settings' && <SettingsModal initialTab={activeModal.tab} />}
      {activeModal?.kind === 'shortcuts' && <ShortcutsModal />}
      {activeModal?.kind === 'download_apps' && <DownloadAppsModal />}
      {activeModal?.kind === 'add_project' && <AddProjectModal />}
      {activeModal?.kind === 'workspace_settings' && (
        <WorkspaceSettingsModal workspacePath={activeModal.workspacePath} />
      )}
      {activeModal?.kind === 'import_conversation' && (
        <ImportConversationModal workspacePath={activeModal.workspacePath} />
      )}
      {activeModal?.kind === 'export_conversation' && (
        <ExportConversationModal sessionId={activeModal.sessionId} />
      )}
      {activeModal?.kind === 'skills' && <SkillsModal />}
      {activeModal?.kind === 'scheduled' && <ScheduledModal />}
      {activeModal?.kind === 'quick_open_files' && (
        <QuickOpenModal mode="files" workspacePath={activeWorkspacePath} />
      )}
      {activeModal?.kind === 'quick_open_symbols' && (
        <QuickOpenModal mode="symbols" workspacePath={activeWorkspacePath} />
      )}
    </div>
  );
}
