import React from 'react';
import { useGlobalShortcuts } from '../hooks/useGlobalShortcuts';
import { useApp } from '../state/AppContext';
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

  const {
    account,
    route,
    projects,
    sidebarOpen,
    setSidebarOpen,
    rightPanelOpen,
    rightPanelExpanded,
    terminalOpen,
    terminalMaximized,
    signIn,
    activeModal,
  } = useApp();

  const activeWorkspacePath = projects[0]?.path ?? '/workspace';
  const activeSessionId = route.kind === 'device_session' ? route.sessionId : null;

  const contentClasses = [
    'content',
    rightPanelOpen ? 'panel-open' : '',
    rightPanelOpen && rightPanelExpanded ? 'panel-expanded' : '',
    terminalOpen ? 'terminal-open' : '',
    terminalOpen && terminalMaximized ? 'terminal-maximized' : '',
  ]
    .filter(Boolean)
    .join(' ');

  return (
    <div className={`app${sidebarOpen ? '' : ' sidebar-collapsed'}`}>
      {/* Fixed top-left sidebar toggle matching Desktop shell */}
      <button
        type="button"
        className="sidebar-toggle"
        aria-label={sidebarOpen ? 'Hide sidebar' : 'Show sidebar'}
        title={sidebarOpen ? 'Hide sidebar (⌘B)' : 'Show sidebar (⌘B)'}
        onClick={() => setSidebarOpen((v) => !v)}
      >
        <span className="icon">
          <SidebarIcon />
        </span>
      </button>

      {/* Column 1: Left Sidebar (kept mounted for smooth drawer transition) */}
      <Sidebar />

      {/* Column 2+3: Main Chat + Bottom Terminal + Right Dock */}
      <div className={contentClasses}>
        {route.kind === 'cloud' && !account ? (
          <main>
            <header className="topbar">
              <h1 className="topbar-title">Chats</h1>
            </header>
            <div className="transcript-stage">
              <div className="transcript">
                <div className="stream" id="stream">
                  <div className="empty">
                    <div className="empty-badge">
                      <PixelMoonLogo size={46} />
                    </div>
                    <div className="empty-title">Sign in to view conversations</div>
                    <button
                      type="button"
                      className="button primary"
                      onClick={() => void signIn()}
                    >
                      Sign in
                    </button>
                  </div>
                </div>
              </div>
            </div>
          </main>
        ) : route.kind === 'not_found' ? (
          <main>
            <header className="topbar">
              <h1 className="topbar-title">MoonBit 365</h1>
            </header>
            <div className="transcript-stage">
              <div className="transcript">
                <div className="stream" id="stream">
                  <div className="empty">
                    <div className="empty-detail">This page address is invalid.</div>
                  </div>
                </div>
              </div>
            </div>
          </main>
        ) : (
          <ChatPane sessionId={activeSessionId} />
        )}

        <TerminalDrawer />

        <RightDock workspacePath={activeWorkspacePath} sessionId={activeSessionId} />
      </div>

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
