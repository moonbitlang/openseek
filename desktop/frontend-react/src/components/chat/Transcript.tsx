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
    <>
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
            <div key={entry.id} className="msg assistant">
              <div className="msg-body">
                <div className="msg-content">
                  {heading && (
                    <h3 style={{ margin: '0 0 8px', fontSize: 'var(--font-size-lg)', fontWeight: 600 }}>
                      {heading}
                    </h3>
                  )}
                  <p style={{ margin: '0 0 10px', whiteSpace: 'pre-wrap' }}>
                    {body.split(/(`[^`]+`)/g).map((part, i) =>
                      part.startsWith('`') && part.endsWith('`') ? (
                        <code
                          key={i}
                          style={{
                            padding: '0.1em 0.35em',
                            borderRadius: 'var(--radius-inline)',
                            background: 'var(--color-bg-subtle)',
                            color: 'var(--color-text-inline-code)',
                            fontSize: '0.9em',
                          }}
                        >
                          {part.slice(1, -1)}
                        </code>
                      ) : (
                        part
                      ),
                    )}
                  </p>
                  {entry.toolCalls.map((tc) => (
                    <ToolCallBlock key={tc.id} item={tc} />
                  ))}
                  {entry.streaming && <span style={{ color: 'var(--color-text-muted)' }}>Streaming…</span>}
                </div>
              </div>
            </div>
          );
        }
        return (
          <div
            key={entry.id}
            role="note"
            style={{ fontSize: 'var(--font-size-sm)', color: 'var(--color-text-muted)' }}
          >
            {entry.text}
          </div>
        );
      })}
    </>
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
      <div className="msg user">
        <form
          className="composer-surface"
          style={{ width: '85%' }}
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
            style={{ width: '100%', border: 0, resize: 'vertical' }}
            onChange={(e) => setDraft(e.target.value)}
          />
          <div className="user-message-actions">
            <button type="button" className="button" onClick={() => setEditing(false)}>
              Cancel
            </button>
            <button type="submit" className="button primary">
              Send
            </button>
          </div>
        </form>
      </div>
    );
  }

  return (
    <div className="msg user">
      <div className="user-bubble" data-markdown-preview={previewMarkdown ? 'true' : 'false'}>
        <div className="msg-content" style={{ whiteSpace: 'pre-wrap' }}>
          {content}
        </div>
      </div>
      <div className="user-message-actions">
        <button
          type="button"
          className="message-copy"
          aria-label={previewMarkdown ? 'Show source' : 'Preview Markdown'}
          title={previewMarkdown ? 'Show source' : 'Preview Markdown'}
          onClick={() => setPreviewMarkdown((v) => !v)}
        >
          <span className="icon">
            <span className="codicon codicon-markdown" />
          </span>
        </button>
        <button
          type="button"
          className="message-copy"
          aria-label="Copy user message"
          title={copied ? 'Copied' : 'Copy user message'}
          onClick={() => {
            void navigator.clipboard?.writeText(content);
            setCopied(true);
            setTimeout(() => setCopied(false), 1500);
          }}
        >
          <span className="icon">
            <CopyIcon />
          </span>
        </button>
        <button
          type="button"
          className="message-copy"
          aria-label="Edit message"
          title="Edit message"
          onClick={() => {
            setDraft(content);
            setEditing(true);
          }}
        >
          <span className="icon">
            <EditIcon />
          </span>
        </button>
      </div>
    </div>
  );
}

function ToolCallBlock({ item }: { item: ToolCallItem }) {
  const [expanded, setExpanded] = useState(false);

  return (
    <div data-tool-call={item.name} style={{ margin: '6px 0' }}>
      <button
        type="button"
        aria-expanded={expanded}
        style={{
          display: 'inline-flex',
          alignItems: 'center',
          gap: '6px',
          padding: '3px 6px',
          color: 'var(--color-text-muted)',
          fontSize: 'var(--font-size-sm)',
        }}
        onClick={() => setExpanded((v) => !v)}
      >
        <span className="icon" style={{ '--icon-size': 'var(--icon-sm)' } as React.CSSProperties}>
          {item.name === 'plan' ? <ListIcon size={14} /> : <TerminalIcon size={14} />}
        </span>
        <span>{item.summary}</span>
        <span className="icon" style={{ '--icon-size': 'var(--icon-xs)' } as React.CSSProperties}>
          {expanded ? <ChevronDownIcon size={12} /> : <ChevronRightIcon size={12} />}
        </span>
      </button>
      {expanded && (
        <div
          role="region"
          aria-label="Tool call details"
          style={{
            margin: '6px 0 8px 18px',
            padding: '8px 12px',
            borderLeft: '2px solid var(--color-border)',
            fontFamily: 'var(--font-family-mono)',
            fontSize: 'var(--font-size-xs)',
            color: 'var(--color-text-secondary)',
            whiteSpace: 'pre-wrap',
          }}
        >
          {item.details}
        </div>
      )}
    </div>
  );
}
