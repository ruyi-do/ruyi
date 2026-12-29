import assert from 'node:assert/strict';
import { existsSync, readdirSync, readFileSync, statSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { describe, it } from 'node:test';

const ROOT = resolve(import.meta.dirname, '..', '..');

function walkFiles(dir: string, predicate: (file: string) => boolean): string[] {
  const out: string[] = [];
  for (const entry of readdirSync(dir)) {
    const full = join(dir, entry);
    const st = statSync(full);
    if (st.isDirectory()) {
      if (entry === 'node_modules' || entry === 'dist' || entry === 'build' || entry.startsWith('.')) continue;
      out.push(...walkFiles(full, predicate));
    } else if (predicate(full)) {
      out.push(full);
    }
  }
  return out;
}

describe('durable design principles (docs/design-principles.md)', () => {
  it('P6: keeps protocol/ dependency-free and host-go direct dependencies minimal', () => {
    const protoPkg = JSON.parse(readFileSync(join(ROOT, 'protocol', 'package.json'), 'utf8')) as {
      dependencies?: Record<string, string>;
      peerDependencies?: Record<string, string>;
    };
    assert.equal(
      Object.keys(protoPkg.dependencies ?? {}).length,
      0,
      'protocol/ must keep zero runtime dependencies',
    );
    assert.equal(
      Object.keys(protoPkg.peerDependencies ?? {}).length,
      0,
      'protocol/ must keep zero peerDependencies',
    );

    const goMod = readFileSync(join(ROOT, 'host-go', 'go.mod'), 'utf8');
    const directRequires = goMod
      .split('\n')
      .map((line) => line.trim())
      .filter((line) => line && !line.startsWith('//') && !line.includes('// indirect'))
      .flatMap((line) => {
        const m = line.match(/^(?:require\s+)?([a-z0-9.\-_/]+\.[a-z0-9.\-_/]+)\s+v/i);
        return m?.[1] ? [m[1]] : [];
      });
    assert.deepEqual(
      directRequires,
      ['modernc.org/sqlite'],
      `host-go direct dependencies must stay minimal (only modernc.org/sqlite), got: ${directRequires.join(', ')}`,
    );
  });

  it('P2/P3: keeps Blood kernel free of host/client coupling and mode-specific branches', () => {
    const kernelFiles = walkFiles(
      join(ROOT, 'kernel'),
      (f) => f.endsWith('.blood') && !f.endsWith('_tests.blood'),
    );
    assert.ok(kernelFiles.length > 0, 'expected non-test .blood files in kernel/');
    for (const file of kernelFiles) {
      const src = readFileSync(file, 'utf8');
      for (const forbidden of ['ModeDryRun', 'ModeReplay', 'dry-run', 'httpapi', 'clients/desktop', 'modernc.org/sqlite']) {
        assert.equal(
          src.includes(forbidden),
          false,
          `kernel file ${file} must stay independent of ${forbidden}`,
        );
      }
    }
  });

  it('P3/P4: enforces closed effect vocabulary and host-side Real/DryRun/Replay + REPLAY_MISMATCH', () => {
    const effects = JSON.parse(readFileSync(join(ROOT, 'protocol', 'rules', 'effects.json'), 'utf8')) as {
      capability: string[];
      meta: string[];
    };
    assert.deepEqual(effects.capability, ['LLMCall', 'FsRead', 'FsWrite', 'ShellExec', 'NetFetch', 'LspQuery', 'Snapshot']);
    assert.deepEqual(effects.meta, ['AskPermission', 'AskUser', 'Blob', 'ClockNow', 'Random']);

    const modesSrc = readFileSync(join(ROOT, 'host-go', 'ehabi', 'modes.go'), 'utf8');
    for (const mode of ['ModeReal   = "real"', 'ModeDryRun = "dry-run"', 'ModeReplay = "replay"']) {
      assert.ok(modesSrc.includes(mode), `host-go/ehabi/modes.go must declare ${mode}`);
    }

    const ehabiFiles = walkFiles(join(ROOT, 'host-go', 'ehabi'), (f) => f.endsWith('.go') && !f.endsWith('_test.go'));
    const hasReplayMismatch = ehabiFiles.some((f) => readFileSync(f, 'utf8').includes('"REPLAY_MISMATCH"'));
    assert.ok(hasReplayMismatch, 'host-go/ehabi must enforce REPLAY_MISMATCH in replay handlers');
  });

  it('P6: keeps desktop client private, stateless, and decoupled from retired clients', () => {
    const pubspec = readFileSync(join(ROOT, 'clients', 'desktop', 'pubspec.yaml'), 'utf8');
    assert.match(pubspec, /^publish_to:\s*['"]?none['"]?/m, 'clients/desktop/pubspec.yaml must stay private');
    for (const dbPkg of ['sqflite', 'sqlite3', 'drift', 'isar', 'hive']) {
      assert.equal(
        new RegExp(`^\\s*${dbPkg}\\s*:`, 'm').test(pubspec),
        false,
        `desktop client must not declare local DB package ${dbPkg}`,
      );
    }

    const libDir = join(ROOT, 'clients', 'desktop', 'lib');
    assert.ok(existsSync(libDir), 'clients/desktop/lib must exist');
    for (const file of walkFiles(libDir, (f) => f.endsWith('.dart'))) {
      const src = readFileSync(file, 'utf8');
      for (const forbidden of ['clients/tui', 'clients/cli', 'clients/web-ide', 'CREATE TABLE']) {
        assert.equal(src.includes(forbidden), false, `desktop client ${file} must not reference ${forbidden}`);
      }
    }
  });

  it('P6: keeps root package.json private without CLI/npm publish metadata', () => {
    const rootPkg = JSON.parse(readFileSync(join(ROOT, 'package.json'), 'utf8')) as Record<string, unknown>;
    assert.equal(rootPkg.private, true, 'root package.json must remain private: true');
    for (const field of ['bin', 'exports', 'publishConfig']) {
      assert.equal(field in rootPkg, false, `root package.json must not define ${field} (ADR 0005)`);
    }
  });
});
