import React, { useState } from 'react';
import { useApp } from '../../state/AppContext';
import { usePreferences } from '../../state/PreferencesContext';
import type {
  ConversationViewMode,
  FileTreePlacement,
  FollowupBehavior,
  LanguageCode,
  NotificationPosition,
  PromptSource,
  SettingsTab,
  SidebarLayout,
  ThemeMode,
} from '../../types/domain';
import { AccountIcon, SettingsIcon } from '../ui/Icons';
import { Modal, SegmentedControl } from '../ui/Primitives';

const rowStyle: React.CSSProperties = {
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: 'var(--space-6)',
  padding: 'var(--space-5) 0',
  borderBottom: '1px solid var(--color-border)',
};

export function SettingsModal({ initialTab = 'general' }: { initialTab?: SettingsTab }) {
  const {
    client,
    account,
    signIn,
    signOut,
    sessions,
    archiveSession,
    deleteSession,
    engineSettings,
    saveEngineSettings,
    openModal,
    closeModal,
  } = useApp();
  const { preferences, updatePreferences } = usePreferences();

  const [tab, setTab] = useState<SettingsTab>(initialTab);
  const [apiKeyDraft, setApiKeyDraft] = useState('');
  const [testResult, setTestResult] = useState<string | null>(null);

  const archived = sessions.filter((s) => s.archived);

  return (
    <Modal title="Settings" size="large" onClose={closeModal}>
      <div
        className="settings-tabs"
        style={{
          display: 'grid',
          gridTemplateColumns: 'var(--settings-columns)',
          minHeight: '100%',
          margin: 'calc(var(--space-6) * -1)',
        }}
      >
        <div
          role="tablist"
          aria-label="Preferences"
          className="settings-tab-list"
          style={{
            display: 'flex',
            flexDirection: 'column',
            gap: 'var(--space-2)',
            padding: 'var(--settings-tab-list-padding)',
          }}
        >
          {([
            { id: 'general', label: 'General', glyph: 'codicon-settings-gear' },
            { id: 'appearance', label: 'Appearance', glyph: 'codicon-symbol-color' },
            { id: 'engine', label: 'Engine', glyph: 'codicon-chip' },
            { id: 'data', label: 'Data', glyph: 'codicon-archive' },
          ] as const).map((item) => (
            <button
              key={item.id}
              type="button"
              role="tab"
              className="settings-tab"
              aria-selected={tab === item.id}
              style={{
                display: 'flex',
                alignItems: 'center',
                gap: 'var(--space-4)',
                padding: 'var(--space-3) var(--space-4)',
                borderRadius: 'var(--radius-control)',
                background: tab === item.id ? 'var(--color-bg-subtle)' : 'transparent',
                color: tab === item.id ? 'var(--color-text-primary)' : 'var(--color-text-secondary)',
                fontWeight: tab === item.id ? 600 : 400,
                textAlign: 'left',
              }}
              onClick={() => setTab(item.id)}
            >
              <span className="icon" style={{ '--icon-size': 'var(--icon-md)', alignItems: 'center', justifyContent: 'center' } as React.CSSProperties}>
                {item.id === 'general' ? <SettingsIcon size={15} /> : <span className={`codicon ${item.glyph}`} />}
              </span>
              <span>{item.label}</span>
            </button>
          ))}
        </div>

        <div className="settings-tab-panels">
          <div className="settings-tab-panel" style={{ overflowY: 'auto' }}>
            {tab === 'general' && (
              <div className="dialog-page-content">
                <div className="settings-profile">
                  <div className="settings-profile-main">
                    <div className="settings-profile-placeholder">
                      <AccountIcon size={20} />
                    </div>
                    <div className="settings-profile-copy">
                      <h2 style={{ margin: 0 }}>MoonBit 365 account</h2>
                      <span style={{ fontSize: 'var(--font-size-sm)', color: 'var(--color-text-muted)' }}>
                        {account
                          ? `Signed in as ${account.login}`
                          : 'Sign in for remote access, cloud sync, and cloud MCP.'}
                      </span>
                    </div>
                    <div className="settings-profile-actions">
                      {account ? (
                        <button type="button" className="button" onClick={() => void signOut()}>
                          Sign out
                        </button>
                      ) : (
                        <button type="button" className="button primary" onClick={() => void signIn()}>
                          Sign in
                        </button>
                      )}
                    </div>
                  </div>
                </div>

                <div>
                  <h3 style={{ margin: '0 0 var(--space-3)', fontSize: 'var(--font-size-md)', fontWeight: 600 }}>
                    Preferences
                  </h3>

                  <div style={rowStyle}>
                    <div>
                      <div style={{ fontWeight: 500 }}>Language</div>
                      <div style={{ fontSize: 'var(--font-size-xs)', color: 'var(--color-text-muted)' }}>
                        Display language for the app interface.
                      </div>
                    </div>
                    <select
                      aria-label="Language"
                      className="field-surface"
                      style={{ padding: '6px 10px' }}
                      value={preferences.language}
                      onChange={(e) => updatePreferences({ language: e.target.value as LanguageCode })}
                    >
                      <option value="system">System</option>
                      <option value="en">English</option>
                      <option value="zh-CN">简体中文</option>
                      <option value="zh-TW">繁體中文</option>
                      <option value="ja">日本語</option>
                      <option value="es">Español</option>
                    </select>
                  </div>

                  <div style={rowStyle}>
                    <div>
                      <div style={{ fontWeight: 500 }}>Notification position</div>
                      <div style={{ fontSize: 'var(--font-size-xs)', color: 'var(--color-text-muted)' }}>
                        Corner where in-app alert popups appear.
                      </div>
                    </div>
                    <select
                      aria-label="Notification position"
                      className="field-surface"
                      style={{ padding: '6px 10px' }}
                      value={preferences.notificationPosition}
                      onChange={(e) =>
                        updatePreferences({
                          notificationPosition: e.target.value as NotificationPosition,
                        })
                      }
                    >
                      <option value="bottom-right">Bottom right</option>
                      <option value="bottom-left">Bottom left</option>
                      <option value="top-right">Top right</option>
                      <option value="top-left">Top left</option>
                    </select>
                  </div>

                  <div style={rowStyle}>
                    <div>
                      <div style={{ fontWeight: 500 }}>Keyboard shortcuts</div>
                      <div style={{ fontSize: 'var(--font-size-xs)', color: 'var(--color-text-muted)' }}>
                        View navigation, panel, and composer shortcuts.
                      </div>
                    </div>
                    <button
                      type="button"
                      className="button field-surface"
                      style={{ padding: '5px 12px', fontSize: 'var(--font-size-sm)' }}
                      onClick={() => openModal({ kind: 'shortcuts' })}
                    >
                      View shortcuts ⌘ /
                    </button>
                  </div>
                </div>
              </div>
            )}

            {tab === 'appearance' && (
              <div className="dialog-page-content">
                <div>
                  <h3 style={{ margin: '0 0 var(--space-3)', fontSize: 'var(--font-size-md)', fontWeight: 600 }}>
                    Theme &amp; typography
                  </h3>
                  <div style={rowStyle}>
                    <div>
                      <div style={{ fontWeight: 500 }}>Theme</div>
                      <div style={{ fontSize: 'var(--font-size-xs)', color: 'var(--color-text-muted)' }}>
                        Choose light, dark, or match your system.
                      </div>
                    </div>
                    <SegmentedControl<ThemeMode>
                      label="Theme"
                      value={preferences.theme}
                      options={[
                        { value: 'system', label: 'System' },
                        { value: 'light', label: 'Light' },
                        { value: 'dark', label: 'Dark' },
                      ]}
                      onChange={(theme) => updatePreferences({ theme })}
                    />
                  </div>
                  <div style={rowStyle}>
                    <div style={{ fontWeight: 500 }}>Font size</div>
                    <select
                      aria-label="Font size"
                      className="field-surface"
                      style={{ padding: '6px 10px' }}
                      value={preferences.fontSize}
                      onChange={(e) => updatePreferences({ fontSize: Number(e.target.value) })}
                    >
                      {Array.from({ length: 11 }, (_, i) => 12 + i).map((px) => (
                        <option key={px} value={px}>
                          {px}px
                        </option>
                      ))}
                    </select>
                  </div>
                </div>

                <div>
                  <h3 style={{ margin: '0 0 var(--space-3)', fontSize: 'var(--font-size-md)', fontWeight: 600 }}>
                    Workspace layout
                  </h3>
                  <div style={rowStyle}>
                    <div style={{ fontWeight: 500 }}>Sidebar layout</div>
                    <SegmentedControl<SidebarLayout>
                      label="Sidebar layout"
                      value={preferences.sidebarLayout}
                      options={[
                        { value: 'overview', label: 'Overview' },
                        { value: 'focus', label: 'Focus' },
                      ]}
                      onChange={(sidebarLayout) => updatePreferences({ sidebarLayout })}
                    />
                  </div>
                  <div style={rowStyle}>
                    <div style={{ fontWeight: 500 }}>File tree</div>
                    <SegmentedControl<FileTreePlacement>
                      label="File tree"
                      value={preferences.fileTreePlacement}
                      options={[
                        { value: 'right', label: 'Right sidebar' },
                        { value: 'bottom', label: 'Bottom panel' },
                      ]}
                      onChange={(fileTreePlacement) => updatePreferences({ fileTreePlacement })}
                    />
                  </div>
                  <div style={rowStyle}>
                    <div style={{ fontWeight: 500 }}>Conversation view</div>
                    <SegmentedControl<ConversationViewMode>
                      label="Conversation view"
                      value={preferences.conversationView}
                      options={[
                        { value: 'minimal', label: 'Minimal' },
                        { value: 'detail', label: 'Detail' },
                      ]}
                      onChange={(conversationView) => updatePreferences({ conversationView })}
                    />
                  </div>
                </div>
              </div>
            )}

            {tab === 'engine' && engineSettings && (
              <div className="dialog-page-content">
                <div>
                  <h3 style={{ margin: '0 0 var(--space-3)', fontSize: 'var(--font-size-md)', fontWeight: 600 }}>
                    API &amp; models
                  </h3>
                  <div style={rowStyle}>
                    <div style={{ fontWeight: 500 }}>Provider</div>
                    <select
                      aria-label="Provider"
                      className="field-surface"
                      style={{ padding: '6px 10px' }}
                      value={engineSettings.provider}
                      onChange={(e) => void saveEngineSettings({ provider: e.target.value })}
                    >
                      <option value="deepseek">DeepSeek</option>
                      <option value="moonbit365">MoonBit 365</option>
                      <option value="openai_oauth">OpenAI OAuth</option>
                      <option value="glm">GLM</option>
                      <option value="openrouter">OpenRouter</option>
                      <option value="custom">Custom</option>
                    </select>
                  </div>

                  <div style={rowStyle}>
                    <input
                      type="password"
                      className="field-surface"
                      style={{ flex: 1, padding: '6px 10px' }}
                      placeholder={
                        engineSettings.providers[engineSettings.provider]?.hasApiKey
                          ? '•••••••• (saved)'
                          : 'Enter API key'
                      }
                      value={apiKeyDraft}
                      onChange={(e) => setApiKeyDraft(e.target.value)}
                    />
                    <button
                      type="button"
                      className="button"
                      onClick={async () => {
                        const res = await client.testProviderConnection(
                          engineSettings.provider,
                          apiKeyDraft,
                        );
                        setTestResult(res.message);
                      }}
                    >
                      Test connection
                    </button>
                    <button
                      type="button"
                      className="button primary"
                      onClick={async () => {
                        await saveEngineSettings({ apiKey: apiKeyDraft });
                        setApiKeyDraft('');
                      }}
                    >
                      Save API key
                    </button>
                  </div>
                  {testResult && (
                    <div style={{ color: 'var(--color-success)', fontSize: 'var(--font-size-sm)' }}>
                      {testResult}
                    </div>
                  )}
                </div>

                <div>
                  <h3 style={{ margin: '0 0 var(--space-3)', fontSize: 'var(--font-size-md)', fontWeight: 600 }}>
                    Agent behavior
                  </h3>
                  <div style={rowStyle}>
                    <div style={{ fontWeight: 500 }}>Additional prompt</div>
                    <select
                      className="field-surface"
                      style={{ padding: '6px 10px' }}
                      value={engineSettings.promptSource}
                      onChange={(e) =>
                        void saveEngineSettings({ promptSource: e.target.value as PromptSource })
                      }
                    >
                      <option value="builtin_moonbit_guide">MoonBit guide</option>
                      <option value="custom">Custom</option>
                      <option value="none">None</option>
                    </select>
                  </div>
                  <div style={rowStyle}>
                    <div style={{ fontWeight: 500 }}>Max steps</div>
                    <input
                      type="number"
                      className="field-surface"
                      style={{ width: 100, padding: '6px 10px' }}
                      value={engineSettings.maxSteps}
                      onChange={(e) =>
                        void saveEngineSettings({ maxSteps: Number(e.target.value) || 1000 })
                      }
                    />
                  </div>
                  <div style={rowStyle}>
                    <div style={{ fontWeight: 500 }}>Follow-up messages</div>
                    <SegmentedControl<FollowupBehavior>
                      label="Follow-up messages"
                      value={engineSettings.followupBehavior}
                      options={[
                        { value: 'steer', label: 'Steer' },
                        { value: 'queue', label: 'Queue' },
                      ]}
                      onChange={(followupBehavior) => void saveEngineSettings({ followupBehavior })}
                    />
                  </div>
                </div>
              </div>
            )}

            {tab === 'data' && (
              <div className="dialog-page-content">
                <div>
                  <h3 style={{ margin: '0 0 var(--space-2)', fontSize: 'var(--font-size-md)', fontWeight: 600 }}>
                    Archived conversations
                  </h3>
                  <p style={{ color: 'var(--color-text-muted)', fontSize: 'var(--font-size-sm)' }}>
                    {archived.length} archived conversations · Hidden from the sidebar. Restore anytime
                    or delete permanently.
                  </p>
                  {archived.length === 0 ? (
                    <p style={{ color: 'var(--color-text-muted)' }}>No archived chats.</p>
                  ) : (
                    <div>
                      {archived.map((s) => (
                        <div key={s.id} style={rowStyle}>
                          <span>{s.title}</span>
                          <div style={{ display: 'flex', gap: 'var(--space-3)' }}>
                            <button
                              type="button"
                              className="button"
                              onClick={() => void archiveSession(s.id, false)}
                            >
                              Restore
                            </button>
                            <button
                              type="button"
                              className="button"
                              onClick={() => void deleteSession(s.id)}
                            >
                              Delete permanently
                            </button>
                          </div>
                        </div>
                      ))}
                    </div>
                  )}
                </div>
              </div>
            )}
          </div>
        </div>
      </div>
    </Modal>
  );
}

export function ShortcutsModal() {
  const { closeModal } = useApp();
  const sections = [
    {
      heading: 'GENERAL',
      items: [
        ['New conversation', '⌘ N'],
        ['Add project', '⌘ O'],
        ['Open settings', '⌘ .'],
        ['Keyboard shortcuts', '⌘ /'],
        ['Increase font size', '⌘ +'],
        ['Decrease font size', '⌘ -'],
      ],
    },
    {
      heading: 'NAVIGATION & PANELS',
      items: [
        ['Quick open files', '⌘ P'],
        ['Quick open symbols', '⌘ T'],
        ['Search in workspace', '⌘ ⇧ F'],
        ['Toggle sidebar', '⌘ B'],
        ['Toggle right panel', '⌘ ⇧ B'],
        ['Toggle terminal', '⌘ J / ⌃ `'],
      ],
    },
    {
      heading: 'COMPOSER',
      wide: true,
      items: [
        ['Send message', 'Enter'],
        ['Insert newline', '⇧ Enter'],
        ['Accept prediction', 'Tab'],
        ['Previous / next prompt', '↑ / ↓'],
        ['Mention files or symbols', '@ / #'],
        ['Run slash command', '/'],
      ],
    },
  ];

  return (
    <Modal
      title="Keyboard shortcuts"
      size="medium"
      onClose={closeModal}
      footer={
        <>
          <span style={{ marginRight: 'auto', color: 'var(--color-text-muted)', fontSize: 'var(--font-size-xs)' }}>
            Press ⌘ / anytime to toggle · Esc Close
          </span>
          <button type="button" className="button" onClick={closeModal}>
            Close
          </button>
        </>
      }
    >
      <div className="keyboard-shortcuts-grid">
        {sections.map((sec) => (
          <section
            key={sec.heading}
            className={`keyboard-shortcuts-section${sec.wide ? ' wide' : ''}`}
          >
            <h3 className="keyboard-shortcuts-heading">{sec.heading}</h3>
            {sec.items.map(([label, keys]) => (
              <div
                key={label}
                style={{
                  display: 'flex',
                  alignItems: 'center',
                  justifyContent: 'space-between',
                  padding: '4px 0',
                  fontSize: 'var(--font-size-sm)',
                }}
              >
                <span>{label}</span>
                <kbd
                  style={{
                    padding: '2px 7px',
                    borderRadius: 'var(--radius-inline)',
                    border: '1px solid var(--color-border)',
                    background: 'var(--color-bg-canvas)',
                    fontSize: 'var(--font-size-xs)',
                  }}
                >
                  {keys}
                </kbd>
              </div>
            ))}
          </section>
        ))}
      </div>
    </Modal>
  );
}

export function DownloadAppsModal() {
  const { closeModal } = useApp();
  return (
    <Modal
      title="Download apps"
      size="small"
      onClose={closeModal}
      footer={
        <button type="button" className="button" onClick={closeModal}>
          Close
        </button>
      }
    >
      <p>No packaged build is published on this server yet.</p>
      <a href="https://github.com/moonbitlang/openseek/releases" target="_blank" rel="noreferrer">
        All releases on GitHub
      </a>
    </Modal>
  );
}
