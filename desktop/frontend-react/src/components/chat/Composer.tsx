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
  editingGoal,
  initialGoalText,
  onCancelEditGoal,
  onSubmitGoal,
}: {
  sessionId: string | null;
  isRunning: boolean;
  editingGoal: boolean;
  initialGoalText: string;
  onCancelEditGoal: () => void;
  onSubmitGoal: (goal: string) => Promise<void>;
}) {
  const { client, account, projects, openModal } = useApp();
  const { composerConfig, updateComposerConfig, sendPrompt, cancelTurn } = useConversations();

  const [text, setText] = useState('');
  const [attachments, setAttachments] = useState<File[]>([]);
  const [fileCandidates, setFileCandidates] = useState<string[]>([]);
  const [symbolCandidates, setSymbolCandidates] = useState<Array<{ name: string; path: string }>>([]);
  const fileInputRef = useRef<HTMLInputElement>(null);

  useEffect(() => {
    if (editingGoal) setText(initialGoalText);
  }, [editingGoal, initialGoalText]);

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
    <section aria-label="Composer" className="composer-outer">
      {editingGoal && (
        <div className="composer-goal-banner">
          <span>You&apos;re editing this conversation&apos;s standing goal.</span>
          <button type="button" className="btn-ghost-muted" onClick={onCancelEditGoal}>
            Cancel (Esc)
          </button>
        </div>
      )}

      {/* New-chat context selectors matching screenshot */}
      {sessionId === null && !editingGoal && (
        <div className="composer-context-row">
          <DropdownMenu
            direction="up"
            triggerLabel={
              <>
                <LaptopIcon size={14} />
                <span>{composerConfig.environment === 'local' ? 'Local MacBook Pro' : 'Cloud'}</span>
                <ChevronDownIcon size={12} />
              </>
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

          <DropdownMenu
            direction="up"
            triggerLabel={
              <>
                <FolderIcon size={14} />
                <span>{selectedProject ? selectedProject.name : 'Choose project'}</span>
                <ChevronDownIcon size={12} />
              </>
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

          <DropdownMenu
            direction="up"
            triggerLabel={
              <>
                <FolderIcon size={14} />
                <span>{composerConfig.workspaceMode === 'local' ? 'Local' : 'New worktree'}</span>
                <ChevronDownIcon size={12} />
              </>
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
      )}

      {trigger && (
        <div role="listbox" aria-label="Autocomplete suggestions" className="composer-autocomplete">
          {trigger.kind === 'slash' &&
            SLASH_COMMANDS.filter((c) => c.slice(1).includes(trigger.query)).map((cmd) => (
              <button
                key={cmd}
                type="button"
                role="option"
                className="menu-item"
                onClick={() => applyCompletion(cmd)}
              >
                {cmd}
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
                  className="menu-item"
                  onClick={() => applyCompletion(`@${f}`)}
                >
                  {f}
                </button>
              ))}
          {trigger.kind === 'symbol' &&
            symbolCandidates.map((s) => (
              <button
                key={`${s.path}:${s.name}`}
                type="button"
                role="option"
                className="menu-item"
                onClick={() => applyCompletion(`#${s.name}`)}
              >
                {s.name} · {s.path}
              </button>
            ))}
        </div>
      )}

      {/* Rounded Composer Input Card */}
      <div className="composer-card">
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
            className="btn-icon"
            aria-label="Attach files"
            onClick={() => fileInputRef.current?.click()}
          >
            <PlusIcon size={16} />
          </button>
        )}

        <textarea
          className="composer-textarea"
          rows={1}
          aria-label={editingGoal ? 'Standing goal' : 'Ask MoonBit 365'}
          placeholder={
            editingGoal
              ? 'Standing goal for this chat, Enter to set, Esc to cancel.'
              : 'Ask MoonBit 365'
          }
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

        {isRunning && sessionId ? (
          <button type="button" className="btn-outline" onClick={() => void cancelTurn(sessionId)}>
            Stop
          </button>
        ) : (
          (text.trim().length > 0 || attachments.length > 0 || editingGoal) && (
            <button type="button" className="btn-primary" onClick={() => void handleSubmit()}>
              {editingGoal ? 'Set goal' : 'Send'}
            </button>
          )
        )}
      </div>

      {/* Bottom control strip: Approval left, Model + Effort right */}
      {!editingGoal && (
        <div className="composer-bottom-strip">
          <DropdownMenu
            direction="up"
            triggerLabel={
              composerConfig.approvalMode === 'request_approval'
                ? 'Request approval'
                : composerConfig.approvalMode === 'auto_review'
                  ? 'Auto-review'
                  : 'Always approve'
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

          <div className="composer-bottom-right">
            <DropdownMenu
              direction="up"
              align="right"
              triggerLabel={
                MODELS.find((m) => m.id === composerConfig.model)?.label ?? composerConfig.model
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
              triggerLabel={
                composerConfig.reasoningEffort[0].toUpperCase() +
                composerConfig.reasoningEffort.slice(1)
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
    </section>
  );
}
