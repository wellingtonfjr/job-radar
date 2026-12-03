import { defineConfig } from 'vitest/config';

export default defineConfig({
  test: {
    coverage: {
      provider: 'v8',
      include: ['src/**'],
      reporter: ['text-summary'],
      // A floor a couple of points under the coverage on 2026-12-03, so a
      // change that drops tests fails CI. Raise it as coverage grows; never
      // lower it to make a change pass.
      thresholds: {
        lines: 85,
        statements: 82,
        functions: 77,
        branches: 68,
      },
    },
  },
});
