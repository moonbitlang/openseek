import React, { useEffect, useState } from 'react';
import { useApp } from '../../state/AppContext';
import { useDock } from '../../state/DockContext';
import type { WorkspaceSettings } from '../../types/domain';
import { Modal, SegmentedControl, Switch } from '../ui/Primitives';

export function AddProjectModal() {
  const { client, addProject, closeModal } = useApp();
  const [currentPath, setCurrentPath] = useState('/Users/test');
  const [entries, setEntries] = useState<string[]>([]);
  const [newFolderName, setNewFolderName] = useState('');
  const [creatingFolder, setCreatingFolder] = useState(false);

  const browse = (dir: string) => {
    void client.browseDirectory(dir).then((res) => {
      setCurrentPath(res.current);
      setEntries(res.entries);
    });
  };

  useEffect(() => browse(currentPath), []); // eslint-disable-line react-hooks/exhaustive-deps

  return (
    <Modal
      title="Add a project"
      onClose={closeModal}
      footer={
        <>
          <span>Current folder: {currentPath}</span>
          <button type="button" onClick={closeModal}>
            Cancel
          </button>
          <button
            type="button"
            onClick={async () => {
              await addProject(currentPath);
              closeModal();
            }}
          >
            Add project
          </button>
        </>
      }
    >
      <div>
        <input
          aria-label="Edit current path"
          value={currentPath}
          onChange={(e) => setCurrentPath(e.target.value)}
          onKeyDown={(e) => e.key === 'Enter' && browse(currentPath)}
        />
        <button type="button" onClick={() => setCreatingFolder((v) => !v)}>
          + New folder
        </button>
      </div>

      {creatingFolder && (
        <form
          onSubmit={async (e) => {
            e.preventDefault();
            if (!newFolderName.trim()) return;
            const created = await client.createDirectory(currentPath, newFolderName.trim());
            setNewFolderName('');
            setCreatingFolder(false);
            browse(created);
          }}
        >
          <input
            placeholder="Folder name"
            value={newFolderName}
            onChange={(e) => setNewFolderName(e.target.value)}
          />
          <button type="submit">Create</button>
        </form>
      )}

      <ul>
        {entries.map((entry) => (
          <li key={entry}>
            <button
              type="button"
              onClick={() => browse(`${currentPath.replace(/\/$/, '')}/${entry}`)}
            >
              📁 {entry}
            </button>
          </li>
        ))}
      </ul>
    </Modal>
  );
}

export function WorkspaceSettingsModal({ workspacePath }: { workspacePath: string }) {
  const { client, closeModal } = useApp();
  const [settings, setSettings] = useState<WorkspaceSettings | null>(null);

  useEffect(() => {
    void client.getWorkspaceSettings(workspacePath).then(setSettings);
  }, [client, workspacePath]);

  const patch = async (next: Partial<WorkspaceSettings>) => {
    const updated = await client.updateWorkspaceSettings({ workspace: workspacePath, ...next });
    setSettings(updated);
  };

  return (
    <Modal title={`Workspace settings · ${workspacePath}`} onClose={closeModal}>
      {!settings ? (
        <p>Loading…</p>
      ) : (
        <div>
          <h3>Conversations</h3>
          <SegmentedControl<'local' | 'worktree'>
            label="New chats"
            value={settings.worktreeMode ? 'worktree' : 'local'}
            options={[
              { value: 'local', label: 'Local' },
              { value: 'worktree', label: 'Worktree' },
            ]}
            onChange={(mode) => void patch({ worktreeMode: mode === 'worktree' })}
          />

          <h3>Worktrees</h3>
          <label>
            Submodules in worktrees
            <Switch
              label="Submodules in worktrees"
              checked={settings.checkoutSubmodules}
              onChange={(checked) => void patch({ checkoutSubmodules: checked })}
            />
          </label>

          <label>
            Checkout timeout
            <select
              value={settings.submoduleCheckoutTimeoutSeconds}
              onChange={(e) =>
                void patch({
                  submoduleCheckoutTimeoutSeconds: Number(e.target.value) as 5 | 10 | 30 | 60,
                })
              }
            >
              <option value={5}>5s</option>
              <option value={10}>10s</option>
              <option value={30}>30s</option>
              <option value={60}>60s</option>
            </select>
          </label>
        </div>
      )}
    </Modal>
  );
}

export function ImportConversationModal({ workspacePath }: { workspacePath: string }) {
  const { client, activeDeviceId, navigate, refreshWorkspaceData, closeModal } = useApp();
  const [shareLink, setShareLink] = useState('');

  const finish = async (id: string) => {
    await refreshWorkspaceData();
    navigate({ kind: 'device_session', deviceId: activeDeviceId, sessionId: id });
    closeModal();
  };

  return (
    <Modal title="Import conversation" onClose={closeModal}>
      <div>
        <label>
          Import JSON file
          <input
            type="file"
            accept=".json"
            onChange={async (e) => {
              const file = e.target.files?.[0];
              if (!file) return;
              const summary = await client.importConversationFromJson(
                workspacePath,
                await file.text(),
              );
              await finish(summary.id);
            }}
          />
        </label>
      </div>
      <div>
        <input
          placeholder="OpenSeek share link"
          value={shareLink}
          onChange={(e) => setShareLink(e.target.value)}
        />
        <button
          type="button"
          disabled={!shareLink.trim()}
          onClick={async () => {
            const summary = await client.importConversationFromLink(workspacePath, shareLink.trim());
            await finish(summary.id);
          }}
        >
          Import link
        </button>
      </div>
    </Modal>
  );
}

export function ExportConversationModal({ sessionId }: { sessionId: string }) {
  const { client, closeModal } = useApp();
  const [shareUrl, setShareUrl] = useState<string | null>(null);

  return (
    <Modal title="Export conversation" onClose={closeModal}>
      <button
        type="button"
        onClick={async () => {
          await client.exportConversation(sessionId, 'download_html');
          closeModal();
        }}
      >
        Download (HTML)
      </button>
      <button
        type="button"
        onClick={async () => {
          const res = await client.exportConversation(sessionId, 'share_link');
          setShareUrl(res.url ?? null);
        }}
      >
        Share (HTML &amp; JSON with tool data, valid 7 days)
      </button>
      {shareUrl && <p>Share link: {shareUrl}</p>}
    </Modal>
  );
}

export function QuickOpenModal({
  mode,
  workspacePath,
}: {
  mode: 'files' | 'symbols';
  workspacePath: string;
}) {
  const { client, closeModal } = useApp();
  const { openTab } = useDock();
  const [query, setQuery] = useState('');
  const [files, setFiles] = useState<string[]>([]);
  const [symbols, setSymbols] = useState<Array<{ name: string; path: string; line: number }>>([]);

  useEffect(() => {
    if (mode === 'files') {
      void client.listFlatFiles(workspacePath).then(setFiles);
    } else {
      void client.searchSymbols(workspacePath, query).then(setSymbols);
    }
  }, [client, mode, workspacePath, query]);

  const filteredFiles = files.filter((f) => f.toLowerCase().includes(query.toLowerCase()));

  return (
    <Modal
      title={mode === 'files' ? 'Search workspace files' : 'Search workspace symbols'}
      onClose={closeModal}
    >
      <input
        autoFocus
        placeholder={mode === 'files' ? 'Type a file name…' : '# Symbol name…'}
        value={query}
        onChange={(e) => setQuery(e.target.value)}
      />
      <div role="listbox" aria-label={mode === 'files' ? 'Files' : 'Symbols'}>
        {mode === 'files'
          ? filteredFiles.map((file) => (
              <button
                key={file}
                type="button"
                role="option"
                onClick={() => {
                  openTab('files', { filePath: file, title: file.split('/').pop() });
                  closeModal();
                }}
              >
                {file}
              </button>
            ))
          : symbols.map((sym) => (
              <button
                key={`${sym.path}:${sym.name}:${sym.line}`}
                type="button"
                role="option"
                onClick={() => {
                  openTab('files', { filePath: sym.path, title: sym.path.split('/').pop() });
                  closeModal();
                }}
              >
                {sym.name} · {sym.path}:{sym.line}
              </button>
            ))}
      </div>
    </Modal>
  );
}
