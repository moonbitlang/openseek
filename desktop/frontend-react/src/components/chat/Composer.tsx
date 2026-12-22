import React, { useEffect, useMemo, useRef, useState } from 'react';
import { useApp } from '../../state/AppContext';
import { useConversations } from '../../state/ConversationsContext';
import type { ApprovalMode, ReasoningEffort, WorkspaceMode } from '../../types/domain';
import { ChevronDownIcon, FolderIcon, LaptopIcon, PlusIcon } from '../ui/Icons';
import { DropdownMenu } from '../ui/Primitives';

const SLASH_COMMANDS = [
  '/compact',
  '/goal',
  '/ultrareview',
  '/simplify',
  '/shrink',
  '/dream',
  '/feedback',
  '/model',
  '/effort',
  '/permissions',
] as const;

const MODELS = [
  { id: 'deepseek-flash', label: 'DeepSeek Flash' },
  { id: 'deepseek-pro', label: 'DeepSeek Pro' },
];

type AutocompleteTrigger = null | { kind: 'slash' | 'file' | 'symbol'; query: string };

function detectTrigger(text: string): AutocompleteTrigger {
  const token = text.split(/\s/).pop() ?? '';
  if (token.startsWith('/')) return { kind: 'slash', query: token.slice(1) };
  if (token.startsWith('@')) return { kind: 'file', query: token.slice(1) };
  if (token.startsWith('#')) return { kind: 'symbol', query: token.slice(1) };
  return null;
}

export function Composer({
  sessionId,
  isRunning,
  standingGoal,
  editingGoal,
  onStartEditGoal,
  onClearGoal,
  onCancelEditGoal,
  onSubmitGoal,
  goalIcon,
  clearGoalIcon,
}: {
  sessionId: string | null;
  isRunning: boolean;
  standingGoal: string | null;
  editingGoal: boolean;
  onStartEditGoal: () => void;
  onClearGoal: () => void;
  onCancelEditGoal: () => void;
  onSubmitGoal: (goal: string) => Promise<void>;
  goalIcon: React.ReactNode;
  clearGoalIcon: React.ReactNode;
}) {
  const { client, account, projects, openModal } = useApp();
  const { composerConfig, updateComposerConfig, sendPrompt, cancelTurn } = useConversations();

  const [text, setText] = useState('');
  const [attachments, setAttachments] = useState<File[]>([]);
  const [fileCandidates, setFileCandidates] = useState<string[]>([]);
  const [symbolCandidates, setSymbolCandidates] = useState<Array<{ name: string; path: string }>>([]);
  const fileInputRef = useRef<HTMLInputElement>(null);

  useEffect(() => {
    if (editingGoal) setText(standingGoal ?? '');
  }, [editingGoal, standingGoal]);

  const trigger = useMemo(() => (editingGoal ? null : detectTrigger(text)), [text, editingGoal]);

  useEffect(() => {
    const ws = composerConfig.projectPath ?? projects[0]?.path;
    if (!trigger || !ws) return;
    if (trigger.kind === 'file') {
      void client.listFlatFiles(ws).then(setFileCandidates);
    } else if (trigger.kind === 'symbol') {
      void client.searchSymbols(ws, trigger.query).then(setSymbolCandidates);
    }
  }, [trigger, client, composerConfig.projectPath, projects]);

  const applyCompletion = (replacement: string) => {
    const parts = text.split(/(\s+)/);
    parts[parts.length - 1] = replacement + ' ';
    setText(parts.join(''));
  };

  const handleSubmit = async () => {
    if (editingGoal) {
      await onSubmitGoal(text);
      setText('');
      return;
    }
    if (!text.trim() && attachments.length === 0) return;
    const toSend = text;
    const files = attachments;
    setText('');
    setAttachments([]);
    await sendPrompt(sessionId, toSend, files);
  };

  const selectedProject = projects.find((p) => p.path === composerConfig.projectPath);

  return (
    <div className="composer" aria-label="Composer">
      {/* Standing goal bar / editing banner inside .composer-context */}
      <div className="composer-context">
        {sessionId && standingGoal && !editingGoal && (
          <div
            role="status"
            style={{
              display: 'flex',
              alignItems: 'center',
              gap: 'var(--space-4)',
              width: '100%',
              maxWidth: 'var(--conversation-width)',
              margin: '0 auto var(--space-3)',
              padding: 'var(--space-4) var(--space-5)',
              border: '1px solid var(--color-border)',
              borderRadius: 'var(--radius-surface)',
              background: 'var(--color-bg-canvas)',
            }}
          >
            <span className="icon" style={{ '--icon-size': 'var(--icon-md)', color: 'var(--color-text-muted)' } as React.CSSProperties}>
              {goalIcon}
            </span>
            <span style={{ flex: 1, minWidth: 0, fontSize: 'var(--font-size-sm)' }}>
              Goal: {standingGoal}
            </span>
            <button type="button" className="composer-notice-btn" onClick={onStartEditGoal}>
              Edit
            </button>
            <button
              type="button"
              className="composer-notice-btn"
              aria-label="Clear the standing goal"
              onClick={onClearGoal}
            >
              {clearGoalIcon}
            </button>
          </div>
        )}

        {editingGoal && (
          <div
            style={{
              display: 'flex',
              alignItems: 'center',
              justifyContent: 'space-between',
              maxWidth: 'var(--conversation-width)',
              margin: '0 auto var(--space-2)',
              padding: 'var(--space-2) var(--space-4)',
              borderRadius: 'var(--radius-control)',
              background: 'var(--color-accent-soft)',
              color: 'var(--color-accent)',
              fontSize: 'var(--font-size-sm)',
            }}
          >
            <span>You&apos;re editing this conversation&apos;s standing goal.</span>
            <button type="button" className="ghost-control" onClick={onCancelEditGoal}>
              Cancel (Esc)
            </button>
          </div>
        )}
      </div>

      {/* New-session 3-menu launcher bar (.session-tray-bar) */}
      {sessionId === null && !editingGoal && (
        <div className="session-tray-bar">
          <div className="session-tray-menu-slot">
            <DropdownMenu
              direction="up"
              triggerClassName="ghost-control session-tray-pill"
              triggerLabel={
                <span style={{ display: 'inline-flex', alignItems: 'center', gap: 6, fontSize: 'var(--font-size-sm)' }}>
                  <span className="icon" style={{ '--icon-size': 'var(--icon-sm)' } as React.CSSProperties}>
                    <LaptopIcon size={14} />
                  </span>
                  <span>{composerConfig.environment === 'local' ? 'Local MacBook Pro' : 'Cloud'}</span>
                  <ChevronDownIcon size={11} />
                </span>
              }
              items={[
                {
                  id: 'local',
                  label: 'This computer',
                  description: 'Runs on this machine',
                  onSelect: () => updateComposerConfig({ environment: 'local' }),
                },
                {
                  id: 'cloud',
                  label: 'Cloud',
                  description: account ? 'Run in Cloud' : 'Sign in to run in Cloud',
                  disabled: !account,
                  onSelect: () => updateComposerConfig({ environment: 'cloud' }),
                },
              ]}
            />
          </div>

          <div className="session-tray-menu-slot">
            <DropdownMenu
              direction="up"
              triggerClassName="ghost-control session-tray-pill"
              triggerLabel={
                <span style={{ display: 'inline-flex', alignItems: 'center', gap: 6, fontSize: 'var(--font-size-sm)' }}>
                  <span className="icon" style={{ '--icon-size': 'var(--icon-sm)' } as React.CSSProperties}>
                    <FolderIcon size={14} />
                  </span>
                  <span>{selectedProject ? selectedProject.name : 'Choose project'}</span>
                  <ChevronDownIcon size={11} />
                </span>
              }
              items={[
                ...projects.map((p) => ({
                  id: p.path,
                  label: p.name,
                  description: p.path,
                  onSelect: () => updateComposerConfig({ projectPath: p.path }),
                })),
                {
                  id: 'new-project',
                  label: 'New Project…',
                  onSelect: () => openModal({ kind: 'add_project' }),
                },
              ]}
            />
          </div>

          <div className="session-tray-menu-slot">
            <DropdownMenu
              direction="up"
              triggerClassName="ghost-control session-tray-pill"
              triggerLabel={
                <span style={{ display: 'inline-flex', alignItems: 'center', gap: 6, fontSize: 'var(--font-size-sm)' }}>
                  <span className="icon" style={{ '--icon-size': 'var(--icon-sm)' } as React.CSSProperties}>
                    <FolderIcon size={14} />
                  </span>
                  <span>{composerConfig.workspaceMode === 'local' ? 'Local' : 'New worktree'}</span>
                  <ChevronDownIcon size={11} />
                </span>
              }
              items={[
                {
                  id: 'local',
                  label: 'Local',
                  description: 'Modify the current checkout directly',
                  onSelect: () => updateComposerConfig({ workspaceMode: 'local' as WorkspaceMode }),
                },
                {
                  id: 'worktree',
                  label: 'New worktree',
                  description: 'Isolated Git worktree for this session',
                  onSelect: () => updateComposerConfig({ workspaceMode: 'worktree' as WorkspaceMode }),
                },
              ]}
            />
          </div>
        </div>
      )}

      {/* Main Composer Card (.composer-inner) */}
      <div className="composer-inner">
        {trigger && (
          <div role="listbox" aria-label="Autocomplete suggestions" className="completion-menu menu-surface">
            <div className="completion-list">
              {trigger.kind === 'slash' &&
                SLASH_COMMANDS.filter((c) => c.slice(1).includes(trigger.query)).map((cmd) => (
                  <button
                    key={cmd}
                    type="button"
                    role="option"
                    className="completion-item menu-option"
                    onClick={() => applyCompletion(cmd)}
                  >
                    <span className="completion-label">{cmd}</span>
                  </button>
                ))}
              {trigger.kind === 'file' &&
                fileCandidates
                  .filter((f) => f.toLowerCase().includes(trigger.query.toLowerCase()))
                  .map((f) => (
                    <button
                      key={f}
                      type="button"
                      role="option"
                      className="completion-item menu-option"
                      onClick={() => applyCompletion(`@${f}`)}
                    >
                      <span className="completion-label">{f.split('/').pop()}</span>
                      <span className="completion-detail">{f}</span>
                    </button>
                  ))}
              {trigger.kind === 'symbol' &&
                symbolCandidates.map((s) => (
                  <button
                    key={`${s.path}:${s.name}`}
                    type="button"
                    role="option"
                    className="completion-item menu-option"
                    onClick={() => applyCompletion(`#${s.name}`)}
                  >
                    <span className="completion-label">{s.name}</span>
                    <span className="completion-detail">{s.path}</span>
                  </button>
                ))}
            </div>
          </div>
        )}

        <div className="composer-add">
          <input
            ref={fileInputRef}
            type="file"
            multiple
            hidden
            onChange={(e) => {
              if (e.target.files) setAttachments((prev) => [...prev, ...Array.from(e.target.files!)]);
            }}
          />
          {!editingGoal && (
            <button
              type="button"
              className="icon-button"
              aria-label="Attach files"
              onClick={() => fileInputRef.current?.click()}
            >
              <span className="icon">
                <PlusIcon size={16} />
              </span>
            </button>
          )}
        </div>

        <div className="composer-input">
          <textarea
            rows={1}
            aria-label={editingGoal ? 'Standing goal' : 'Ask MoonBit 365'}
            placeholder={
              editingGoal
                ? 'Standing goal for this chat, Enter to set, Esc to cancel.'
                : 'Ask MoonBit 365'
            }
            style={{
              width: '100%',
              border: 0,
              resize: 'none',
              minHeight: 'var(--composer-control-size)',
              padding: '0.45rem 0.25rem',
              lineHeight: 'var(--line-height-normal)',
            }}
            value={text}
            onChange={(e) => setText(e.target.value)}
            onKeyDown={(e) => {
              if (e.key === 'Escape' && editingGoal) {
                e.preventDefault();
                onCancelEditGoal();
              } else if (e.key === 'Enter' && !e.shiftKey) {
                e.preventDefault();
                void handleSubmit();
              }
            }}
          />
        </div>

        <div className="composer-actions">
          {isRunning && sessionId ? (
            <button type="button" className="button stop-button" onClick={() => void cancelTurn(sessionId)}>
              Stop
            </button>
          ) : (
            (text.trim().length > 0 || attachments.length > 0 || editingGoal) && (
              <button type="button" className="button primary" onClick={() => void handleSubmit()}>
                {editingGoal ? 'Set' : 'Send'}
              </button>
            )
          )}
        </div>
      </div>

      {/* Bottom Toolbar (.composer-toolbar) */}
      {!editingGoal && (
        <div className="composer-toolbar">
          <div className="composer-status">
            <DropdownMenu
              direction="up"
              triggerClassName="ghost-control"
              triggerLabel={
                <span style={{ fontSize: 'var(--font-size-sm)', color: 'var(--color-text-secondary)' }}>
                  {composerConfig.approvalMode === 'request_approval'
                    ? 'Request approval'
                    : composerConfig.approvalMode === 'auto_review'
                      ? 'Auto-review'
                      : 'Always approve'}
                </span>
              }
              items={[
                {
                  id: 'request_approval',
                  label: 'Request approval',
                  description: 'Confirm every request',
                  onSelect: () =>
                    updateComposerConfig({ approvalMode: 'request_approval' as ApprovalMode }),
                },
                {
                  id: 'auto_review',
                  label: 'Auto-review',
                  description: 'Auto-review and ask when unclear',
                  onSelect: () =>
                    updateComposerConfig({ approvalMode: 'auto_review' as ApprovalMode }),
                },
                {
                  id: 'always_approve',
                  label: 'Always approve',
                  description: 'Auto-approve tool requests',
                  onSelect: () =>
                    updateComposerConfig({ approvalMode: 'always_approve' as ApprovalMode }),
                },
              ]}
            />
          </div>

          <div className="composer-status composer-status-trailing">
            <DropdownMenu
              direction="up"
              align="right"
              triggerClassName="ghost-control"
              triggerLabel={
                <span style={{ fontSize: 'var(--font-size-sm)', color: 'var(--color-text-secondary)' }}>
                  {MODELS.find((m) => m.id === composerConfig.model)?.label ?? composerConfig.model}
                </span>
              }
              items={MODELS.map((m) => ({
                id: m.id,
                label: m.label,
                onSelect: () => updateComposerConfig({ model: m.id }),
              }))}
            />

            <DropdownMenu
              direction="up"
              align="right"
              triggerClassName="ghost-control"
              triggerLabel={
                <span style={{ fontSize: 'var(--font-size-sm)', color: 'var(--color-text-secondary)' }}>
                  {composerConfig.reasoningEffort[0].toUpperCase() +
                    composerConfig.reasoningEffort.slice(1)}
                </span>
              }
              items={(['off', 'high', 'max'] as ReasoningEffort[]).map((level) => ({
                id: level,
                label: level[0].toUpperCase() + level.slice(1),
                onSelect: () => updateComposerConfig({ reasoningEffort: level }),
              }))}
            />
          </div>
        </div>
      )}
    </div>
  );
}
