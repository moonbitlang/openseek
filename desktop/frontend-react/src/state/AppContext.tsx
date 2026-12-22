import React, { createContext, useCallback, useContext, useEffect, useState } from 'react';
import type { HostClient } from '../services/hostClient';
import type {
  AccountUser,
  ActiveModal,
  AppRoute,
  ConnectionStatus,
  Device,
  EngineSettings,
  Project,
  SessionSummary,
} from '../types/domain';

interface AppContextValue {
  client: HostClient;
  // Auth & Connection
  account: AccountUser | null;
  devices: Device[];
  activeDeviceId: string;
  connectionStatus: ConnectionStatus;
  signIn: () => Promise<void>;
  signOut: () => Promise<void>;

  // Navigation
  route: AppRoute;
  navigate: (route: AppRoute) => void;

  // Sidebar data (Projects & Sessions)
  projects: Project[];
  sessions: SessionSummary[];
  refreshWorkspaceData: () => Promise<void>;
  addProject: (path: string) => Promise<void>;
  detachProject: (path: string) => Promise<void>;
  pinSession: (sessionId: string, pinned: boolean) => Promise<void>;
  renameSession: (sessionId: string, title: string) => Promise<void>;
  archiveSession: (sessionId: string, archived: boolean) => Promise<void>;
  deleteSession: (sessionId: string) => Promise<void>;

  // Shell layout chrome
  sidebarOpen: boolean;
  setSidebarOpen: React.Dispatch<React.SetStateAction<boolean>>;
  rightPanelOpen: boolean;
  setRightPanelOpen: React.Dispatch<React.SetStateAction<boolean>>;
  rightPanelExpanded: boolean;
  setRightPanelExpanded: React.Dispatch<React.SetStateAction<boolean>>;
  terminalOpen: boolean;
  setTerminalOpen: React.Dispatch<React.SetStateAction<boolean>>;
  terminalMaximized: boolean;
  setTerminalMaximized: React.Dispatch<React.SetStateAction<boolean>>;
  overviewVisible: boolean;
  setOverviewVisible: React.Dispatch<React.SetStateAction<boolean>>;

  // Modals
  activeModal: ActiveModal;
  openModal: (modal: Exclude<ActiveModal, null>) => void;
  closeModal: () => void;

  // Host engine settings
  engineSettings: EngineSettings | null;
  saveEngineSettings: (patch: Partial<EngineSettings> & { apiKey?: string }) => Promise<void>;
}

const AppContext = createContext<AppContextValue | null>(null);

export function AppProvider({
  client,
  initialRoute = { kind: 'device_new_chat', deviceId: 'host' },
  children,
}: {
  client: HostClient;
  initialRoute?: AppRoute;
  children: React.ReactNode;
}) {
  const [account, setAccount] = useState<AccountUser | null>(null);
  const [devices, setDevices] = useState<Device[]>([]);
  const [connectionStatus] = useState<ConnectionStatus>('connected');
  const [route, setRoute] = useState<AppRoute>(initialRoute);

  const [projects, setProjects] = useState<Project[]>([]);
  const [sessions, setSessions] = useState<SessionSummary[]>([]);
  const [engineSettings, setEngineSettings] = useState<EngineSettings | null>(null);

  // Shell chrome state (auto-collapse sidebar on narrow viewport)
  const [sidebarOpen, setSidebarOpen] = useState(() =>
    typeof window !== 'undefined' ? window.innerWidth >= 768 : true,
  );
  const [rightPanelOpen, setRightPanelOpen] = useState(false);
  const [rightPanelExpanded, setRightPanelExpanded] = useState(false);
  const [terminalOpen, setTerminalOpen] = useState(false);
  const [terminalMaximized, setTerminalMaximized] = useState(false);
  const [overviewVisible, setOverviewVisible] = useState(true);
  const [activeModal, setActiveModal] = useState<ActiveModal>(null);

  const activeDeviceId =
    route.kind === 'device_new_chat' || route.kind === 'device_session'
      ? route.deviceId
      : 'host';

  const refreshWorkspaceData = useCallback(async () => {
    const [acc, devs, projs, sess, eng] = await Promise.all([
      client.getAccount(),
      client.listDevices(),
      client.listProjects(),
      client.listSessions(),
      client.getEngineSettings(),
    ]);
    setAccount(acc);
    setDevices(devs);
    setProjects(projs);
    setSessions(sess);
    setEngineSettings(eng);
  }, [client]);

  useEffect(() => {
    void refreshWorkspaceData();
  }, [refreshWorkspaceData]);

  const signIn = useCallback(async () => {
    const user = await client.signIn();
    setAccount(user);
    await refreshWorkspaceData();
  }, [client, refreshWorkspaceData]);

  const signOut = useCallback(async () => {
    await client.signOut();
    setAccount(null);
  }, [client]);

  const addProject = useCallback(
    async (projectPath: string) => {
      await client.addProject(projectPath);
      setProjects(await client.listProjects());
    },
    [client],
  );

  const detachProject = useCallback(
    async (projectPath: string) => {
      await client.detachProject(projectPath);
      setProjects(await client.listProjects());
    },
    [client],
  );

  const pinSession = useCallback(
    async (sessionId: string, pinned: boolean) => {
      await client.pinSession(sessionId, pinned);
      setSessions(await client.listSessions());
    },
    [client],
  );

  const renameSession = useCallback(
    async (sessionId: string, title: string) => {
      await client.renameSession(sessionId, title);
      setSessions(await client.listSessions());
    },
    [client],
  );

  const archiveSession = useCallback(
    async (sessionId: string, archived: boolean) => {
      await client.archiveSession(sessionId, archived);
      setSessions(await client.listSessions());
    },
    [client],
  );

  const deleteSession = useCallback(
    async (sessionId: string) => {
      await client.deleteSession(sessionId);
      setSessions(await client.listSessions());
      setRoute((prev) =>
        prev.kind === 'device_session' && prev.sessionId === sessionId
          ? { kind: 'device_new_chat', deviceId: prev.deviceId }
          : prev,
      );
    },
    [client],
  );

  const saveEngineSettings = useCallback(
    async (patch: Partial<EngineSettings> & { apiKey?: string }) => {
      const updated = await client.saveEngineSettings(patch);
      setEngineSettings(updated);
    },
    [client],
  );

  return (
    <AppContext.Provider
      value={{
        client,
        account,
        devices,
        activeDeviceId,
        connectionStatus,
        signIn,
        signOut,
        route,
        navigate: setRoute,
        projects,
        sessions,
        refreshWorkspaceData,
        addProject,
        detachProject,
        pinSession,
        renameSession,
        archiveSession,
        deleteSession,
        sidebarOpen,
        setSidebarOpen,
        rightPanelOpen,
        setRightPanelOpen,
        rightPanelExpanded,
        setRightPanelExpanded,
        terminalOpen,
        setTerminalOpen,
        terminalMaximized,
        setTerminalMaximized,
        overviewVisible,
        setOverviewVisible,
        activeModal,
        openModal: setActiveModal,
        closeModal: () => setActiveModal(null),
        engineSettings,
        saveEngineSettings,
      }}
    >
      {children}
    </AppContext.Provider>
  );
}

export function useApp(): AppContextValue {
  const ctx = useContext(AppContext);
  if (!ctx) throw new Error('useApp must be used within AppProvider');
  return ctx;
}
