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
      if (entry === 'node_modules' || entry === 'dist' || entry.startsWith('.')) continue;
      out.push(...walkFiles(full, predicate));
    } else if (predicate(full)) {
      out.push(full);
    }
  }
  return out;
}

function extractTsImports(source: string): string[] {
  const specs: string[] = [];
  const re = /(?:import|export)\s+(?:type\s+)?(?:[\s\S]*?\s+from\s+)?['"]([^'"]+)['"]/g;
  let m: RegExpExecArray | null;
  while ((m = re.exec(source)) !== null) {
    if (m[1]) specs.push(m[1]);
  }
  return specs;
}

function parseGoImports(source: string): string[] {
  const imports: string[] = [];
  const blockRe = /import\s*\(([\s\S]*?)\)/g;
  let bm: RegExpExecArray | null;
  while ((bm = blockRe.exec(source)) !== null) {
    for (const line of bm[1].split('\n')) {
      const cleaned = line.replace(/\/\/.*$/, '').trim();
      const q = cleaned.match(/"([^"]+)"/);
      if (q?.[1]) imports.push(q[1]);
    }
  }
  const singleRe = /^import\s+(?:[A-Za-z_.]+\s+)?"([^"]+)"/gm;
  let sm: RegExpExecArray | null;
  while ((sm = singleRe.exec(source)) !== null) {
    if (sm[1]) imports.push(sm[1]);
  }
  return imports;
}

function readGoInternalDeps(): Map<string, Set<string>> {
  const prefix = 'ruyi.local/host/';
  const deps = new Map<string, Set<string>>();
  const files = walkFiles(join(ROOT, 'host-go'), (f) => f.endsWith('.go') && !f.endsWith('_test.go'));
  for (const file of files) {
    const rel = file.slice(join(ROOT, 'host-go').length + 1);
    const pkg = rel.includes('/') ? rel.slice(0, rel.lastIndexOf('/')) : '.';
    if (!deps.has(pkg)) deps.set(pkg, new Set());
    const set = deps.get(pkg)!;
    for (const imp of parseGoImports(readFileSync(file, 'utf8'))) {
      if (imp.startsWith(prefix)) {
        set.add(imp.slice(prefix.length));
      }
    }
  }
  return deps;
}

function extractSqlNames(source: string, kind: 'TABLE' | 'TRIGGER'): string[] {
  const re = new RegExp(`CREATE\\s+${kind}\\s+IF\\s+NOT\\s+EXISTS\\s+([a-z_][a-z0-9_]*)`, 'gi');
  const names = new Set<string>();
  let m: RegExpExecArray | null;
  while ((m = re.exec(source)) !== null) {
    if (m[1]) names.add(m[1].toLowerCase());
  }
  return [...names].sort();
}

describe('architecture adherence (single host-go runtime)', () => {
  it('A0: ensures legacy TS host/ directory stays retired', () => {
    assert.equal(existsSync(join(ROOT, 'host')), false, 'legacy host/ directory must remain removed (archived at tag archive/ts-host)');
  });

  it('A1: enforces TypeScript layer isolation (zero host/ dependencies)', () => {
    const protocolFiles = walkFiles(join(ROOT, 'protocol', 'src'), (f) => f.endsWith('.ts'));
    for (const file of protocolFiles) {
      for (const spec of extractTsImports(readFileSync(file, 'utf8'))) {
        assert.ok(
          !spec.includes('host/src') && !spec.includes('clients/') && !spec.includes('host-go'),
          `protocol violation: ${file} imports ${spec}`,
        );
      }
    }

    for (const sub of ['web-ide', 'cli']) {
      const files = walkFiles(join(ROOT, 'clients', sub), (f) => f.endsWith('.ts'));
      for (const file of files) {
        for (const spec of extractTsImports(readFileSync(file, 'utf8'))) {
          assert.ok(
            !spec.includes('host/src'),
            `clients/${sub} must not import legacy host/src: ${file} -> ${spec}`,
          );
        }
      }
    }

    const desktopPubspec = join(ROOT, 'clients', 'desktop', 'pubspec.yaml');
    if (existsSync(desktopPubspec)) {
      const yaml = readFileSync(desktopPubspec, 'utf8');
      for (const forbidden of ['sqflite', 'sqlite3', 'drift', 'isar', 'hive']) {
        assert.ok(
          !new RegExp(`^\\s*${forbidden}\\s*:`, 'm').test(yaml),
          `clients/desktop must remain a stateless view layer without local DB package: ${forbidden}`,
        );
      }
    }
  });

  it('A2: enforces host-go layered dependency DAG and zero cycles', () => {
    const deps = readGoInternalDeps();
    const leafPkgs = [
      'blob',
      'capability',
      'eventstore',
      'executil',
      'framing',
      'lsp',
      'provider',
      'snapshot',
      'workspace',
    ];
    for (const pkg of leafPkgs) {
      const imp = deps.get(pkg) ?? new Set();
      assert.equal(imp.size, 0, `leaf package host-go/${pkg} must have zero internal deps, got: ${[...imp].join(', ')}`);
    }

    assert.deepEqual([...(deps.get('adapter') ?? [])], ['provider'], 'adapter may only depend on provider');
    assert.deepEqual([...(deps.get('jobs') ?? [])], ['executil'], 'jobs may only depend on executil');

    const httpForbidden = new Set(['executil', 'snapshot', 'lsp', 'workspace', 'capability', 'framing', 'adapter']);
    for (const dep of deps.get('httpapi') ?? []) {
      assert.ok(!httpForbidden.has(dep), `httpapi violates transport boundary by importing ${dep}`);
    }

    const visiting = new Set<string>();
    const visited = new Set<string>();
    const dfs = (pkg: string, stack: string[]): void => {
      if (visited.has(pkg)) return;
      assert.ok(!visiting.has(pkg), `cycle detected in host-go: ${[...stack, pkg].join(' -> ')}`);
      visiting.add(pkg);
      for (const next of deps.get(pkg) ?? []) {
        dfs(next, [...stack, pkg]);
      }
      visiting.delete(pkg);
      visited.add(pkg);
    };
    for (const pkg of deps.keys()) dfs(pkg, []);
  });

  it('A3: enforces Blood kernel EHABI methods are 100% implemented in host-go', () => {
    const bloodSrc = readFileSync(join(ROOT, 'kernel', 'ehabi.blood'), 'utf8');
    const bloodMethods = new Set(
      [...bloodSrc.matchAll(/rpc_request\("([^"]+)"/g)].map((m) => m[1]!).filter(Boolean),
    );

    const goSrc = readFileSync(join(ROOT, 'host-go', 'ehabi', 'server.go'), 'utf8');
    const goMethods = new Set<string>();
    for (const m of goSrc.matchAll(/case "([^"]+)":/g)) {
      const name = m[1]!;
      if (name.includes('.') || name.startsWith('$/')) goMethods.add(name);
    }
    for (const m of goSrc.matchAll(/req\.Method == "([^"]+)"/g)) {
      if (m[1]) goMethods.add(m[1]);
    }

    const missingInGo = [...bloodMethods].filter((m) => !goMethods.has(m)).sort();
    assert.deepEqual(missingInGo, [], `Blood methods missing from host-go: ${missingInGo.join(', ')}`);
    assert.ok(goMethods.has('$/cancelRequest'), 'host-go must handle $/cancelRequest');
    assert.equal(goMethods.size, 21, `expected 21 EHABI methods in host-go, got ${goMethods.size}`);
  });

  it('A4: enforces SQLite schema tables and append-only triggers in host-go', () => {
    const goSchema = readFileSync(join(ROOT, 'host-go', 'eventstore', 'store.go'), 'utf8');
    assert.deepEqual(
      extractSqlNames(goSchema, 'TABLE'),
      ['blob', 'blob_ref', 'event', 'input', 'job', 'revert', 'session', 'snapshot'],
    );
    assert.deepEqual(
      extractSqlNames(goSchema, 'TRIGGER'),
      ['event_no_delete', 'event_no_update'],
    );
  });

  it('A5: ensures zero orphaned non-cmd packages in host-go', () => {
    const deps = readGoInternalDeps();
    const used = new Set<string>();
    for (const [, set] of deps) {
      for (const imp of set) used.add(imp);
    }
    const orphans = [...deps.keys()]
      .filter((pkg) => !pkg.startsWith('cmd/') && pkg !== '.' && !used.has(pkg))
      .sort();
    assert.deepEqual(orphans, [], `Orphaned (unwired) host-go packages: ${orphans.join(', ')}`);
  });

  it('A6: verifies MITNC-1.0 license metadata is intact', () => {
    const license = readFileSync(join(ROOT, 'LICENSE'), 'utf8');
    assert.ok(license.includes('MITNC-1.0'), 'LICENSE must declare MITNC-1.0');
  });
});
