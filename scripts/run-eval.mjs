#!/usr/bin/env node
// Deterministic 24-task evaluation harness runner for tests/eval/tasks.json.
// Executes mapped host-go, protocol, and invariant oracle suites (zero TS host dependency).
import { spawnSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';

const root = resolve(import.meta.dirname, '..');
const dataset = JSON.parse(readFileSync(resolve(root, 'tests/eval/tasks.json'), 'utf8'));
const lock = JSON.parse(readFileSync(resolve(root, 'tests/eval/baseline.lock'), 'utf8'));

const ORACLE_COMMANDS = {
  'dev-01': 'cd host-go && go test -count=1 ./ehabi -run TestEhabiFsPatchCompactSummarizeAndLspQuery',
  'dev-02': 'node --test protocol/test/canonical.test.ts',
  'dev-03': 'cd host-go && go test -count=1 ./httpapi -run TestServerSessionsPromptAndSSEWithSQLite',
  'dev-04': 'node --test protocol/test/canonical.test.ts',
  'dev-05': 'node --test tests/invariants/invariants.test.ts',
  'dev-06': 'cd host-go && go test -count=1 ./workspace -run TestResolvePathConfinementAndAtomicWrite',
  'dev-07': 'cd host-go && go test -count=1 ./ehabi -run TestEhabiFsPatchCompactSummarizeAndLspQuery',
  'dev-08': 'cd host-go && go test -count=1 ./ehabi -run TestEhabiSnapshotCreateAndRestore',
  'dev-09': 'cd host-go && go test -count=1 ./ehabi -run TestRecoverSessionIsIdempotentAndReconcilesHashes',
  'dev-10': 'cd host-go && go test -count=1 ./httpapi -run TestServerControlPlaneAndDeleteRestoreTrigger',
  'dev-11': 'cd host-go && go test -count=1 ./ehabi -run TestEhabiFsPatchCompactSummarizeAndLspQuery',
  'dev-12': 'cd host-go && go test -count=1 ./ehabi -run TestEhabiLlmCallStreamingToolCalls',
  'dev-13': 'node --test tests/invariants/invariants.test.ts',
  'dev-14': 'cd host-go && go test -count=1 ./ehabi -run TestEhabiPermissionAskBrokersAndPolicyDigest',
  'dev-15': 'cd host-go && go test -count=1 ./ehabi -run TestPolicyDigestMatchesTSCanonicalDigest',
  'dev-16': 'cd host-go && go test -count=1 ./httpapi -run TestServerBrokerPolicyAndSnapshotEndpoints',
  'hold-01': 'cd host-go && go test -count=1 ./ehabi -run TestEhabiShellExecBackgroundTimeoutAndNewFilePatch',
  'hold-02': 'cd host-go && go test -count=1 ./capability -run TestVerifierRulesAndReplay',
  'hold-03': 'cd host-go && go test -count=1 ./jobs -run TestJobManager',
  'hold-04': 'cd host-go && go test -count=1 ./ehabi -run TestEhabiDryRunAndReplayModes',
  'hold-05': 'cd host-go && go test -count=1 ./httpapi -run TestServerGCRevertAndControls',
  'hold-06': 'cd host-go && go test -count=1 ./ehabi -run TestEhabiMcpListAndCall',
  'hold-07': 'cd host-go && go test -count=1 ./lsp -run TestFrameDecoderByteSplitAndHeaderSpoofing',
  'hold-08': 'cd host-go && go test -count=1 ./httpapi -run TestServerControlPlaneAndDeleteRestoreTrigger',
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
  let entry = cache.get(cmd);
  if (!entry) {
    const start = Date.now();
    const run = spawnSync('sh', ['-c', cmd], { cwd: root, encoding: 'utf8' });
    entry = { ok: run.status === 0, durationMs: Date.now() - start, stderr: run.stderr || run.stdout || '' };
    cache.set(cmd, entry);
  }
  if (entry.ok) {
    passed += 1;
    results.push({ id: task.id, split: task.split, category: task.category, oracle: task.oracle, status: 'pass', durationMs: entry.durationMs });
  } else {
    failed += 1;
    results.push({ id: task.id, split: task.split, category: task.category, oracle: task.oracle, status: 'fail', durationMs: entry.durationMs, error: entry.stderr.slice(0, 400) });
  }
}

const total = dataset.tasks.length;
const devPassed = results.filter((r) => r.split === 'dev' && r.status === 'pass').length;
const holdoutPassed = results.filter((r) => r.split === 'holdout' && r.status === 'pass').length;
console.log(JSON.stringify({ baseline: lock, total, passed, failed, passRate: total ? passed / total : 0, devPassed, holdoutPassed, results }, null, 2));
process.exit(failed === 0 ? 0 : 1);
