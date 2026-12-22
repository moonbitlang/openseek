import React, { useState } from 'react';
import { useConversations } from '../../state/ConversationsContext';
import type { ToolCallItem, TranscriptEntry } from '../../types/domain';
import {
  ChevronDownIcon,
  ChevronRightIcon,
  CopyIcon,
  EditIcon,
  ListIcon,
  TerminalIcon,
} from '../ui/Icons';

export function Transcript({
  sessionId,
  entries,
}: {
  sessionId: string;
  entries: TranscriptEntry[];
}) {
  return (
    <div role="log" aria-label="Conversation transcript" className="transcript">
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
          const lines = entry.markdown.split('\n');
          const heading = lines[0]?.startsWith('### ') ? lines[0].slice(4) : null;
          const body = heading ? lines.slice(1).join('\n') : entry.markdown;
          return (
            <article key={entry.id} data-role="assistant" className="msg-assistant">
              {heading && <h3 className="msg-assistant-heading">{heading}</h3>}
              <p className="msg-assistant-body">{body}</p>
              {entry.toolCalls.map((tc) => (
                <ToolCallBlock key={tc.id} item={tc} />
              ))}
              {entry.streaming && <span>Streaming…</span>}
            </article>
          );
        }
        return (
          <div key={entry.id} role="note" className="system-event-row">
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
  const [previewMarkdown, setPreviewMarkdown] = useState(false);
  const [editing, setEditing] = useState(false);
  const [draft, setDraft] = useState(content);
  const [copied, setCopied] = useState(false);

  if (editing) {
    return (
      <form
        className="msg-user-wrap"
        onSubmit={async (e) => {
          e.preventDefault();
          await editUserMessage(sessionId, messageId, draft);
          setEditing(false);
        }}
      >
        <textarea
          aria-label="Edit message"
          value={draft}
          rows={3}
          style={{ width: '78%' }}
          onChange={(e) => setDraft(e.target.value)}
        />
        <div className="msg-user-actions">
          <button type="button" className="btn-outline" onClick={() => setEditing(false)}>
            Cancel
          </button>
          <button type="submit" className="btn-primary">
            Send
          </button>
        </div>
      </form>
    );
  }

  return (
    <article data-role="user" className="msg-user-wrap">
      <div className="msg-user-bubble" data-markdown-preview={previewMarkdown ? 'true' : 'false'}>
        {content}
      </div>
      <div className="msg-user-actions">
        <button
          type="button"
          className="btn-icon"
          aria-label={previewMarkdown ? 'Show source' : 'Preview Markdown'}
          title={previewMarkdown ? 'Show source' : 'Preview Markdown'}
          onClick={() => setPreviewMarkdown((v) => !v)}
        >
          <span style={{ fontSize: '11px', fontWeight: 700 }}>M↓</span>
        </button>
        <button
          type="button"
          className="btn-icon"
          aria-label="Copy user message"
          title={copied ? 'Copied' : 'Copy user message'}
          onClick={() => {
            void navigator.clipboard?.writeText(content);
            setCopied(true);
            setTimeout(() => setCopied(false), 1500);
          }}
        >
          <CopyIcon />
        </button>
        <button
          type="button"
          className="btn-icon"
          aria-label="Edit message"
          title="Edit message"
          onClick={() => {
            setDraft(content);
            setEditing(true);
          }}
        >
          <EditIcon />
        </button>
      </div>
    </article>
  );
}

function ToolCallBlock({ item }: { item: ToolCallItem }) {
  const [expanded, setExpanded] = useState(false);

  return (
    <section data-tool-call={item.name} className="tool-call-row">
      <button
        type="button"
        className="tool-call-toggle"
        aria-expanded={expanded}
        onClick={() => setExpanded((v) => !v)}
      >
        {item.name === 'plan' ? <ListIcon size={14} /> : <TerminalIcon size={14} />}
        <span>{item.summary}</span>
        {expanded ? <ChevronDownIcon size={12} /> : <ChevronRightIcon size={12} />}
      </button>
      {expanded && (
        <div role="region" aria-label="Tool call details" className="tool-call-details">
          {item.details}
        </div>
      )}
    </section>
  );
}
