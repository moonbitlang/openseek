import React, { useState } from 'react';
import { useConversations } from '../../state/ConversationsContext';
import type { ToolCallItem, TranscriptEntry } from '../../types/domain';

export function Transcript({
  sessionId,
  entries,
}: {
  sessionId: string;
  entries: TranscriptEntry[];
}) {
  return (
    <div role="log" aria-label="Conversation transcript">
      {entries.map((entry) => {
        if (entry.kind === 'user') {
          return (
            <UserMessageBubble
              key={entry.id}
              sessionId={sessionId}
              messageId={entry.id}
              content={entry.content}
            />
          );
        }
        if (entry.kind === 'assistant') {
          return (
            <article key={entry.id} data-role="assistant">
              {entry.toolCalls.map((tc) => (
                <ToolCallBlock key={tc.id} item={tc} />
              ))}
              <div>{entry.markdown}</div>
              {entry.streaming && <span>Streaming…</span>}
            </article>
          );
        }
        return (
          <div key={entry.id} role="note">
            {entry.text}
          </div>
        );
      })}
    </div>
  );
}

function UserMessageBubble({
  sessionId,
  messageId,
  content,
}: {
  sessionId: string;
  messageId: string;
  content: string;
}) {
  const { editUserMessage } = useConversations();
  // Purely local UI toggles — never hoisted to global state
  const [previewMarkdown, setPreviewMarkdown] = useState(false);
  const [editing, setEditing] = useState(false);
  const [draft, setDraft] = useState(content);
  const [copied, setCopied] = useState(false);

  if (editing) {
    return (
      <form
        onSubmit={async (e) => {
          e.preventDefault();
          await editUserMessage(sessionId, messageId, draft);
          setEditing(false);
        }}
      >
        <textarea
          aria-label="Edit message"
          value={draft}
          onChange={(e) => setDraft(e.target.value)}
        />
        <div>
          <button type="button" onClick={() => setEditing(false)}>
            Cancel
          </button>
          <button type="submit">Send</button>
        </div>
      </form>
    );
  }

  return (
    <article data-role="user">
      <div data-markdown-preview={previewMarkdown ? 'true' : 'false'}>{content}</div>
      <div>
        <button type="button" onClick={() => setPreviewMarkdown((v) => !v)}>
          {previewMarkdown ? 'Show source' : 'Preview Markdown'}
        </button>
        <button
          type="button"
          onClick={() => {
            void navigator.clipboard?.writeText(content);
            setCopied(true);
            setTimeout(() => setCopied(false), 1500);
          }}
        >
          {copied ? 'Copied' : 'Copy user message'}
        </button>
        <button
          type="button"
          onClick={() => {
            setDraft(content);
            setEditing(true);
          }}
        >
          Edit message
        </button>
      </div>
    </article>
  );
}

function ToolCallBlock({ item }: { item: ToolCallItem }) {
  const [expanded, setExpanded] = useState(false);

  return (
    <section data-tool-call={item.name}>
      <button type="button" aria-expanded={expanded} onClick={() => setExpanded((v) => !v)}>
        {item.summary} ({item.status})
      </button>
      {expanded && (
        <div role="region" aria-label="Tool call details">
          <pre>{item.details}</pre>
        </div>
      )}
    </section>
  );
}
