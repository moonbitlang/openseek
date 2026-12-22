import React, { useMemo, useState } from 'react';
import { useApp } from '../../state/AppContext';
import { useConversations } from '../../state/ConversationsContext';
import { usePreferences } from '../../state/PreferencesContext';
import type { Project, SessionSummary } from '../../types/domain';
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
    setSidebarOpen,
    openModal,
    signIn,
    signOut,
  } = useApp();
  const { updateComposerConfig } = useConversations();
  const { preferences } = usePreferences();

  // Local ephemeral UI state — lives inside Sidebar, not in global store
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
      {/* Top bar */}
      <header>
        <button type="button" aria-label="Hide sidebar" onClick={() => setSidebarOpen(false)}>
          Hide sidebar
        </button>
      </header>

      {/* Search + New */}
      <div>
        <input
          type="search"
          aria-label="Search conversations"
          placeholder="Search"
          value={searchQuery}
          onChange={(e) => setSearchQuery(e.target.value)}
        />
        {searchQuery && (
          <button type="button" aria-label="Clear search" onClick={() => setSearchQuery('')}>
            ×
          </button>
        )}
        <button type="button" disabled={isCloudUnauth} onClick={() => startNewChat()}>
          + New
        </button>
      </div>

      {/* Empty search feedback */}
      {searchQuery && liveSessions.length === 0 && (
        <p>
          No matching conversations
          {route.kind === 'cloud' ? ' · Searching titles only (Cloud)' : ''}
        </p>
      )}

      {/* Body: Overview vs Focus layout */}
      <nav>
        {preferences.sidebarLayout === 'overview' ? (
          <>
            <section>
              <button
                type="button"
                aria-expanded={projectsExpanded}
                onClick={() => setProjectsExpanded((v) => !v)}
              >
                Projects
              </button>
              {projectsExpanded &&
                projects.map((project) => (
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
            </section>

            <section>
              <button
                type="button"
                aria-expanded={conversationsExpanded}
                onClick={() => setConversationsExpanded((v) => !v)}
              >
                Conversations
              </button>
              {conversationsExpanded &&
                standaloneSessions.map((session) => (
                  <ConversationRow
                    key={session.id}
                    session={session}
                    active={session.id === activeSessionId}
                    onSelect={() =>
                      navigate({ kind: 'device_session', deviceId: activeDeviceId, sessionId: session.id })
                    }
                    onPin={(pinned) => void pinSession(session.id, pinned)}
                    onRename={(title) => void renameSession(session.id, title)}
                    onArchive={() => void archiveSession(session.id, true)}
                    onDelete={() => void deleteSession(session.id)}
                  />
                ))}
            </section>
          </>
        ) : (
          /* Focus layout: active workspace directly at top + Recent conversations */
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
            <section>
              <button
                type="button"
                aria-expanded={conversationsExpanded}
                onClick={() => setConversationsExpanded((v) => !v)}
              >
                Recent conversations
              </button>
              {conversationsExpanded &&
                liveSessions.map((session) => (
                  <ConversationRow
                    key={session.id}
                    session={session}
                    active={session.id === activeSessionId}
                    onSelect={() =>
                      navigate({ kind: 'device_session', deviceId: activeDeviceId, sessionId: session.id })
                    }
                    onPin={(pinned) => void pinSession(session.id, pinned)}
                    onRename={(title) => void renameSession(session.id, title)}
                    onArchive={() => void archiveSession(session.id, true)}
                    onDelete={() => void deleteSession(session.id)}
                  />
                ))}
            </section>
          </>
        )}
      </nav>

      {/* Footer */}
      <footer>
        <DropdownMenu triggerLabel={account ? account.login : 'Account'} items={accountMenuItems} />
        <button
          type="button"
          aria-label="Settings"
          onClick={() => openModal({ kind: 'settings', tab: 'general' })}
        >
          ⚙
        </button>
      </footer>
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
    <div>
      <div>
        <span>{project.name}</span>
        <small>
          {project.deviceName} · {project.connected ? 'Connected' : 'Offline'}
        </small>
        <DropdownMenu
          triggerLabel="⋮"
          items={[
            { id: 'import', label: 'Import conversation', onSelect: onOpenImport },
            { id: 'ws-settings', label: 'Workspace settings', onSelect: onOpenWorkspaceSettings },
            { id: 'detach', label: 'Detach project', danger: true, onSelect: onDetach },
          ]}
        />
        <button type="button" aria-label="New conversation in this project" onClick={onNewChat}>
          +
        </button>
      </div>
      <ul>
        {sessions.map((s) => (
          <li key={s.id}>
            <ConversationRow
              session={s}
              active={s.id === activeSessionId}
              onSelect={() => onSelectSession(s.id)}
              onPin={(pinned) => onPin(s.id, pinned)}
              onRename={(title) => onRename(s.id, title)}
              onArchive={() => onArchive(s.id)}
              onDelete={() => onDelete(s.id)}
            />
          </li>
        ))}
      </ul>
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
      <form
        onSubmit={(e) => {
          e.preventDefault();
          if (draftTitle.trim()) onRename(draftTitle.trim());
          setRenaming(false);
        }}
      >
        <input
          autoFocus
          value={draftTitle}
          onChange={(e) => setDraftTitle(e.target.value)}
          onBlur={() => setRenaming(false)}
        />
      </form>
    );
  }

  return (
    <div data-active={active ? 'true' : undefined}>
      <button type="button" onClick={onSelect}>
        {session.pinned && <span aria-label="Pinned">📌</span>}
        <span>{session.title}</span>
      </button>
      <DropdownMenu
        triggerLabel="⋮"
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
  );
}
