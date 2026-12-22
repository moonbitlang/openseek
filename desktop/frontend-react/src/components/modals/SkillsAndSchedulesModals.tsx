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
      <Modal title="Skills" onClose={closeModal}>
        <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between' }}>
          <select
            aria-label="Library"
            value={selectedDeviceId}
            onChange={(e) => setSelectedDeviceId(e.target.value)}
          >
            {devices.map((d) => (
              <option key={d.id} value={d.id}>
                {d.name}
              </option>
            ))}
          </select>
          <button type="button" className="btn-ghost-muted" onClick={load}>
            Refresh catalog
          </button>
        </div>

        <div className="skills-tabs-bar">
          <div role="tablist" style={{ display: 'flex', gap: 16 }}>
            <button
              type="button"
              role="tab"
              className="skills-tab"
              aria-selected={tab === 'discover'}
              onClick={() => setTab('discover')}
            >
              Discover
            </button>
            <button
              type="button"
              role="tab"
              className="skills-tab"
              aria-selected={tab === 'installed'}
              onClick={() => setTab('installed')}
            >
              Installed {installedCount}
            </button>
          </div>

          <div className="sidebar-search" style={{ flex: 1 }}>
            <SearchIcon size={14} />
            <input
              type="search"
              placeholder="Search skills…"
              value={search}
              onChange={(e) => setSearch(e.target.value)}
            />
          </div>
        </div>

        <span style={{ fontSize: '0.84em', color: 'var(--text-muted)' }}>
          Results: {visible.length}
        </span>

        <div className="skills-grid">
          {visible.map((skill) => (
            <div key={skill.id} className="skill-card">
              <button
                type="button"
                style={{
                  flexDirection: 'column',
                  alignItems: 'flex-start',
                  padding: 0,
                  background: 'transparent',
                  textAlign: 'left',
                }}
                onClick={() => setDetailSkill(skill)}
              >
                <strong style={{ fontSize: '1em' }}>{skill.name}</strong>
                <span style={{ fontSize: '0.88em', color: 'var(--text-muted)' }}>
                  {skill.description}
                </span>
              </button>
              <div className="skill-card-footer">
                <span>MoonBit</span>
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
                    className="btn-outline"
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
      </Modal>

      {detailSkill && (
        <Modal title="Skill details" onClose={() => setDetailSkill(null)}>
          <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between' }}>
            <h3 style={{ margin: 0 }}>{detailSkill.packageRef ?? detailSkill.name}</h3>
            {!detailSkill.installed && (
              <button
                type="button"
                className="btn-primary"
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
            <dl style={{ display: 'grid', gridTemplateColumns: '120px 1fr', gap: 6, margin: 0 }}>
              {Object.entries(detailSkill.metadata).map(([k, v]) => (
                <React.Fragment key={k}>
                  <dt style={{ color: 'var(--text-muted)' }}>{k}</dt>
                  <dd style={{ margin: 0 }}>{v}</dd>
                </React.Fragment>
              ))}
            </dl>
          )}
          {detailSkill.skillMarkdown && (
            <div>
              <button
                type="button"
                className="btn-outline"
                onClick={() => void navigator.clipboard?.writeText(detailSkill.skillMarkdown!)}
              >
                Copy SKILL.md
              </button>
              <pre
                style={{
                  background: 'var(--bg-subtle)',
                  padding: 12,
                  borderRadius: 8,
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
    <Modal title="Scheduled tasks" onClose={closeModal}>
      {creating ? (
        <form
          style={{ display: 'flex', flexDirection: 'column', gap: 10 }}
          onSubmit={(e) => {
            e.preventDefault();
            void submitSchedule(false);
          }}
        >
          <h3 style={{ margin: 0 }}>Details</h3>
          <input type="text" placeholder="Name" value={name} onChange={(e) => setName(e.target.value)} required />
          <select
            aria-label="Working directory"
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
            placeholder="Task"
            rows={3}
            value={taskPrompt}
            onChange={(e) => setTaskPrompt(e.target.value)}
            required
          />

          <h3 style={{ margin: '6px 0 0' }}>Schedule &amp; limits</h3>
          <div style={{ display: 'flex', gap: 8 }}>
            <select
              value={cadenceKind}
              onChange={(e) => setCadenceKind(e.target.value as 'every' | 'once')}
            >
              <option value="every">Every</option>
              <option value="once">Once</option>
            </select>
            <input
              type="number"
              aria-label="Minutes"
              value={intervalMinutes}
              onChange={(e) => setIntervalMinutes(Number(e.target.value))}
            />
            <input
              type="number"
              aria-label="Timeout (minutes)"
              value={timeoutMinutes}
              onChange={(e) => setTimeoutMinutes(Number(e.target.value))}
            />
            <select value={model} onChange={(e) => setModel(e.target.value)}>
              <option value="deepseek-flash">DeepSeek Flash</option>
              <option value="deepseek-pro">DeepSeek Pro</option>
            </select>
          </div>

          <div style={{ display: 'flex', justifyContent: 'flex-end', gap: 8, marginTop: 8 }}>
            <button type="button" className="btn-outline" onClick={() => setCreating(false)}>
              Cancel
            </button>
            <button type="button" className="btn-outline" onClick={() => void submitSchedule(true)}>
              Save and run now
            </button>
            <button type="submit" className="btn-primary">
              Save schedule
            </button>
          </div>
        </form>
      ) : (
        <>
          <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
            <select
              aria-label="Run on"
              value={selectedDeviceId}
              onChange={(e) => setSelectedDeviceId(e.target.value)}
            >
              {devices.map((d) => (
                <option key={d.id} value={d.id}>
                  {d.name}
                </option>
              ))}
            </select>
            <button type="button" className="btn-outline" onClick={load}>
              Refresh
            </button>
            <button
              type="button"
              className="btn-primary"
              style={{ marginLeft: 'auto' }}
              onClick={() => setCreating(true)}
            >
              + New schedule
            </button>
          </div>

          {tasks.length === 0 ? (
            <p style={{ color: 'var(--text-muted)' }}>No scheduled tasks yet.</p>
          ) : (
            <ul>
              {tasks.map((t) => (
                <li key={t.id} className="settings-row">
                  <strong>{t.name}</strong>
                  <span style={{ color: 'var(--text-muted)' }}>
                    {t.cadenceKind} {t.intervalMinutes}m
                  </span>
                </li>
              ))}
            </ul>
          )}
        </>
      )}
    </Modal>
  );
}
