import { defineConfig } from '@playwright/test';

const configuredBaseURL = process.env.READONLY_EDITOR_BASE_URL;
const baseURL = configuredBaseURL || 'http://127.0.0.1:5174';
const serverPort = new URL(baseURL).port || '5173';

// The webServer readiness probe honors proxy environment variables; a local
// HTTP proxy answering for the loopback port makes Playwright report it as
// already in use before the server even starts.
const loopback = ['127.0.0.1', 'localhost'];
for (const name of ['NO_PROXY', 'no_proxy']) {
  process.env[name] = [process.env[name], ...loopback].filter(Boolean).join(',');
}

const statelessSpecs = [
  'component/**/*.spec.js',
  'smoke/embed.spec.js',
  'smoke/diff_preview.spec.js',
];

export default defineConfig({
  testDir: 'tests/browser',
  outputDir: 'test-results/browser',
  timeout: 30_000,
  // Default to a single worker so direct `playwright test` runs cannot race
  // workspace-mutating smoke specs (`repo_picker`, `viewer`, `scroll`) against
  // each other. `moonx cli/just test-browser-smoke` and
  // `moonx cli/just test-browser-component` override `--workers` for the
  // stateless project.
  workers: 1,
  projects: [
    // Pure static pages (`/browser-tests/runner.html`, `/embed.html`,
    // `/diff-preview.html`) never touch the fixture workspace or server root,
    // so tests can run concurrently across workers.
    {
      name: 'stateless',
      testMatch: statelessSpecs,
      fullyParallel: true,
    },
    // Workspace-backed smoke specs share one server process and fixture tree
    // (`repo_picker.spec.js` re-roots the server; `viewer.spec.js` and
    // `scroll.spec.js` edit fixture files on disk), so they stay serialized.
    {
      name: 'smoke-workspace',
      testMatch: 'smoke/**/*.spec.js',
      testIgnore: statelessSpecs,
      fullyParallel: false,
    },
  ],
  use: {
    baseURL,
    screenshot: 'only-on-failure',
    trace: 'retain-on-failure'
  },
  webServer: {
    command: `moonx cli/just ROOT=tests/fixtures/workspace PORT=${serverPort} serve`,
    url: baseURL,
    reuseExistingServer: Boolean(configuredBaseURL),
    timeout: 60_000
  }
});
