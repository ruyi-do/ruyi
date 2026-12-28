#!/usr/bin/env node
// Deterministic 24-task evaluation harness runner for tests/eval/tasks.json.
// Executes the mapped local oracle test file for each task (deduplicated per
// oracle command so the full matrix runs in a few seconds) and emits JSON.
import { spawnSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';

const root = resolve(import.meta.dirname, '..');
const dataset = JSON.parse(readFileSync(resolve(root, 'tests/eval/tasks.json'), 'utf8'));
const lock = JSON.parse(readFileSync(resolve(root, 'tests/eval/baseline.lock'), 'utf8'));

const ORACLE_COMMANDS = {
  'dev-01': 'node --test host/test/extensions.test.ts',
  'dev-02': 'node --test protocol/test/canonical.test.ts',
  'dev-03': 'node --test host/test/http-api.test.ts',
  'dev-04': 'node --test protocol/test/canonical.test.ts',
  'dev-05': 'node --test tests/invariants/invariants.test.ts',
  'dev-06': 'node --test host/test/tools.test.ts',
  'dev-07': 'node --test host/test/tools.test.ts',
  'dev-08': 'node --test host/test/extensions.test.ts',
  'dev-09': 'node --test host/test/recovery.test.ts',
  'dev-10': 'node --test host/test/recovery.test.ts',
  'dev-11': 'node --test host/test/context.test.ts',
  'dev-12': 'node --test host/test/p1-wiring.test.ts',
  'dev-13': 'node --test tests/invariants/invariants.test.ts',
  'dev-14': 'node --test host/test/approval.test.ts',
  'dev-15': 'node --test host/test/policy.test.ts',
  'dev-16': 'node --test host/test/m6-integration.test.ts',
  'hold-01': 'node --test host/test/extensions.test.ts',
  'hold-02': 'node --test host/test/tools.test.ts',
  'hold-03': 'node --test host/test/jobs.test.ts',
  'hold-04': 'node --test host/test/modes.test.ts',
  'hold-05': 'node --test host/test/revert.test.ts',
  'hold-06': 'node --test host/test/mcp.test.ts',
  'hold-07': 'node --test host/test/extensions.test.ts',
  'hold-08': 'node --test host/test/obs.test.ts',
};

const cache = new Map();
const results = [];
let passed = 0;
let failed = 0;

for (const task of dataset.tasks) {
  const cmd = ORACLE_COMMANDS[task.id];
  if (!cmd) {
    results.push({ id: task.id, split: task.split, status: 'fail', reason: 'unmapped oracle' });
    failed += 1;
    continue;
  }
  if (!cache.has(cmd)) {
    const start = Date.now();
    const res = spawnSync(cmd, { cwd: root, shell: true, encoding: 'utf8' });
    cache.set(cmd, { ok: res.status === 0, durationMs: Date.now() - start, exitCode: res.status });
  }
  const outcome = cache.get(cmd);
  if (outcome.ok) passed += 1;
  else failed += 1;
  results.push({
    id: task.id,
    split: task.split,
    category: task.category,
    oracle: task.oracle,
    status: outcome.ok ? 'pass' : 'fail',
    durationMs: outcome.durationMs,
  });
}

const summary = {
  baseline: {
    model: lock.model,
    apiProfileVersion: lock.apiProfileVersion,
    priceTableVersion: lock.priceTableVersion,
  },
  total: dataset.tasks.length,
  passed,
  failed,
  passRate: Number((passed / dataset.tasks.length).toFixed(4)),
  devPassed: results.filter((r) => r.split === 'dev' && r.status === 'pass').length,
  holdoutPassed: results.filter((r) => r.split === 'holdout' && r.status === 'pass').length,
  results,
};

console.log(JSON.stringify(summary, null, 2));
if (failed > 0) process.exitCode = 1;
