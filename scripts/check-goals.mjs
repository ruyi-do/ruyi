#!/usr/bin/env node
// Consolidated project & subsystem goal scorecard runner for ruyi.
// Aggregates contract, invariant, architecture, Go host, Blood kernel, Flutter desktop,
// and (with --full) 24-task eval + live kernel integration checks.
import { spawnSync } from 'node:child_process';
import { existsSync, readFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { join, resolve } from 'node:path';

const ROOT = resolve(import.meta.dirname, '..');
const args = new Set(process.argv.slice(2));
const MODE_FULL = args.has('--full');
const MODE_FAST = args.has('--fast') && !MODE_FULL;
const OUTPUT_JSON = args.has('--json');
const SKIP_DESKTOP = args.has('--skip-desktop');
const SKIP_KERNEL = args.has('--skip-kernel');
const REQUIRE_ALL = args.has('--require-all');

if (args.has('--help') || args.has('-h')) {
  console.log(`Usage: node scripts/check-goals.mjs [options]

Options:
  --full          Include 24-task eval oracles and Blood <-> Go live integration
  --fast          Skip -race and Flutter widget tests (run static + fast unit checks)
  --json          Print machine-readable JSON scorecard
  --skip-desktop  Skip Flutter desktop checks
  --skip-kernel   Skip Blood kernel checks
  --require-all   Fail if any optional toolchain (blood, flutter) is missing or skipped
`);
  process.exit(0);
}

function resolveExecutable(explicit, names, fallbacks = []) {
  if (explicit && existsSync(explicit)) return explicit;
  for (const name of names) {
    const probe = spawnSync('which', [name], { encoding: 'utf8' });
    if (probe.status === 0 && probe.stdout.trim()) {
      return probe.stdout.trim().split('\n')[0];
    }
  }
  for (const candidate of fallbacks) {
    if (candidate && existsSync(candidate)) return candidate;
  }
  return null;
}

const BLOOD_BIN = resolveExecutable(
  process.env.BLOOD_BIN,
  ['blood'],
  [join(homedir(), '.blood', 'bin', 'blood')],
);
const GO_BIN = resolveExecutable(process.env.GO_BIN, ['go']);
const FLUTTER_BIN = resolveExecutable(process.env.FLUTTER_BIN, ['flutter']);

function runCmd(cmd, cwd = ROOT, envExtra = {}) {
  const start = Date.now();
  const res = spawnSync('sh', ['-c', cmd], {
    cwd,
    encoding: 'utf8',
    env: { ...process.env, ...envExtra },
  });
  return {
    ok: res.status === 0,
    exitCode: res.status ?? 1,
    durationMs: Date.now() - start,
    stdout: res.stdout || '',
    stderr: res.stderr || '',
  };
}

function parseNodeTestMetrics(output) {
  const tests = output.match(/ℹ tests (\d+)/);
  const pass = output.match(/ℹ pass (\d+)/);
  const fail = output.match(/ℹ fail (\d+)/);
  if (!tests && !pass) return null;
  return {
    total: tests ? Number(tests[1]) : undefined,
    passed: pass ? Number(pass[1]) : undefined,
    failed: fail ? Number(fail[1]) : 0,
  };
}

function parseGoPackagesMetric(output) {
  const pkgs = [...output.matchAll(/^ok\s+(\S+)/gm)].map((m) => m[1]);
  const failed = [...output.matchAll(/^FAIL\s+(\S+)/gm)].map((m) => m[1]);
  return {
    packagesPassed: pkgs.length,
    packagesFailed: failed.length,
  };
}

function parseBloodMetrics(output) {
  const m = output.match(/picked=(\d+)\s+executed=\d+\s+passed=(\d+)\s+failed=(\d+)\s+skipped=(\d+)/);
  if (!m) return null;
  return {
    total: Number(m[1]),
    passed: Number(m[2]),
    failed: Number(m[3]),
    skipped: Number(m[4]),
  };
}

function parseFlutterTestMetrics(output) {
  const matches = [...output.matchAll(/\+(\d+)(?:\s+-(\d+))?:/g)];
  if (matches.length === 0) return null;
  const last = matches[matches.length - 1];
  return {
    passed: Number(last[1]),
    failed: last[2] ? Number(last[2]) : 0,
  };
}

function parseEvalMetrics(output) {
  try {
    const data = JSON.parse(output);
    return {
      total: data.total,
      passed: data.passed,
      failed: data.failed,
      passRate: data.passRate,
      devPassed: data.devPassed,
      holdoutPassed: data.holdoutPassed,
    };
  } catch {
    return null;
  }
}

function readDeliverablesCounts() {
  const file = join(ROOT, 'docs', 'audit', 'remaining-deliverables.md');
  if (!existsSync(file)) return null;
  const text = readFileSync(file, 'utf8');
  return {
    done: (text.match(/^- \[x\] /gm) || []).length,
    partial: (text.match(/^- \[~\] /gm) || []).length,
    notStarted: (text.match(/^- \[ \] /gm) || []).length,
  };
}

function readBaselineLock() {
  const file = join(ROOT, 'tests', 'eval', 'baseline.lock');
  if (!existsSync(file)) return null;
  try {
    return JSON.parse(readFileSync(file, 'utf8'));
  } catch {
    return null;
  }
}

function readG1Status() {
  const file = join(ROOT, 'docs', 'gates', 'G1.md');
  if (!existsSync(file)) return null;
  const text = readFileSync(file, 'utf8');
  const overall = text.match(/Overall:\s+\*\*([A-Z]+)\*\*\s+\(([^)]+)\)/);
  const platform = text.match(/Platform:\s+(.+)/);
  return {
    overall: overall ? overall[1] : 'UNKNOWN',
    detail: overall ? overall[2] : undefined,
    platform: platform ? platform[1].trim() : undefined,
  };
}

const checks = [];

function addCheck(subsystem, id, description, fn) {
  const result = fn();
  checks.push({ subsystem, id, description, ...result });
}

function execCheck(subsystem, id, description, cmd, opts = {}) {
  addCheck(subsystem, id, description, () => {
    const res = runCmd(cmd, opts.cwd ?? ROOT, opts.env ?? {});
    const combined = `${res.stdout}\n${res.stderr}`.trim();
    const metrics = opts.parseMetrics ? opts.parseMetrics(combined, res.stdout) : undefined;
    return {
      status: res.ok ? 'pass' : 'fail',
      durationMs: res.durationMs,
      metrics: metrics ?? undefined,
      error: res.ok ? undefined : combined.split('\n').slice(-12).join('\n'),
    };
  });
}

function skipCheck(subsystem, id, description, reason) {
  addCheck(subsystem, id, description, () => ({
    status: REQUIRE_ALL ? 'fail' : 'skip',
    durationMs: 0,
    reason,
    error: REQUIRE_ALL ? reason : undefined,
  }));
}

// 1. Shared Contracts (protocol/)
execCheck(
  'protocol',
  'protocol-typecheck',
  'TypeScript typecheck across workspace',
  'pnpm typecheck',
);
execCheck(
  'protocol',
  'protocol-tests',
  'Canonical JSON, policy, revert, and contract golden vectors',
  'pnpm test',
  { parseMetrics: (out) => parseNodeTestMetrics(out) },
);

// 2. Project Invariants & Architecture Guards (tests/invariants/)
execCheck(
  'invariants',
  'core-invariants',
  'Append-only SQLite, path confinement, canonicalJson, wildcards, recovery, blob GC, revert',
  'node --test tests/invariants/invariants.test.ts',
  { parseMetrics: (out) => parseNodeTestMetrics(out) },
);
execCheck(
  'invariants',
  'architecture-guards',
  'A0-A7 guards (no host/, TS isolation, Go DAG, 21/21 EHABI, 8 tables/2 triggers, MITNC-1.0, desktop-only)',
  'node --test tests/invariants/architecture.test.ts',
  { parseMetrics: (out) => parseNodeTestMetrics(out) },
);
execCheck(
  'invariants',
  'principle-guards',
  'Durable design principles (dependencies, kernel isolation, 3-mode REPLAY_MISMATCH, desktop statelessness)',
  'node --test tests/invariants/principles.test.ts',
  { parseMetrics: (out) => parseNodeTestMetrics(out) },
);

// 3. Production Go Host (host-go/)
if (!GO_BIN) {
  skipCheck('host-go', 'host-go-vet', 'Go static vet', 'go binary not found');
  skipCheck('host-go', 'host-go-tests', 'Go unit/race test suite', 'go binary not found');
} else {
  execCheck('host-go', 'host-go-vet', 'Go vet across all 14 host packages', `"${GO_BIN}" vet ./...`, {
    cwd: join(ROOT, 'host-go'),
  });
  execCheck(
    'host-go',
    'host-go-tests',
    MODE_FAST ? 'Go test suite (no -race in --fast)' : 'Go test suite with -race detector',
    MODE_FAST ? `"${GO_BIN}" test -count=1 ./...` : `"${GO_BIN}" test -race -count=1 ./...`,
    {
      cwd: join(ROOT, 'host-go'),
      parseMetrics: (out) => parseGoPackagesMetric(out),
    },
  );
}

// 4. Deterministic Kernel (kernel/)
if (SKIP_KERNEL) {
  skipCheck('kernel', 'kernel-unit', 'Blood check & unit tests', 'skipped via --skip-kernel');
} else if (!BLOOD_BIN) {
  skipCheck('kernel', 'kernel-unit', 'Blood check & unit tests', 'blood binary not found (set BLOOD_BIN or install to ~/.blood/bin/blood)');
} else {
  execCheck(
    'kernel',
    'kernel-unit',
    'Blood typecheck and kernel unit tests',
    `"${BLOOD_BIN}" check . && "${BLOOD_BIN}" test .`,
    {
      cwd: join(ROOT, 'kernel'),
      parseMetrics: (out) => parseBloodMetrics(out),
    },
  );
  if (MODE_FULL) {
    execCheck(
      'kernel',
      'kernel-integration',
      'Blood kernel <-> Go host EHABI selftest and live turn integration',
      'pnpm kernel:integration',
      { env: { BLOOD_BIN } },
    );
  }
}

// 5. Desktop Workbench (clients/desktop/)
if (SKIP_DESKTOP) {
  skipCheck('desktop', 'desktop-analyze', 'Flutter static analysis', 'skipped via --skip-desktop');
  if (!MODE_FAST) {
    skipCheck('desktop', 'desktop-tests', 'Flutter widget & API client tests', 'skipped via --skip-desktop');
  }
} else if (!FLUTTER_BIN) {
  skipCheck('desktop', 'desktop-analyze', 'Flutter static analysis', 'flutter binary not found');
  if (!MODE_FAST) {
    skipCheck('desktop', 'desktop-tests', 'Flutter widget & API client tests', 'flutter binary not found');
  }
} else {
  execCheck(
    'desktop',
    'desktop-analyze',
    'Flutter static analyzer (clients/desktop)',
    `"${FLUTTER_BIN}" analyze`,
    { cwd: join(ROOT, 'clients', 'desktop') },
  );
  if (!MODE_FAST) {
    execCheck(
      'desktop',
      'desktop-tests',
      'Flutter unit & widget tests (clients/desktop)',
      `"${FLUTTER_BIN}" test`,
      {
        cwd: join(ROOT, 'clients', 'desktop'),
        parseMetrics: (out) => parseFlutterTestMetrics(out),
      },
    );
  }
}

// 6. 24-Task Eval Suite (tests/eval/) - full mode
if (MODE_FULL) {
  execCheck(
    'eval',
    'eval-oracles',
    '24-task local oracle suite (16 dev / 8 holdout)',
    'node scripts/run-eval.mjs',
    { parseMetrics: (_combined, stdout) => parseEvalMetrics(stdout) },
  );
}

const passed = checks.filter((c) => c.status === 'pass').length;
const failed = checks.filter((c) => c.status === 'fail').length;
const skipped = checks.filter((c) => c.status === 'skip').length;
const totalDurationMs = checks.reduce((acc, c) => acc + c.durationMs, 0);

const summary = {
  mode: MODE_FULL ? 'full' : MODE_FAST ? 'fast' : 'standard',
  ok: failed === 0,
  counts: { total: checks.length, passed, failed, skipped },
  totalDurationMs,
  metadata: {
    g1Probe: readG1Status(),
    baselineLock: readBaselineLock(),
    deliverablesAudit: readDeliverablesCounts(),
  },
  checks,
};

if (OUTPUT_JSON) {
  console.log(JSON.stringify(summary, null, 2));
} else {
  console.log(`\nruyi Project & Subsystem Goals Scorecard (${summary.mode})`);
  console.log('======================================================');
  const subsystems = [...new Set(checks.map((c) => c.subsystem))];
  for (const sub of subsystems) {
    console.log(`\n[${sub}]`);
    for (const c of checks.filter((item) => item.subsystem === sub)) {
      const icon = c.status === 'pass' ? 'PASS' : c.status === 'skip' ? 'SKIP' : 'FAIL';
      const metricStr = c.metrics
        ? ` (${Object.entries(c.metrics)
            .filter(([, v]) => v !== undefined)
            .map(([k, v]) => `${k}=${v}`)
            .join(', ')})`
        : '';
      const reasonStr = c.reason ? ` — ${c.reason}` : '';
      console.log(`  ${icon.padEnd(4)} ${c.id.padEnd(20)} ${(c.durationMs / 1000).toFixed(2)}s${metricStr}${reasonStr}`);
      if (c.error) {
        console.log(`       error: ${c.error.split('\n').join('\n       ')}`);
      }
    }
  }
  console.log('\n[Readiness Metadata]');
  if (summary.metadata.g1Probe) {
    console.log(`  G1 P0 Probe : ${summary.metadata.g1Probe.overall} (${summary.metadata.g1Probe.platform}; ${summary.metadata.g1Probe.detail})`);
  }
  if (summary.metadata.baselineLock) {
    const b = summary.metadata.baselineLock;
    console.log(`  Eval Lock   : ${b.status} (model=${b.model}, profile=${b.apiProfileVersion})`);
  }
  if (summary.metadata.deliverablesAudit) {
    const d = summary.metadata.deliverablesAudit;
    console.log(`  Milestones  : ${d.done} done [x], ${d.partial} partial [~], ${d.notStarted} not-started [ ]`);
  }
  console.log(
    `\nSummary: ${passed}/${checks.length} passed, ${failed} failed, ${skipped} skipped (${(totalDurationMs / 1000).toFixed(2)}s)`,
  );
}

process.exit(summary.ok ? 0 : 1);
