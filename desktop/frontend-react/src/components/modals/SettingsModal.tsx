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
      <div role="tablist" aria-label="Preferences">
        {(['general', 'appearance', 'engine', 'data'] as SettingsTab[]).map((t) => (
          <button
            key={t}
            type="button"
            role="tab"
            aria-selected={tab === t}
            onClick={() => setTab(t)}
          >
            {t[0].toUpperCase() + t.slice(1)}
          </button>
        ))}
      </div>

      {tab === 'general' && (
        <section>
          <h3>MoonBit 365 account</h3>
          {account ? (
            <div>
              <span>Signed in as {account.login}</span>
              <button type="button" onClick={() => void signOut()}>
                Sign out
              </button>
            </div>
          ) : (
            <div>
              <p>Sign in for remote access, cloud sync, and cloud MCP.</p>
              <button type="button" onClick={() => void signIn()}>
                Sign in
              </button>
            </div>
          )}

          <h3>Preferences</h3>
          <label>
            Language
            <select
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
          </label>

          <label>
            Notification position
            <select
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
          </label>

          <button type="button" onClick={() => openModal({ kind: 'shortcuts' })}>
            View shortcuts ⌘ /
          </button>
        </section>
      )}

      {tab === 'appearance' && (
        <section>
          <h3>Theme &amp; typography</h3>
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

          <label>
            Font size
            <select
              value={preferences.fontSize}
              onChange={(e) => updatePreferences({ fontSize: Number(e.target.value) })}
            >
              {Array.from({ length: 11 }, (_, i) => 12 + i).map((px) => (
                <option key={px} value={px}>
                  {px}px
                </option>
              ))}
            </select>
          </label>

          <h3>Workspace layout</h3>
          <SegmentedControl<SidebarLayout>
            label="Sidebar layout"
            value={preferences.sidebarLayout}
            options={[
              { value: 'overview', label: 'Overview' },
              { value: 'focus', label: 'Focus' },
            ]}
            onChange={(sidebarLayout) => updatePreferences({ sidebarLayout })}
          />
          <SegmentedControl<FileTreePlacement>
            label="File tree"
            value={preferences.fileTreePlacement}
            options={[
              { value: 'right', label: 'Right sidebar' },
              { value: 'bottom', label: 'Bottom panel' },
            ]}
            onChange={(fileTreePlacement) => updatePreferences({ fileTreePlacement })}
          />
          <SegmentedControl<ConversationViewMode>
            label="Conversation view"
            value={preferences.conversationView}
            options={[
              { value: 'minimal', label: 'Minimal' },
              { value: 'detail', label: 'Detail' },
            ]}
            onChange={(conversationView) => updatePreferences({ conversationView })}
          />
        </section>
      )}

      {tab === 'engine' && engineSettings && (
        <section>
          <h3>API &amp; models</h3>
          <label>
            Provider
            <select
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
          </label>

          <div>
            <input
              type="password"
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
              onClick={async () => {
                await saveEngineSettings({ apiKey: apiKeyDraft });
                setApiKeyDraft('');
              }}
            >
              Save API key
            </button>
            {testResult && <span>{testResult}</span>}
          </div>

          <h3>Agent behavior</h3>
          <label>
            Additional prompt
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
          </label>

          <label>
            Max steps
            <input
              type="number"
              value={engineSettings.maxSteps}
              onChange={(e) => void saveEngineSettings({ maxSteps: Number(e.target.value) || 1000 })}
            />
          </label>

          <SegmentedControl<FollowupBehavior>
            label="Follow-up messages"
            value={engineSettings.followupBehavior}
            options={[
              { value: 'steer', label: 'Steer' },
              { value: 'queue', label: 'Queue' },
            ]}
            onChange={(followupBehavior) => void saveEngineSettings({ followupBehavior })}
          />
        </section>
      )}

      {tab === 'data' && (
        <section>
          <h3>Archived conversations</h3>
          <p>
            {archived.length} archived conversations · Hidden from the sidebar. Restore anytime or
            delete permanently.
          </p>
          {archived.length === 0 ? (
            <p>No archived chats.</p>
          ) : (
            <ul>
              {archived.map((s) => (
                <li key={s.id}>
                  <span>{s.title}</span>
                  <button type="button" onClick={() => void archiveSession(s.id, false)}>
                    Restore
                  </button>
                  <button type="button" onClick={() => void deleteSession(s.id)}>
                    Delete permanently
                  </button>
                </li>
              ))}
            </ul>
          )}
        </section>
      )}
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
          <span>Press ⌘ / anytime to toggle · Esc Close</span>
          <button type="button" onClick={closeModal}>
            Close
          </button>
        </>
      }
    >
      {sections.map((sec) => (
        <section key={sec.heading}>
          <h3>{sec.heading}</h3>
          <dl>
            {sec.items.map(([label, keys]) => (
              <div key={label}>
                <dt>{label}</dt>
                <dd>
                  <kbd>{keys}</kbd>
                </dd>
              </div>
            ))}
          </dl>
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
        <button type="button" onClick={closeModal}>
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
