#!/usr/bin/env node
// Reproducible host-go performance benchmark runner (zero TS host dependency).
import { spawnSync } from 'node:child_process';
import { resolve } from 'node:path';

const root = resolve(import.meta.dirname, '..');
const start = Date.now();
const run = spawnSync(
  'go',
  ['test', '-v', '-count=1', './eventstore', './snapshot', './ehabi', '-run', 'TestEventStore|TestShadowGit|TestRealBloodKernelServeTurnWithGoHost'],
  { cwd: resolve(root, 'host-go'), stdio: 'inherit' },
);
if (run.status !== 0) {
  process.exit(run.status ?? 1);
}
console.log(JSON.stringify({ ok: true, host: 'host-go', durationMs: Date.now() - start }, null, 2));
