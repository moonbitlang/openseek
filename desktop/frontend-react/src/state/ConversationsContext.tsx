import React, { createContext, useCallback, useContext, useState } from 'react';
import type { ComposerConfig, ConversationDetail } from '../types/domain';
import { useApp } from './AppContext';

const DEFAULT_COMPOSER_CONFIG: ComposerConfig = {
  environment: 'local',
  projectPath: '/workspace',
  workspaceMode: 'local',
  approvalMode: 'request_approval',
  model: 'deepseek-pro',
  reasoningEffort: 'high',
};

interface ConversationsContextValue {
  /** Keyed by sessionId so concurrent conversations never clobber each other. */
  byId: Record<string, ConversationDetail>;
  composerConfig: ComposerConfig;
  updateComposerConfig: (patch: Partial<ComposerConfig>) => void;
  loadConversation: (sessionId: string) => Promise<void>;
  sendPrompt: (sessionId: string | null, text: string, attachments: File[]) => Promise<void>;
  editUserMessage: (sessionId: string, messageId: string, content: string) => Promise<void>;
  updateStandingGoal: (sessionId: string, goal: string | null) => Promise<void>;
  cancelTurn: (sessionId: string) => Promise<void>;
}

const ConversationsContext = createContext<ConversationsContextValue | null>(null);

export function ConversationsProvider({ children }: { children: React.ReactNode }) {
  const { client, activeDeviceId, navigate, refreshWorkspaceData } = useApp();
  const [byId, setById] = useState<Record<string, ConversationDetail>>({});
  const [composerConfig, setComposerConfig] = useState<ComposerConfig>(DEFAULT_COMPOSER_CONFIG);

  const updateComposerConfig = useCallback((patch: Partial<ComposerConfig>) => {
    setComposerConfig((prev) => ({ ...prev, ...patch }));
  }, []);

  const loadConversation = useCallback(
    async (sessionId: string) => {
      const detail = await client.getConversation(sessionId);
      setById((prev) => ({ ...prev, [sessionId]: detail }));
    },
    [client],
  );

  const sendPrompt = useCallback(
    async (sessionId: string | null, text: string, attachments: File[]) => {
      if (!text.trim() && attachments.length === 0) return;
      if (sessionId === null) {
        const created = await client.createAndSend(text, composerConfig, attachments);
        await refreshWorkspaceData();
        await loadConversation(created.id);
        navigate({ kind: 'device_session', deviceId: activeDeviceId, sessionId: created.id });
        return;
      }
      await client.sendMessage(sessionId, text, composerConfig, attachments);
      await loadConversation(sessionId);
    },
    [client, composerConfig, activeDeviceId, navigate, refreshWorkspaceData, loadConversation],
  );

  const editUserMessage = useCallback(
    async (sessionId: string, messageId: string, content: string) => {
      await client.editMessage(sessionId, messageId, content);
      await loadConversation(sessionId);
    },
    [client, loadConversation],
  );

  const updateStandingGoal = useCallback(
    async (sessionId: string, goal: string | null) => {
      await client.setStandingGoal(sessionId, goal);
      await loadConversation(sessionId);
    },
    [client, loadConversation],
  );

  const cancelTurn = useCallback(
    async (sessionId: string) => {
      await client.cancelTurn(sessionId);
      await loadConversation(sessionId);
    },
    [client, loadConversation],
  );

  return (
    <ConversationsContext.Provider
      value={{
        byId,
        composerConfig,
        updateComposerConfig,
        loadConversation,
        sendPrompt,
        editUserMessage,
        updateStandingGoal,
        cancelTurn,
      }}
    >
      {children}
    </ConversationsContext.Provider>
  );
}

export function useConversations(): ConversationsContextValue {
  const ctx = useContext(ConversationsContext);
  if (!ctx) throw new Error('useConversations must be used within ConversationsProvider');
  return ctx;
}
