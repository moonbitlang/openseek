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

export function AppShell() {
  useGlobalShortcuts();

  const { account, route, projects, sidebarOpen, setSidebarOpen, signIn, activeModal } = useApp();
  const { preferences } = usePreferences();

  const activeWorkspacePath = projects[0]?.path ?? '/workspace';
  const activeSessionId = route.kind === 'device_session' ? route.sessionId : null;

  return (
    <div
      data-theme={preferences.theme}
      style={{ fontSize: `${preferences.fontSize}px` }}
    >
      {/* Column 1: Left Sidebar */}
      {sidebarOpen && <Sidebar />}

      {/* Column 2: Main Content + Bottom Terminal Drawer */}
      <div>
        {route.kind === 'cloud' && !account ? (
          <main>
            <header>
              {!sidebarOpen && (
                <button type="button" onClick={() => setSidebarOpen(true)}>
                  Show sidebar
                </button>
              )}
              <h1>Chats</h1>
            </header>
            <section>
              <h2>Sign in to view conversations</h2>
              <button type="button" onClick={() => void signIn()}>
                Sign in
              </button>
              <aside aria-label="Download apps">
                <p>No packaged build is published on this server yet.</p>
                <a
                  href="https://github.com/moonbitlang/openseek/releases"
                  target="_blank"
                  rel="noreferrer"
                >
                  All releases on GitHub
                </a>
              </aside>
            </section>
          </main>
        ) : route.kind === 'not_found' ? (
          <main>
            <header>
              <h1>MoonBit 365</h1>
            </header>
            <p>This page address is invalid.</p>
          </main>
        ) : (
          <ChatPane sessionId={activeSessionId} />
        )}

        <TerminalDrawer />
      </div>

      {/* Column 3: Right Dock & Explorer */}
      <RightDock workspacePath={activeWorkspacePath} sessionId={activeSessionId} />

      {/* Global Modal Host */}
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
