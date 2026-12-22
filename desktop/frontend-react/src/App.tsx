import React, { useMemo } from 'react';
import { AppShell } from './components/AppShell';
import { createDemoHostClient, type HostClient } from './services/hostClient';
import { AppProvider } from './state/AppContext';
import { ConversationsProvider } from './state/ConversationsContext';
import { DockProvider } from './state/DockContext';
import { PreferencesProvider } from './state/PreferencesContext';
import type { AppRoute } from './types/domain';

export function App({
  client,
  initialRoute,
}: {
  client?: HostClient;
  initialRoute?: AppRoute;
}) {
  const hostClient = useMemo(() => client ?? createDemoHostClient(), [client]);

  return (
    <PreferencesProvider>
      <AppProvider client={hostClient} initialRoute={initialRoute}>
        <ConversationsProvider>
          <DockProvider>
            <AppShell />
          </DockProvider>
        </ConversationsProvider>
      </AppProvider>
    </PreferencesProvider>
  );
}
