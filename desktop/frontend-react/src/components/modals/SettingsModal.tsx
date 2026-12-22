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
    <Modal title="Settings" onClose={closeModal}>
      <div className="settings-layout">
        <div role="tablist" aria-label="Preferences" className="settings-nav">
          {(['general', 'appearance', 'engine', 'data'] as SettingsTab[]).map((t) => (
            <button
              key={t}
              type="button"
              role="tab"
              className="settings-nav-btn"
              aria-selected={tab === t}
              onClick={() => setTab(t)}
            >
              <SettingsIcon size={15} />
              <span>{t[0].toUpperCase() + t.slice(1)}</span>
            </button>
          ))}
        </div>

        <div className="settings-pane">
          {tab === 'general' && (
            <>
              <div className="settings-account-card">
                <div style={{ display: 'flex', alignItems: 'center', gap: 12 }}>
                  <AccountIcon size={24} />
                  <div className="settings-row-info">
                    <strong>MoonBit 365 account</strong>
                    <small>
                      {account
                        ? `Signed in as ${account.login}`
                        : 'Sign in for remote access, cloud sync, and cloud MCP.'}
                    </small>
                  </div>
                </div>
                {account ? (
                  <button type="button" className="btn-outline" onClick={() => void signOut()}>
                    Sign out
                  </button>
                ) : (
                  <button type="button" className="btn-primary" onClick={() => void signIn()}>
                    Sign in
                  </button>
                )}
              </div>

              <div>
                <h3 style={{ margin: '0 0 6px', fontSize: '0.96em' }}>Preferences</h3>

                <div className="settings-row">
                  <div className="settings-row-info">
                    <strong>Language</strong>
                    <small>Display language for the app interface.</small>
                  </div>
                  <select
                    aria-label="Language"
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

                <div className="settings-row">
                  <div className="settings-row-info">
                    <strong>Notification position</strong>
                    <small>Corner where in-app alert popups appear.</small>
                  </div>
                  <select
                    aria-label="Notification position"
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

                <div className="settings-row">
                  <div className="settings-row-info">
                    <strong>Keyboard shortcuts</strong>
                    <small>View navigation, panel, and composer shortcuts.</small>
                  </div>
                  <button
                    type="button"
                    className="btn-outline"
                    onClick={() => openModal({ kind: 'shortcuts' })}
                  >
                    View shortcuts ⌘ /
                  </button>
                </div>
              </div>
            </>
          )}

          {tab === 'appearance' && (
            <>
              <div>
                <h3 style={{ margin: '0 0 6px', fontSize: '0.96em' }}>Theme &amp; typography</h3>
                <div className="settings-row">
                  <div className="settings-row-info">
                    <strong>Theme</strong>
                    <small>Choose light, dark, or match your system.</small>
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
                <div className="settings-row">
                  <div className="settings-row-info">
                    <strong>Font size</strong>
                    <small>Base interface text size.</small>
                  </div>
                  <select
                    aria-label="Font size"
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
                <h3 style={{ margin: '0 0 6px', fontSize: '0.96em' }}>Workspace layout</h3>
                <div className="settings-row">
                  <div className="settings-row-info">
                    <strong>Sidebar layout</strong>
                    <small>Switch between project overview and active focus mode.</small>
                  </div>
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
                <div className="settings-row">
                  <div className="settings-row-info">
                    <strong>File tree</strong>
                    <small>Where the workspace explorer docks.</small>
                  </div>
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
                <div className="settings-row">
                  <div className="settings-row-info">
                    <strong>Conversation view</strong>
                    <small>Control transcript density.</small>
                  </div>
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
            </>
          )}

          {tab === 'engine' && engineSettings && (
            <>
              <div>
                <h3 style={{ margin: '0 0 6px', fontSize: '0.96em' }}>API &amp; models</h3>
                <div className="settings-row">
                  <div className="settings-row-info">
                    <strong>Provider</strong>
                  </div>
                  <select
                    aria-label="Provider"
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

                <div className="settings-row">
                  <input
                    type="password"
                    style={{ flex: 1 }}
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
                    className="btn-outline"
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
                    className="btn-primary"
                    onClick={async () => {
                      await saveEngineSettings({ apiKey: apiKeyDraft });
                      setApiKeyDraft('');
                    }}
                  >
                    Save API key
                  </button>
                </div>
                {testResult && <small style={{ color: 'var(--green)' }}>{testResult}</small>}
              </div>

              <div>
                <h3 style={{ margin: '0 0 6px', fontSize: '0.96em' }}>Agent behavior</h3>
                <div className="settings-row">
                  <div className="settings-row-info">
                    <strong>Additional prompt</strong>
                  </div>
                  <select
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
                <div className="settings-row">
                  <div className="settings-row-info">
                    <strong>Max steps</strong>
                  </div>
                  <input
                    type="number"
                    style={{ width: 100 }}
                    value={engineSettings.maxSteps}
                    onChange={(e) =>
                      void saveEngineSettings({ maxSteps: Number(e.target.value) || 1000 })
                    }
                  />
                </div>
                <div className="settings-row">
                  <div className="settings-row-info">
                    <strong>Follow-up messages</strong>
                  </div>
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
            </>
          )}

          {tab === 'data' && (
            <div>
              <h3 style={{ margin: '0 0 6px', fontSize: '0.96em' }}>Archived conversations</h3>
              <p style={{ color: 'var(--text-muted)', fontSize: '0.88em' }}>
                {archived.length} archived conversations · Hidden from the sidebar. Restore anytime
                or delete permanently.
              </p>
              {archived.length === 0 ? (
                <p style={{ color: 'var(--text-muted)' }}>No archived chats.</p>
              ) : (
                <ul>
                  {archived.map((s) => (
                    <li key={s.id} className="settings-row">
                      <span>{s.title}</span>
                      <div style={{ display: 'flex', gap: 6 }}>
                        <button
                          type="button"
                          className="btn-outline"
                          onClick={() => void archiveSession(s.id, false)}
                        >
                          Restore
                        </button>
                        <button
                          type="button"
                          className="btn-outline"
                          onClick={() => void deleteSession(s.id)}
                        >
                          Delete permanently
                        </button>
                      </div>
                    </li>
                  ))}
                </ul>
              )}
            </div>
          )}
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
      onClose={closeModal}
      footer={
        <>
          <span style={{ marginRight: 'auto', color: 'var(--text-muted)', fontSize: '0.85em' }}>
            Press ⌘ / anytime to toggle · Esc Close
          </span>
          <button type="button" className="btn-outline" onClick={closeModal}>
            Close
          </button>
        </>
      }
    >
      {sections.map((sec) => (
        <section key={sec.heading}>
          <h3 style={{ fontSize: '0.78em', color: 'var(--text-muted)', margin: '4px 0 8px' }}>
            {sec.heading}
          </h3>
          {sec.items.map(([label, keys]) => (
            <div key={label} className="settings-row" style={{ padding: '7px 0' }}>
              <span>{label}</span>
              <kbd
                style={{
                  padding: '2px 7px',
                  borderRadius: 6,
                  border: '1px solid var(--border-strong)',
                  background: 'var(--bg-subtle)',
                  fontSize: '0.85em',
                }}
              >
                {keys}
              </kbd>
            </div>
          ))}
        </section>
      ))}
    </Modal>
  );
}

export function DownloadAppsModal() {
  const { closeModal } = useApp();
  return (
    <Modal
      title="Download apps"
      onClose={closeModal}
      footer={
        <button type="button" className="btn-outline" onClick={closeModal}>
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
