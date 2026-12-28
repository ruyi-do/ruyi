import assert from 'node:assert/strict';
import { readdirSync, readFileSync, statSync } from 'node:fs';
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

describe('architecture adherence', () => {
  it('A1: enforces TypeScript layer dependency DAG', () => {
    const protocolFiles = walkFiles(join(ROOT, 'protocol', 'src'), (f) => f.endsWith('.ts'));
    for (const file of protocolFiles) {
      for (const spec of extractTsImports(readFileSync(file, 'utf8'))) {
        assert.ok(
          !spec.includes('host/src') && !spec.includes('clients/') && !spec.includes('host-go'),
          `protocol violation: ${file} imports ${spec}`,
        );
      }
    }

    const hostFiles = walkFiles(join(ROOT, 'host', 'src'), (f) => f.endsWith('.ts'));
    for (const file of hostFiles) {
      for (const spec of extractTsImports(readFileSync(file, 'utf8'))) {
        assert.ok(
          !spec.includes('clients/') && !spec.includes('host-go'),
          `host violation: ${file} imports ${spec}`,
        );
      }
    }

    const webIdeFiles = walkFiles(join(ROOT, 'clients', 'web-ide'), (f) => f.endsWith('.ts'));
    for (const file of webIdeFiles) {
      for (const spec of extractTsImports(readFileSync(file, 'utf8'))) {
        assert.ok(!spec.includes('host/src'), `web-ide must remain pure HTTP+SSE client: ${file} imports ${spec}`);
      }
    }

    const cliHostAllowlist = new Set([
      join(ROOT, 'clients', 'cli', 'serve.ts'),
      join(ROOT, 'clients', 'cli', 'auth.ts'),
    ]);
    const cliFiles = walkFiles(join(ROOT, 'clients', 'cli'), (f) => f.endsWith('.ts'));
    for (const file of cliFiles) {
      for (const spec of extractTsImports(readFileSync(file, 'utf8'))) {
        if (spec.includes('host/src')) {
          assert.ok(
            cliHostAllowlist.has(file),
            `CLI file outside bootstrap allowlist imports host/src: ${file} -> ${spec}`,
          );
        }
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

    // Cycle check via DFS.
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

  it('A3: tracks EHABI method parity across Blood kernel, TS host, and Go host', () => {
    const bloodSrc = readFileSync(join(ROOT, 'kernel', 'ehabi.blood'), 'utf8');
    const bloodMethods = new Set(
      [...bloodSrc.matchAll(/rpc_request\("([^"]+)"/g)].map((m) => m[1]!).filter(Boolean),
    );

    const tsSrc = readFileSync(join(ROOT, 'host', 'src', 'ehabi', 'server.ts'), 'utf8');
    const tsMethods = new Set(
      [...tsSrc.matchAll(/request\.method === '([^']+)'/g)].map((m) => m[1]!).filter(Boolean),
    );

    const goSrc = readFileSync(join(ROOT, 'host-go', 'ehabi', 'server.go'), 'utf8');
    const goMethods = new Set<string>();
    for (const m of goSrc.matchAll(/case "([^"]+)":/g)) {
      const name = m[1]!;
      // Event type switch cases inside FoldPolicy contain '/'; EHABI methods contain '.' or '$/'.
      if (name.includes('.') || name.startsWith('$/')) goMethods.add(name);
    }
    for (const m of goSrc.matchAll(/req\.Method == "([^"]+)"/g)) {
      if (m[1]) goMethods.add(m[1]);
    }

    // Every Blood RPC call must exist in TS reference host.
    const missingInTs = [...bloodMethods].filter((m) => !tsMethods.has(m)).sort();
    assert.deepEqual(missingInTs, [], `Blood methods missing from TS host: ${missingInTs.join(', ')}`);

    // Explicit tracked parity gap allowlist between TS reference host and Go host (now 0 gaps: 20/20).
    const trackedGoGaps = new Set<string>();
    const unexpectedMissingInGo = [...tsMethods].filter((m) => !goMethods.has(m) && !trackedGoGaps.has(m)).sort();
    assert.deepEqual(
      unexpectedMissingInGo,
      [],
      `Untracked EHABI methods missing from host-go: ${unexpectedMissingInGo.join(', ')}`,
    );
    const closedGaps = [...trackedGoGaps].filter((m) => goMethods.has(m)).sort();
    assert.deepEqual(
      closedGaps,
      [],
      `Remove closed gaps from trackedGoGaps allowlist: ${closedGaps.join(', ')}`,
    );
  });

  it('A4: enforces SQLite schema table and append-only trigger parity', () => {
    const tsSchema = readFileSync(join(ROOT, 'host', 'src', 'session', 'schema.ts'), 'utf8');
    const goSchema = readFileSync(join(ROOT, 'host-go', 'eventstore', 'store.go'), 'utf8');

    assert.deepEqual(extractSqlNames(goSchema, 'TABLE'), extractSqlNames(tsSchema, 'TABLE'));
    assert.deepEqual(extractSqlNames(goSchema, 'TRIGGER'), extractSqlNames(tsSchema, 'TRIGGER'));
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
