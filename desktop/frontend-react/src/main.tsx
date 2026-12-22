import React from 'react';
import { createRoot } from 'react-dom/client';
import './styles/desktop-theme.css';
import { App } from './App';

const rootEl = document.getElementById('app');
if (!rootEl) {
  throw new Error('Missing #app element');
}

createRoot(rootEl).render(
  <React.StrictMode>
    <App />
  </React.StrictMode>,
);
