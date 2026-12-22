import { defineConfig } from 'vite';
import react from '@vitejs/plugin-react';

export default defineConfig({
  plugins: [react()],
  server: {
    fs: {
      // Allow importing desktop/styles/*.css and editor/.../codicon.ttf directly
      allow: ['..', '../..'],
    },
  },
});
