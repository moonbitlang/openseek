import React, { useMemo, useState } from 'react';
import { useApp } from '../../state/AppContext';
import { useConversations } from '../../state/ConversationsContext';
import { usePreferences } from '../../state/PreferencesContext';
import type { Project, SessionSummary } from '../../types/domain';
import {
  AccountIcon,
  ChevronDownIcon,
  CloseIcon,
  FolderIcon,
  MoreIcon,
  PlusIcon,
  SearchIcon,
  SettingsIcon,
} from '../ui/Icons';
import { DropdownMenu } from '../ui/Primitives';

export function Sidebar() {
  const {
    account,
    route,
    activeDeviceId,
    navigate,
    projects,
    sessions,
    detachProject,
    pinSession,
    renameSession,
    archiveSession,
    deleteSession,
    openModal,
    signIn,
    signOut,
  } = useApp();
  const { updateComposerConfig } = useConversations();
  const { preferences } = usePreferences();

  const [searchQuery, setSearchQuery] = useState('');
  const [projectsExpanded, setProjectsExpanded] = useState(true);
  const [conversationsExpanded, setConversationsExpanded] = useState(true);

  const isCloudUnauth = route.kind === 'cloud' && !account;
  const activeSessionId = route.kind === 'device_session' ? route.sessionId : null;

  const liveSessions = useMemo(() => {
    const q = searchQuery.trim().toLowerCase();
    return sessions
      .filter((s) => !s.archived)
      .filter((s) => (!q ? true : s.title.toLowerCase().includes(q)))
      .sort((a, b) => Number(b.pinned) - Number(a.pinned) || b.updatedAtMs - a.updatedAtMs);
  }, [sessions, searchQuery]);

  const standaloneSessions = useMemo(
    () => liveSessions.filter((s) => !s.projectPath),
    [liveSessions],
  );

  const startNewChat = (projectPath?: string) => {
    if (projectPath) updateComposerConfig({ projectPath });
    navigate({ kind: 'device_new_chat', deviceId: activeDeviceId });
  };

  const accountMenuItems = isCloudUnauth
    ? [
        { id: 'settings', label: 'Settings', onSelect: () => openModal({ kind: 'settings', tab: 'general' }) },
        { id: 'download', label: 'Download apps', onSelect: () => openModal({ kind: 'download_apps' }) },
        { id: 'signin', label: 'Sign in', onSelect: () => void signIn() },
      ]
    : [
        { id: 'settings', label: 'Settings', onSelect: () => openModal({ kind: 'settings', tab: 'general' }) },
        { id: 'skills', label: 'Skills', onSelect: () => openModal({ kind: 'skills' }) },
        { id: 'scheduled', label: 'Scheduled', onSelect: () => openModal({ kind: 'scheduled' }) },
        account
          ? { id: 'signout', label: `Sign out (${account.login})`, onSelect: () => void signOut() }
          : { id: 'signin', label: 'Sign in', onSelect: () => void signIn() },
      ];

  return (
    <aside aria-label="Sidebar">
      {/* Row 1: Header (reserves fixed top-left sidebar-toggle slot) */}
      <div className="sidebar-header" />

      {/* Row 2: Search + New */}
      <div className="sidebar-tools">
        <div className="sidebar-list-tools">
          <div
            className="sidebar-search"
            style={{
              display: 'flex',
              alignItems: 'center',
              gap: 'var(--space-3)',
              padding: '0 var(--space-4)',
              minHeight: '2.1em',
              borderRadius: 'var(--radius-control)',
              background: 'var(--color-bg-subtle)',
            }}
          >
            <span className="icon" style={{ '--icon-size': 'var(--icon-sm)', color: 'var(--color-text-muted)' } as React.CSSProperties}>
              <SearchIcon size={13} />
            </span>
            <input
              type="search"
              aria-label="Search conversations"
              placeholder="Search"
              style={{ border: 0, padding: 0, width: '100%', fontSize: 'var(--font-size-sm)' }}
              value={searchQuery}
              onChange={(e) => setSearchQuery(e.target.value)}
            />
            {searchQuery && (
              <button
                type="button"
                className="sidebar-search-clear icon-button"
                aria-label="Clear search"
                onClick={() => setSearchQuery('')}
              >
                <span className="icon">
                  <CloseIcon size={12} />
                </span>
              </button>
            )}
          </div>

          <button
            type="button"
            className="sidebar-button sidebar-tool-button"
            disabled={isCloudUnauth}
            onClick={() => startNewChat()}
          >
            <span className="icon sidebar-icon" style={{ '--icon-size': 'var(--icon-md)' } as React.CSSProperties}>
              <PlusIcon size={15} />
            </span>
            <span className="ellipsis-label">New</span>
          </button>
        </div>
      </div>

      {/* Row 3: Scrollable Projects & Conversations */}
      <div className="sidebar-main">
        <div className="sidebar-list sidebar-work-list">
          {searchQuery && liveSessions.length === 0 && (
            <div className="sidebar-search-status">
              <div className="sidebar-notice" style={{ padding: '4px 8px', fontSize: 'var(--font-size-xs)', color: 'var(--color-text-muted)' }}>
                No matching conversations
                {route.kind === 'cloud' ? ' · Searching titles only (Cloud)' : ''}
              </div>
            </div>
          )}

          {preferences.sidebarLayout === 'overview' ? (
            <>
              <div className="sidebar-section">
                <div className="sidebar-section-heading">
                  <button
                    type="button"
                    className="sidebar-section-toggle"
                    aria-expanded={projectsExpanded}
                    style={{
                      display: 'inline-flex',
                      alignItems: 'center',
                      gap: 'var(--space-2)',
                      padding: '4px var(--space-3)',
                      fontSize: 'var(--font-size-sm)',
                      fontWeight: 500,
                      color: 'inherit',
                    }}
                    onClick={() => setProjectsExpanded((v) => !v)}
                  >
                    <span>Projects</span>
                    <span className="icon workspace-chevron" style={{ '--icon-size': 'var(--icon-xs)' } as React.CSSProperties}>
                      <ChevronDownIcon size={11} />
                    </span>
                  </button>
                </div>

                {projectsExpanded && (
                  <div className="sidebar-section-entries">
                    {projects.map((project) => (
                      <ProjectGroup
                        key={project.path}
                        project={project}
                        sessions={liveSessions.filter((s) => s.projectPath === project.path)}
                        activeSessionId={activeSessionId}
                        onNewChat={() => startNewChat(project.path)}
                        onSelectSession={(id) =>
                          navigate({ kind: 'device_session', deviceId: project.deviceId, sessionId: id })
                        }
                        onOpenWorkspaceSettings={() =>
                          openModal({ kind: 'workspace_settings', workspacePath: project.path })
                        }
                        onOpenImport={() =>
                          openModal({ kind: 'import_conversation', workspacePath: project.path })
                        }
                        onDetach={() => void detachProject(project.path)}
                        onPin={(id, pinned) => void pinSession(id, pinned)}
                        onRename={(id, title) => void renameSession(id, title)}
                        onArchive={(id) => void archiveSession(id, true)}
                        onDelete={(id) => void deleteSession(id)}
                      />
                    ))}
                  </div>
                )}
              </div>

              <div className="sidebar-section">
                <div className="sidebar-section-heading">
                  <button
                    type="button"
                    className="sidebar-section-toggle"
                    aria-expanded={conversationsExpanded}
                    style={{
                      display: 'inline-flex',
                      alignItems: 'center',
                      gap: 'var(--space-2)',
                      padding: '4px var(--space-3)',
                      fontSize: 'var(--font-size-sm)',
                      fontWeight: 500,
                      color: 'inherit',
                    }}
                    onClick={() => setConversationsExpanded((v) => !v)}
                  >
                    <span>Conversations</span>
                    <span className="icon workspace-chevron" style={{ '--icon-size': 'var(--icon-xs)' } as React.CSSProperties}>
                      <ChevronDownIcon size={11} />
                    </span>
                  </button>
                </div>

                {conversationsExpanded && (
                  <div className="sidebar-section-entries">
                    {standaloneSessions.map((session) => (
                      <ConversationRow
                        key={session.id}
                        session={session}
                        active={session.id === activeSessionId}
                        onSelect={() =>
                          navigate({
                            kind: 'device_session',
                            deviceId: activeDeviceId,
                            sessionId: session.id,
                          })
                        }
                        onPin={(pinned) => void pinSession(session.id, pinned)}
                        onRename={(title) => void renameSession(session.id, title)}
                        onArchive={() => void archiveSession(session.id, true)}
                        onDelete={() => void deleteSession(session.id)}
                      />
                    ))}
                  </div>
                )}
              </div>
            </>
          ) : (
            <>
              {projects[0] && (
                <ProjectGroup
                  project={projects[0]}
                  sessions={liveSessions.filter((s) => s.projectPath === projects[0].path)}
                  activeSessionId={activeSessionId}
                  onNewChat={() => startNewChat(projects[0].path)}
                  onSelectSession={(id) =>
                    navigate({ kind: 'device_session', deviceId: projects[0].deviceId, sessionId: id })
                  }
                  onOpenWorkspaceSettings={() =>
                    openModal({ kind: 'workspace_settings', workspacePath: projects[0].path })
                  }
                  onOpenImport={() =>
                    openModal({ kind: 'import_conversation', workspacePath: projects[0].path })
                  }
                  onDetach={() => void detachProject(projects[0].path)}
                  onPin={(id, pinned) => void pinSession(id, pinned)}
                  onRename={(id, title) => void renameSession(id, title)}
                  onArchive={(id) => void archiveSession(id, true)}
                  onDelete={(id) => void deleteSession(id)}
                />
              )}
              <div className="sidebar-section">
                <div className="sidebar-section-heading">
                  <button
                    type="button"
                    className="sidebar-section-toggle"
                    aria-expanded={conversationsExpanded}
                    style={{
                      display: 'inline-flex',
                      alignItems: 'center',
                      gap: 'var(--space-2)',
                      padding: '4px var(--space-3)',
                      fontSize: 'var(--font-size-sm)',
                      fontWeight: 500,
                      color: 'inherit',
                    }}
                    onClick={() => setConversationsExpanded((v) => !v)}
                  >
                    <span>Recent conversations</span>
                    <span className="icon workspace-chevron" style={{ '--icon-size': 'var(--icon-xs)' } as React.CSSProperties}>
                      <ChevronDownIcon size={11} />
                    </span>
                  </button>
                </div>
                {conversationsExpanded && (
                  <div className="sidebar-section-entries">
                    {liveSessions.map((session) => (
                      <ConversationRow
                        key={session.id}
                        session={session}
                        active={session.id === activeSessionId}
                        onSelect={() =>
                          navigate({
                            kind: 'device_session',
                            deviceId: activeDeviceId,
                            sessionId: session.id,
                          })
                        }
                        onPin={(pinned) => void pinSession(session.id, pinned)}
                        onRename={(title) => void renameSession(session.id, title)}
                        onArchive={() => void archiveSession(session.id, true)}
                        onDelete={() => void deleteSession(session.id)}
                      />
                    ))}
                  </div>
                )}
              </div>
            </>
          )}
        </div>
      </div>

      {/* Row 4: Footer */}
      <div className="sidebar-footer">
        <div className="sidebar-account-control">
          <DropdownMenu
            direction="up"
            triggerClassName="ghost-control"
            triggerLabel={
              <span style={{ display: 'inline-flex', alignItems: 'center', gap: 'var(--space-3)', padding: '4px var(--space-3)' }}>
                <span className="icon" style={{ '--icon-size': 'var(--icon-md)', color: 'var(--color-text-muted)' } as React.CSSProperties}>
                  <AccountIcon size={16} />
                </span>
                <span className="sidebar-label">{account ? account.login : 'Account'}</span>
                <span className="icon" style={{ '--icon-size': 'var(--icon-xs)', color: 'var(--color-text-muted)' } as React.CSSProperties}>
                  <ChevronDownIcon size={11} />
                </span>
              </span>
            }
            items={accountMenuItems}
          />
        </div>

        <button
          type="button"
          className="icon-button sidebar-settings"
          aria-label="Settings"
          title="Settings (⌘.)"
          onClick={() => openModal({ kind: 'settings', tab: 'general' })}
        >
          <span className="icon">
            <SettingsIcon size={16} />
          </span>
        </button>
      </div>
    </aside>
  );
}

function ProjectGroup({
  project,
  sessions,
  activeSessionId,
  onNewChat,
  onSelectSession,
  onOpenWorkspaceSettings,
  onOpenImport,
  onDetach,
  onPin,
  onRename,
  onArchive,
  onDelete,
}: {
  project: Project;
  sessions: SessionSummary[];
  activeSessionId: string | null;
  onNewChat: () => void;
  onSelectSession: (id: string) => void;
  onOpenWorkspaceSettings: () => void;
  onOpenImport: () => void;
  onDetach: () => void;
  onPin: (id: string, pinned: boolean) => void;
  onRename: (id: string, title: string) => void;
  onArchive: (id: string) => void;
  onDelete: (id: string) => void;
}) {
  return (
    <div className="sidebar-project">
      <div
        className="workspace-row"
        style={{
          display: 'flex',
          alignItems: 'center',
          gap: 'var(--space-2)',
          padding: '4px var(--space-3)',
          borderRadius: 'var(--radius-control)',
        }}
      >
        <span className="workspace-lead-icon icon">
          <FolderIcon size={14} />
        </span>
        <span className="ellipsis-label" style={{ fontSize: 'var(--font-size-sm)', fontWeight: 500, color: 'var(--color-text-primary)' }}>
          {project.name}
        </span>
        <span className="icon" style={{ '--icon-size': 'var(--icon-xs)', color: 'var(--color-text-muted)' } as React.CSSProperties}>
          <ChevronDownIcon size={11} />
        </span>
        <span className="conversation-host" style={{ marginLeft: 'auto' }} title={project.deviceName}>
          {project.deviceName}
        </span>
        <span
          className={`session-tray-status-dot ${project.connected ? 'online' : 'offline'}`}
          title={project.connected ? 'Connected' : 'Offline'}
        />
        <DropdownMenu
          align="right"
          triggerClassName="row-archive workspace-menu-button"
          triggerLabel={<MoreIcon />}
          items={[
            { id: 'import', label: 'Import conversation', onSelect: onOpenImport },
            { id: 'ws-settings', label: 'Workspace settings', onSelect: onOpenWorkspaceSettings },
            { id: 'detach', label: 'Detach project', danger: true, onSelect: onDetach },
          ]}
        />
        <button
          type="button"
          className="row-archive"
          aria-label="New conversation in this project"
          onClick={onNewChat}
        >
          <PlusIcon size={13} />
        </button>
      </div>

      <div className="sidebar-conversation-list">
        {sessions.map((s) => (
          <ConversationRow
            key={s.id}
            session={s}
            active={s.id === activeSessionId}
            onSelect={() => onSelectSession(s.id)}
            onPin={(pinned) => onPin(s.id, pinned)}
            onRename={(title) => onRename(s.id, title)}
            onArchive={() => onArchive(s.id)}
            onDelete={() => onDelete(s.id)}
          />
        ))}
      </div>
    </div>
  );
}

function ConversationRow({
  session,
  active,
  onSelect,
  onPin,
  onRename,
  onArchive,
  onDelete,
}: {
  session: SessionSummary;
  active: boolean;
  onSelect: () => void;
  onPin: (pinned: boolean) => void;
  onRename: (title: string) => void;
  onArchive: () => void;
  onDelete: () => void;
}) {
  const [renaming, setRenaming] = useState(false);
  const [draftTitle, setDraftTitle] = useState(session.title);

  if (renaming) {
    return (
      <div className="sidebar-conversation">
        <form
          onSubmit={(e) => {
            e.preventDefault();
            if (draftTitle.trim()) onRename(draftTitle.trim());
            setRenaming(false);
          }}
        >
          <input
            type="text"
            className="field-surface"
            style={{ width: '100%', padding: '3px 8px', fontSize: 'var(--font-size-sm)' }}
            autoFocus
            value={draftTitle}
            onChange={(e) => setDraftTitle(e.target.value)}
            onBlur={() => setRenaming(false)}
          />
        </form>
      </div>
    );
  }

  return (
    <div className="sidebar-conversation">
      <div className={`conversation-row${active ? ' active' : ''}`} onClick={onSelect}>
        <button
          type="button"
          className="conversation-open ellipsis-label"
          style={{
            flex: 1,
            minWidth: 0,
            textAlign: 'left',
            padding: 0,
            border: 0,
            background: 'transparent',
            color: 'inherit',
          }}
        >
          {session.pinned ? '📌 ' : ''}
          {session.title}
        </button>

        <div className="row-trailing" onClick={(e) => e.stopPropagation()}>
          <div className="row-status" />
          <div className="row-actions">
            <DropdownMenu
              align="right"
              triggerClassName="row-archive row-menu-button"
              triggerLabel={<MoreIcon />}
              items={[
                { id: 'pin', label: session.pinned ? 'Unpin' : 'Pin', onSelect: () => onPin(!session.pinned) },
                {
                  id: 'rename',
                  label: 'Rename…',
                  onSelect: () => {
                    setDraftTitle(session.title);
                    setRenaming(true);
                  },
                },
                { id: 'archive', label: 'Archive', onSelect: onArchive },
                { id: 'delete', label: 'Delete…', danger: true, onSelect: onDelete },
              ]}
            />
          </div>
        </div>
      </div>
    </div>
  );
}
