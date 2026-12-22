import React, { createContext, useCallback, useContext, useEffect, useState } from 'react';
import type { UserPreferences } from '../types/domain';

const STORAGE_KEY = 'seekmoon.preferences.v1';

const DEFAULT_PREFERENCES: UserPreferences = {
  language: 'system',
  theme: 'system',
  fontSize: 15,
  notificationPosition: 'bottom-right',
  sidebarLayout: 'overview',
  fileTreePlacement: 'right',
  conversationView: 'minimal',
};

interface PreferencesContextValue {
  preferences: UserPreferences;
  updatePreferences: (patch: Partial<UserPreferences>) => void;
  increaseFontSize: () => void;
  decreaseFontSize: () => void;
}

const PreferencesContext = createContext<PreferencesContextValue | null>(null);

function loadPreferences(): UserPreferences {
  try {
    const raw = localStorage.getItem(STORAGE_KEY);
    if (!raw) return DEFAULT_PREFERENCES;
    return { ...DEFAULT_PREFERENCES, ...JSON.parse(raw) };
  } catch {
    return DEFAULT_PREFERENCES;
  }
}

export function PreferencesProvider({ children }: { children: React.ReactNode }) {
  const [preferences, setPreferences] = useState<UserPreferences>(loadPreferences);

  useEffect(() => {
    try {
      localStorage.setItem(STORAGE_KEY, JSON.stringify(preferences));
    } catch {
      // Ignore storage quota / private mode failures
    }
    const root = document.documentElement;
    if (preferences.theme === 'light' || preferences.theme === 'dark') {
      root.dataset.theme = preferences.theme;
      root.style.colorScheme = preferences.theme;
    } else {
      delete root.dataset.theme;
      root.style.colorScheme = 'light dark';
    }
    root.style.setProperty('--font-size-base', `${preferences.fontSize}px`);
  }, [preferences]);

  const updatePreferences = useCallback((patch: Partial<UserPreferences>) => {
    setPreferences((prev) => ({ ...prev, ...patch }));
  }, []);

  const increaseFontSize = useCallback(() => {
    setPreferences((prev) => ({ ...prev, fontSize: Math.min(22, prev.fontSize + 1) }));
  }, []);

  const decreaseFontSize = useCallback(() => {
    setPreferences((prev) => ({ ...prev, fontSize: Math.max(12, prev.fontSize - 1) }));
  }, []);

  return (
    <PreferencesContext.Provider
      value={{ preferences, updatePreferences, increaseFontSize, decreaseFontSize }}
    >
      {children}
    </PreferencesContext.Provider>
  );
}

export function usePreferences(): PreferencesContextValue {
  const ctx = useContext(PreferencesContext);
  if (!ctx) throw new Error('usePreferences must be used within PreferencesProvider');
  return ctx;
}
