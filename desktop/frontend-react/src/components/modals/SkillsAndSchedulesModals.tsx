import React, { useEffect, useState } from 'react';
import { useApp } from '../../state/AppContext';
import type { ScheduledTask, SkillItem } from '../../types/domain';
import { SearchIcon } from '../ui/Icons';
import { Modal, Switch } from '../ui/Primitives';

export function SkillsModal() {
  const { client, devices, activeDeviceId, closeModal } = useApp();
  const [selectedDeviceId, setSelectedDeviceId] = useState(activeDeviceId);
  const [tab, setTab] = useState<'discover' | 'installed'>('discover');
  const [search, setSearch] = useState('');
  const [skills, setSkills] = useState<SkillItem[]>([]);
  const [detailSkill, setDetailSkill] = useState<SkillItem | null>(null);

  const load = () => {
    void client.listSkills(selectedDeviceId).then(setSkills);
  };

  useEffect(load, [client, selectedDeviceId]);

  const installedCount = skills.filter((s) => s.installed).length;
  const visible = skills.filter((s) => {
    if (tab === 'installed' && !s.installed) return false;
    if (tab === 'discover' && s.installed) return false;
    if (search.trim()) {
      const q = search.toLowerCase();
      return s.name.toLowerCase().includes(q) || s.description.toLowerCase().includes(q);
    }
    return true;
  });

  return (
    <>
      <Modal title="Skills" size="large" onClose={closeModal}>
        <div className="skills-page" style={{ display: 'flex', flexDirection: 'column', gap: 'var(--space-5)' }}>
          <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between' }}>
            <select
              aria-label="Library"
              className="field-surface"
              style={{ padding: '6px 10px' }}
              value={selectedDeviceId}
              onChange={(e) => setSelectedDeviceId(e.target.value)}
            >
              {devices.map((d) => (
                <option key={d.id} value={d.id}>
                  {d.name}
                </option>
              ))}
            </select>
            <button type="button" className="ghost-control" onClick={load}>
              Refresh catalog
            </button>
          </div>

          <div style={{ display: 'flex', alignItems: 'center', gap: 'var(--space-5)' }}>
            <div role="tablist" style={{ display: 'flex', gap: 'var(--space-5)' }}>
              <button
                type="button"
                role="tab"
                aria-selected={tab === 'discover'}
                style={{
                  padding: '6px 2px',
                  borderRadius: 0,
                  borderBottom: tab === 'discover' ? '2px solid var(--color-text-primary)' : '2px solid transparent',
                  color: tab === 'discover' ? 'var(--color-text-primary)' : 'var(--color-text-muted)',
                  fontWeight: 500,
                }}
                onClick={() => setTab('discover')}
              >
                Discover
              </button>
              <button
                type="button"
                role="tab"
                aria-selected={tab === 'installed'}
                style={{
                  padding: '6px 2px',
                  borderRadius: 0,
                  borderBottom: tab === 'installed' ? '2px solid var(--color-text-primary)' : '2px solid transparent',
                  color: tab === 'installed' ? 'var(--color-text-primary)' : 'var(--color-text-muted)',
                  fontWeight: 500,
                }}
                onClick={() => setTab('installed')}
              >
                Installed {installedCount}
              </button>
            </div>

            <div
              style={{
                flex: 1,
                display: 'flex',
                alignItems: 'center',
                gap: 'var(--space-3)',
                padding: '6px 10px',
                borderRadius: 'var(--radius-control)',
                background: 'var(--color-bg-subtle)',
              }}
            >
              <SearchIcon size={14} />
              <input
                type="search"
                placeholder="Search skills…"
                style={{ border: 0, padding: 0, width: '100%' }}
                value={search}
                onChange={(e) => setSearch(e.target.value)}
              />
            </div>
          </div>

          <div style={{ fontSize: 'var(--font-size-xs)', color: 'var(--color-text-muted)' }}>
            Results: {visible.length}
          </div>

          <div className="skills-grid" style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fill, minmax(260px, 1fr))', gap: 'var(--space-5)' }}>
            {visible.map((skill) => (
              <div
                key={skill.id}
                className="card-surface"
                style={{ padding: 'var(--space-5)', display: 'flex', flexDirection: 'column', gap: 'var(--space-4)' }}
              >
                <button
                  type="button"
                  style={{
                    display: 'flex',
                    flexDirection: 'column',
                    alignItems: 'flex-start',
                    gap: 'var(--space-2)',
                    padding: 0,
                    textAlign: 'left',
                  }}
                  onClick={() => setDetailSkill(skill)}
                >
                  <strong style={{ fontSize: 'var(--font-size-md)' }}>{skill.name}</strong>
                  <span style={{ fontSize: 'var(--font-size-sm)', color: 'var(--color-text-muted)' }}>
                    {skill.description}
                  </span>
                </button>
                <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', marginTop: 'auto', paddingTop: 'var(--space-3)' }}>
                  <span style={{ fontSize: 'var(--font-size-xs)', color: 'var(--color-text-muted)' }}>MoonBit</span>
                  {skill.installed ? (
                    <Switch
                      label={`Enable ${skill.name}`}
                      checked={skill.enabled}
                      onChange={async (enabled) => {
                        await client.setSkillEnabled(selectedDeviceId, skill.id, enabled);
                        load();
                      }}
                    />
                  ) : (
                    <button
                      type="button"
                      className="button"
                      onClick={async () => {
                        await client.installSkill(selectedDeviceId, skill.id);
                        load();
                      }}
                    >
                      Install
                    </button>
                  )}
                </div>
              </div>
            ))}
          </div>
        </div>
      </Modal>

      {detailSkill && (
        <Modal title="Skill details" size="medium" onClose={() => setDetailSkill(null)}>
          <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', marginBottom: 'var(--space-5)' }}>
            <h3 style={{ margin: 0 }}>{detailSkill.packageRef ?? detailSkill.name}</h3>
            {!detailSkill.installed && (
              <button
                type="button"
                className="button primary"
                onClick={async () => {
                  await client.installSkill(selectedDeviceId, detailSkill.id);
                  load();
                  setDetailSkill(null);
                }}
              >
                Install
              </button>
            )}
          </div>
          {detailSkill.metadata && (
            <dl style={{ display: 'grid', gridTemplateColumns: '120px 1fr', gap: 6, margin: '0 0 var(--space-5)' }}>
              {Object.entries(detailSkill.metadata).map(([k, v]) => (
                <React.Fragment key={k}>
                  <dt style={{ color: 'var(--color-text-muted)' }}>{k}</dt>
                  <dd style={{ margin: 0 }}>{v}</dd>
                </React.Fragment>
              ))}
            </dl>
          )}
          {detailSkill.skillMarkdown && (
            <div>
              <button
                type="button"
                className="button"
                onClick={() => void navigator.clipboard?.writeText(detailSkill.skillMarkdown!)}
              >
                Copy SKILL.md
              </button>
              <pre
                style={{
                  background: 'var(--color-bg-surface)',
                  padding: 'var(--space-5)',
                  borderRadius: 'var(--radius-control)',
                  overflowX: 'auto',
                }}
              >
                {detailSkill.skillMarkdown}
              </pre>
            </div>
          )}
        </Modal>
      )}
    </>
  );
}

export function ScheduledModal() {
  const { client, devices, projects, activeDeviceId, closeModal } = useApp();
  const [selectedDeviceId, setSelectedDeviceId] = useState(activeDeviceId);
  const [tasks, setTasks] = useState<ScheduledTask[]>([]);
  const [creating, setCreating] = useState(false);

  const [name, setName] = useState('');
  const [workingDirectory, setWorkingDirectory] = useState<string>('auto');
  const [taskPrompt, setTaskPrompt] = useState('');
  const [cadenceKind, setCadenceKind] = useState<'every' | 'once'>('every');
  const [intervalMinutes, setIntervalMinutes] = useState(60);
  const [timeoutMinutes, setTimeoutMinutes] = useState(15);
  const [model, setModel] = useState('deepseek-flash');

  const load = () => {
    void client.listSchedules(selectedDeviceId).then(setTasks);
  };

  useEffect(load, [client, selectedDeviceId]);

  const submitSchedule = async (runNow: boolean) => {
    await client.saveSchedule(
      {
        name,
        deviceId: selectedDeviceId,
        workingDirectory,
        taskPrompt,
        cadenceKind,
        intervalMinutes,
        timeoutMinutes,
        model,
        enabled: true,
      },
      runNow,
    );
    setCreating(false);
    setName('');
    setTaskPrompt('');
    load();
  };

  return (
    <Modal title="Scheduled tasks" size="large" onClose={closeModal}>
      {creating ? (
        <form
          style={{ display: 'flex', flexDirection: 'column', gap: 'var(--space-4)' }}
          onSubmit={(e) => {
            e.preventDefault();
            void submitSchedule(false);
          }}
        >
          <h3 style={{ margin: 0 }}>Details</h3>
          <input type="text" className="field-surface" style={{ padding: '8px 10px' }} placeholder="Name" value={name} onChange={(e) => setName(e.target.value)} required />
          <select
            aria-label="Working directory"
            className="field-surface"
            style={{ padding: '8px 10px' }}
            value={workingDirectory}
            onChange={(e) => setWorkingDirectory(e.target.value)}
          >
            <option value="auto">Automatically create</option>
            {projects.map((p) => (
              <option key={p.path} value={p.path}>
                {p.path}
              </option>
            ))}
          </select>
          <textarea
            className="field-surface"
            style={{ padding: '8px 10px' }}
            placeholder="Task"
            rows={3}
            value={taskPrompt}
            onChange={(e) => setTaskPrompt(e.target.value)}
            required
          />

          <h3 style={{ margin: 'var(--space-3) 0 0' }}>Schedule &amp; limits</h3>
          <div style={{ display: 'flex', gap: 'var(--space-3)' }}>
            <select
              className="field-surface"
              style={{ padding: '6px 10px' }}
              value={cadenceKind}
              onChange={(e) => setCadenceKind(e.target.value as 'every' | 'once')}
            >
              <option value="every">Every</option>
              <option value="once">Once</option>
            </select>
            <input
              type="number"
              className="field-surface"
              style={{ width: 90, padding: '6px 10px' }}
              aria-label="Minutes"
              value={intervalMinutes}
              onChange={(e) => setIntervalMinutes(Number(e.target.value))}
            />
            <input
              type="number"
              className="field-surface"
              style={{ width: 90, padding: '6px 10px' }}
              aria-label="Timeout (minutes)"
              value={timeoutMinutes}
              onChange={(e) => setTimeoutMinutes(Number(e.target.value))}
            />
            <select
              className="field-surface"
              style={{ padding: '6px 10px' }}
              value={model}
              onChange={(e) => setModel(e.target.value)}
            >
              <option value="deepseek-flash">DeepSeek Flash</option>
              <option value="deepseek-pro">DeepSeek Pro</option>
            </select>
          </div>

          <div style={{ display: 'flex', justifyContent: 'flex-end', gap: 'var(--space-3)', marginTop: 'var(--space-4)' }}>
            <button type="button" className="button" onClick={() => setCreating(false)}>
              Cancel
            </button>
            <button type="button" className="button" onClick={() => void submitSchedule(true)}>
              Save and run now
            </button>
            <button type="submit" className="button primary">
              Save schedule
            </button>
          </div>
        </form>
      ) : (
        <div style={{ display: 'flex', flexDirection: 'column', gap: 'var(--space-5)' }}>
          <div style={{ display: 'flex', alignItems: 'center', gap: 'var(--space-3)' }}>
            <select
              aria-label="Run on"
              className="field-surface"
              style={{ padding: '6px 10px' }}
              value={selectedDeviceId}
              onChange={(e) => setSelectedDeviceId(e.target.value)}
            >
              {devices.map((d) => (
                <option key={d.id} value={d.id}>
                  {d.name}
                </option>
              ))}
            </select>
            <button type="button" className="button" onClick={load}>
              Refresh
            </button>
            <button
              type="button"
              className="button primary"
              style={{ marginLeft: 'auto' }}
              onClick={() => setCreating(true)}
            >
              + New schedule
            </button>
          </div>

          {tasks.length === 0 ? (
            <p style={{ color: 'var(--color-text-muted)' }}>No scheduled tasks yet.</p>
          ) : (
            <div>
              {tasks.map((t) => (
                <div
                  key={t.id}
                  style={{
                    display: 'flex',
                    justifyContent: 'space-between',
                    padding: 'var(--space-4) 0',
                    borderBottom: '1px solid var(--color-border)',
                  }}
                >
                  <strong>{t.name}</strong>
                  <span style={{ color: 'var(--color-text-muted)' }}>
                    {t.cadenceKind} {t.intervalMinutes}m
                  </span>
                </div>
              ))}
            </div>
          )}
        </div>
      )}
    </Modal>
  );
}
