import { useEffect } from 'react';
import { useApp } from '../state/AppContext';
import { useDock } from '../state/DockContext';
import { usePreferences } from '../state/PreferencesContext';

/**
 * Global keyboard shortcuts matching the Shortcuts modal observed in the UI:
 * General: ⌘N, ⌘O, ⌘., ⌘/, ⌘+, ⌘-
 * Navigation & Panels: ⌘P, ⌘T, ⌘⇧F, ⌘B, ⌘⇧B, ⌘J / ⌃`
 */
export function useGlobalShortcuts() {
  const {
    activeDeviceId,
    navigate,
    openModal,
    closeModal,
    activeModal,
    setSidebarOpen,
    setRightPanelOpen,
    setTerminalOpen,
  } = useApp();
  const { setActiveExplorerView, setExplorerOpen } = useDock();
  const { increaseFontSize, decreaseFontSize } = usePreferences();

  useEffect(() => {
    const onKeyDown = (e: KeyboardEvent) => {
      const mod = e.metaKey || e.ctrlKey;

      if (e.ctrlKey && e.key === '`') {
        e.preventDefault();
        setTerminalOpen((v) => !v);
        return;
      }

      if (!mod) return;

      const key = e.key.toLowerCase();
      if (key === 'n' && !e.shiftKey) {
        e.preventDefault();
        navigate({ kind: 'device_new_chat', deviceId: activeDeviceId });
      } else if (key === 'o' && !e.shiftKey) {
        e.preventDefault();
        openModal({ kind: 'add_project' });
      } else if (key === '.') {
        e.preventDefault();
        openModal({ kind: 'settings', tab: 'general' });
      } else if (key === '/') {
        e.preventDefault();
        if (activeModal?.kind === 'shortcuts') closeModal();
        else openModal({ kind: 'shortcuts' });
      } else if (key === '=' || key === '+') {
        e.preventDefault();
        increaseFontSize();
      } else if (key === '-') {
        e.preventDefault();
        decreaseFontSize();
      } else if (key === 'p' && !e.shiftKey) {
        e.preventDefault();
        openModal({ kind: 'quick_open_files' });
      } else if (key === 't' && !e.shiftKey) {
        e.preventDefault();
        openModal({ kind: 'quick_open_symbols' });
      } else if (key === 'f' && e.shiftKey) {
        e.preventDefault();
        setRightPanelOpen(true);
        setExplorerOpen(true);
        setActiveExplorerView('search');
      } else if (key === 'b' && !e.shiftKey) {
        e.preventDefault();
        setSidebarOpen((v) => !v);
      } else if (key === 'b' && e.shiftKey) {
        e.preventDefault();
        setRightPanelOpen((v) => !v);
      } else if (key === 'j' && !e.shiftKey) {
        e.preventDefault();
        setTerminalOpen((v) => !v);
      }
    };

    window.addEventListener('keydown', onKeyDown);
    return () => window.removeEventListener('keydown', onKeyDown);
  }, [
    activeDeviceId,
    activeModal,
    closeModal,
    decreaseFontSize,
    increaseFontSize,
    navigate,
    openModal,
    setActiveExplorerView,
    setExplorerOpen,
    setRightPanelOpen,
    setSidebarOpen,
    setTerminalOpen,
  ]);
}
