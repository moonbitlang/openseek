import React, { useEffect, useState } from 'react';
import { useApp } from '../../state/AppContext';
import type { ScheduledTask, SkillItem } from '../../types/domain';
import { Modal, Switch } from '../ui/Primitives';

export function SkillsModal() {
  const { client, devices, activeDeviceId, closeModal } = useApp();
  const [selectedDeviceId, setSelectedDeviceId] = useState(activeDeviceId);
  const [tab, setTab] = useState<'discover' | 'installed'>('discover');
  const [search, setSearch] = useState('');
  const [statusFilter, setStatusFilter] = useState<'all' | 'enabled' | 'disabled'>('all');
  const [skills, setSkills] = useState<SkillItem[]>([]);
  const [detailSkill, setDetailSkill] = useState<SkillItem | null>(null);

  const load = () => {
    void client.listSkills(selectedDeviceId).then(setSkills);
  };

  useEffect(load, [client, selectedDeviceId]);

  const installedCount = skills.filter((s) => s.installed).length;
  const visible = skills.filter((s) => {
    if (tab === 'installed' && !s.installed) return false;
    if (statusFilter === 'enabled' && !s.enabled) return false;
    if (statusFilter === 'disabled' && s.enabled) return false;
    if (search.trim()) {
      const q = search.toLowerCase();
      return s.name.toLowerCase().includes(q) || s.description.toLowerCase().includes(q);
    }
    return true;
  });

  return (
    <>
      <Modal title="Skills" onClose={closeModal}>
        <header>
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
          <button type="button" onClick={load}>
            Refresh catalog
          </button>
        </header>

        <div role="tablist">
          <button
            type="button"
            role="tab"
            aria-selected={tab === 'discover'}
            onClick={() => setTab('discover')}
          >
            Discover
          </button>
          <button
            type="button"
            role="tab"
            aria-selected={tab === 'installed'}
            onClick={() => setTab('installed')}
          >
            Installed ({installedCount})
          </button>
        </div>

        <div>
          <input
            type="search"
            placeholder="Search skills…"
            value={search}
            onChange={(e) => setSearch(e.target.value)}
          />
          <select
            aria-label="Skill status"
            value={statusFilter}
            onChange={(e) => setStatusFilter(e.target.value as 'all' | 'enabled' | 'disabled')}
          >
            <option value="all">All statuses</option>
            <option value="enabled">Enabled</option>
            <option value="disabled">Disabled</option>
          </select>
        </div>

        <ul>
          {visible.map((skill) => (
            <li key={skill.id}>
              <button type="button" onClick={() => setDetailSkill(skill)}>
                <strong>{skill.name}</strong>
                <span>{skill.description}</span>
              </button>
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
                  onClick={async () => {
                    await client.installSkill(selectedDeviceId, skill.id);
                    load();
                  }}
                >
                  Install
                </button>
              )}
            </li>
          ))}
        </ul>
      </Modal>

      {/* Nested Skill details modal */}
      {detailSkill && (
        <Modal title="Skill details" onClose={() => setDetailSkill(null)}>
          <h3>{detailSkill.packageRef ?? detailSkill.name}</h3>
          {!detailSkill.installed && (
            <button
              type="button"
              onClick={async () => {
                await client.installSkill(selectedDeviceId, detailSkill.id);
                load();
                setDetailSkill(null);
              }}
            >
              Install
            </button>
          )}
          {detailSkill.metadata && (
            <dl>
              {Object.entries(detailSkill.metadata).map(([k, v]) => (
                <div key={k}>
                  <dt>{k}</dt>
                  <dd>{v}</dd>
                </div>
              ))}
            </dl>
          )}
          {detailSkill.skillMarkdown && (
            <div>
              <button
                type="button"
                onClick={() => void navigator.clipboard?.writeText(detailSkill.skillMarkdown!)}
              >
                Copy SKILL.md
              </button>
              <pre>{detailSkill.skillMarkdown}</pre>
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

  // New schedule form local state
  const [name, setName] = useState('');
  const [workingDirectory, setWorkingDirectory] = useState<string>('auto');
  const [taskPrompt, setTaskPrompt] = useState('');
  const [cadenceKind, setCadenceKind] = useState<'every' | 'once'>('every');
  const [intervalMinutes, setIntervalMinutes] = useState(60);
  const [timeoutMinutes, setTimeoutMinutes] = useState(15);
  const [model, setModel] = useState('deepseek-pro');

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
          onSubmit={(e) => {
            e.preventDefault();
            void submitSchedule(false);
          }}
        >
          <h3>Details</h3>
          <input placeholder="Name" value={name} onChange={(e) => setName(e.target.value)} required />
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
            value={taskPrompt}
            onChange={(e) => setTaskPrompt(e.target.value)}
            required
          />

          <h3>Schedule &amp; limits</h3>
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
            <option value="deepseek-pro">DeepSeek Pro</option>
            <option value="deepseek-flash">DeepSeek Flash</option>
          </select>

          <footer>
            <button type="button" onClick={() => setCreating(false)}>
              Cancel
            </button>
            <button type="button" onClick={() => void submitSchedule(true)}>
              Save and run now
            </button>
            <button type="submit">Save schedule</button>
          </footer>
        </form>
      ) : (
        <>
          <header>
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
            <button type="button" onClick={load}>
              Refresh
            </button>
            <button type="button" onClick={() => setCreating(true)}>
              + New schedule
            </button>
          </header>

          {tasks.length === 0 ? (
            <p>No scheduled tasks yet.</p>
          ) : (
            <ul>
              {tasks.map((t) => (
                <li key={t.id}>
                  <strong>{t.name}</strong> · {t.cadenceKind} {t.intervalMinutes}m
                </li>
              ))}
            </ul>
          )}
        </>
      )}
    </Modal>
  );
}
