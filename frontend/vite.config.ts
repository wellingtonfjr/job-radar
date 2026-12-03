/// <reference types="vitest/config" />
import { defineConfig } from 'vite';
import react from '@vitejs/plugin-react';

// The API runs separately (backend/, port 3001); in dev, Vite proxies /api
// so the frontend can use same-origin relative URLs everywhere.
export default defineConfig({
  plugins: [react()],
  server: {
    port: 5173,
    proxy: {
      '/api': process.env.API_URL ?? 'http://localhost:3001',
    },
  },
  test: {
    environment: 'jsdom',
    globals: true,
    setupFiles: ['./test/setup.ts'],
    coverage: {
      provider: 'v8',
      include: ['src/**'],
      reporter: ['text-summary'],
      // A floor a couple of points under the coverage on 2026-12-03, so a
      // change that drops tests fails CI. Raise it as coverage grows; never
      // lower it to make a change pass.
      thresholds: {
        lines: 83,
        statements: 80,
        functions: 77,
        branches: 76,
      },
    },
  },
});
