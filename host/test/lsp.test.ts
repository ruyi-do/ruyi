import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { mkdtempSync, realpathSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import { EhabiServer } from '../src/ehabi/server.ts';
import { FixtureStore } from '../src/ehabi/fixtures.ts';
import { LspClientManager, LspFrameDecoder, encodeLspFrame } from '../src/lsp/client.ts';

const MOCK_LSP_SCRIPT = `
let buf = Buffer.alloc(0);
let opened = 0;
let changed = 0;
function send(msg) {
  const body = Buffer.from(JSON.stringify(msg), 'utf8');
  process.stdout.write('Content-Length: ' + body.length + '\\r\\n\\r\\n');
  process.stdout.write(body);
}
process.stdin.on('data', (chunk) => {
  buf = Buffer.concat([buf, chunk]);
  for (;;) {
    const end = buf.indexOf('\\r\\n\\r\\n');
    if (end < 0) break;
    const hdr = buf.subarray(0, end).toString('ascii');
    const m = /content-length:\\s*(\\d+)/i.exec(hdr);
    if (!m) break;
    const len = Number(m[1]);
    if (buf.length < end + 4 + len) break;
    const msg = JSON.parse(buf.subarray(end + 4, end + 4 + len).toString('utf8'));
    buf = buf.subarray(end + 4 + len);
    if (msg.method === 'initialize') {
      // Write noisy stderr to verify host drains it without deadlocking.
      process.stderr.write('lsp-init-log\\n');
      send({ jsonrpc: '2.0', id: msg.id, result: { capabilities: { definitionProvider: true, hoverProvider: true } } });
    } else if (msg.method === 'textDocument/didOpen') {
      opened += 1;
    } else if (msg.method === 'textDocument/didChange') {
      changed += 1;
    } else if (msg.method === 'textDocument/definition') {
      send({ jsonrpc: '2.0', id: msg.id, result: { uri: msg.params.textDocument.uri, range: { start: { line: 0, character: 0 }, end: { line: 0, character: 3 } } } });
    } else if (msg.method === 'textDocument/hover') {
      send({ jsonrpc: '2.0', id: msg.id, result: { contents: 'fn foo() · opened=' + opened + ' changed=' + changed } });
    } else if (msg.method === 'textDocument/references') {
      send({ jsonrpc: '2.0', id: msg.id, result: [{ uri: msg.params.textDocument.uri, line: msg.params.position.line }] });
    } else if (msg.method === 'textDocument/documentSymbol') {
      send({ jsonrpc: '2.0', id: msg.id, result: [{ name: 'foo', kind: 12 }] });
    }
  }
});
`;

test('LspFrameDecoder handles byte-split multi-byte UTF-8 frames and rejects bad headers', () => {
  const frame1 = encodeLspFrame({ jsonrpc: '2.0', id: 1, result: { text: '你好世界' } });
  const frame2 = encodeLspFrame({ jsonrpc: '2.0', id: 2, result: { ok: true } });
  const combined = Buffer.concat([frame1, frame2]);
  const decoder = new LspFrameDecoder();
  const seen: unknown[] = [];
  for (let i = 0; i < combined.length; i += 3) {
    seen.push(...decoder.push(combined.subarray(i, i + 3)));
  }
  assert.equal(seen.length, 2);
  assert.deepEqual((seen[0] as { result: { text: string } }).result.text, '你好世界');
  assert.throws(() => new LspFrameDecoder().push(Buffer.from('X-Bad: 1\r\n\r\n')), /Content-Length/);
  assert.throws(() => new LspFrameDecoder().push(Buffer.from('X-Content-Length: 2\r\n\r\n{}')), /Content-Length/);
});

test('LspClientManager queries definition/hover/references/documentSymbol, syncs changes, and confines paths', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'ruyi-lsp-ws-'));
  const root = realpathSync(dir);
  const filePath = join(root, 'main.ts');
  writeFileSync(filePath, 'export function foo() { return 1; }\n', 'utf8');
  const lsp = new LspClientManager();
  lsp.registerServer({
    name: 'mock-ts',
    extensions: ['.ts'],
    command: process.execPath,
    args: ['-e', MOCK_LSP_SCRIPT],
    timeoutMs: 5000,
  });
  try {
    const def = await lsp.query([root], { op: 'definition', path: filePath, line: 0, character: 16 });
    assert.equal(def.ok, true);
    assert.equal((def.result as { uri?: string }).uri?.endsWith('/main.ts'), true);

    const syms = await lsp.query([root], { op: 'documentSymbol', path: filePath });
    assert.equal(syms.ok, true);
    assert.deepEqual(syms.result, [{ name: 'foo', kind: 12 }]);

    const refs = await lsp.query([root], { op: 'references', path: filePath, line: 2, character: 0 });
    assert.equal(refs.ok, true);
    assert.equal((refs.result as Array<{ line: number }>)[0]?.line, 2);

    // Mutate file -> triggers textDocument/didChange.
    writeFileSync(filePath, 'export function foo() { return 2; }\n', 'utf8');
    const hover = await lsp.query([root], { op: 'hover', path: filePath, line: 0, character: 16 });
    assert.equal(hover.ok, true);
    assert.equal((hover.result as { contents?: string }).contents, 'fn foo() · opened=1 changed=1');

    // Escape outside workspace rejected.
    const denied = await lsp.query([root], { op: 'definition', path: '/etc/hosts', line: 0, character: 0 });
    assert.equal(denied.ok, false);
    assert.equal(denied.error?.code, 'PATH_DENIED');

    // Unsupported extension reports LSP_UNAVAILABLE.
    const txtPath = join(root, 'notes.txt');
    writeFileSync(txtPath, 'hi', 'utf8');
    const unavail = await lsp.query([root], { op: 'hover', path: txtPath });
    assert.equal(unavail.ok, false);
    assert.equal(unavail.error?.code, 'LSP_UNAVAILABLE');
  } finally {
    await lsp.closeAll();
    rmSync(dir, { recursive: true, force: true });
  }
});

test('EHABI lsp.query enforces LspQuery token, allows plan mode, and supports dry-run and replay', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'ruyi-lsp-ehabi-'));
  const root = realpathSync(dir);
  const filePath = join(root, 'app.ts');
  writeFileSync(filePath, 'export const x = 1;\n', 'utf8');
  const lsp = new LspClientManager();
  lsp.registerServer({
    name: 'mock-ts',
    extensions: ['.ts'],
    command: process.execPath,
    args: ['-e', MOCK_LSP_SCRIPT],
    timeoutMs: 5000,
  });
  const fixtures = new FixtureStore();
  const makeToken = (sessionId: string, resource: string, preset = 'build') => {
    const now = Date.now();
    return {
      capId: `cap_${randomUUID()}`,
      sessionId,
      turn: 1,
      step: 1,
      callId: 'call_lsp',
      effectKind: 'LspQuery',
      ops: ['query'],
      resources: [resource],
      write: false,
      preset,
      policyDigest: 'digest-lsp',
      issuedAt: now,
      expiresAt: now + 60_000,
    };
  };
  try {
    const server = new EhabiServer({ workspaceRoots: [root], policyDigestFor: () => 'digest-lsp', lsp, fixtures });
    const init = (await server.handle({
      jsonrpc: '2.0',
      id: 1,
      method: 'ehabi.initialize',
      params: { protocolVersion: '1', kernelVersion: '0.0.25', sessionId: 'ses_lsp', capabilities: ['ndjson'] },
    })) as any;
    assert.equal(init.result.lspEnabled, true);

    // Read-only LspQuery is permitted under plan preset.
    const planOk = (await server.handle({
      jsonrpc: '2.0',
      id: 2,
      method: 'lsp.query',
      params: { op: 'documentSymbol', path: filePath, token: makeToken('ses_lsp', filePath, 'plan') },
    })) as any;
    assert.equal(planOk.result.ok, true);
    assert.equal(planOk.result.content, JSON.stringify([{ name: 'foo', kind: 12 }]));

    // Dry-run simulates without starting LSP.
    const dryServer = new EhabiServer({ workspaceRoots: [root], policyDigestFor: () => 'digest-lsp', lsp, mode: 'dry-run' });
    await dryServer.handle({
      jsonrpc: '2.0',
      id: 1,
      method: 'ehabi.initialize',
      params: { protocolVersion: '1', kernelVersion: '0.0.25', sessionId: 'ses_lsp', capabilities: ['ndjson'] },
    });
    const dryRes = (await dryServer.handle({
      jsonrpc: '2.0',
      id: 2,
      method: 'lsp.query',
      params: { op: 'documentSymbol', path: filePath, token: makeToken('ses_lsp', filePath) },
    })) as any;
    assert.equal(dryRes.result.ok, true);
    assert.equal(dryRes.result.simulated, true);

    // Replay returns recorded outcome.
    const replayServer = new EhabiServer({ workspaceRoots: [root], policyDigestFor: () => 'digest-lsp', mode: 'replay', fixtures });
    await replayServer.handle({
      jsonrpc: '2.0',
      id: 1,
      method: 'ehabi.initialize',
      params: { protocolVersion: '1', kernelVersion: '0.0.25', sessionId: 'ses_lsp', capabilities: ['ndjson'] },
    });
    const replayRes = (await replayServer.handle({
      jsonrpc: '2.0',
      id: 2,
      method: 'lsp.query',
      params: { op: 'documentSymbol', path: filePath, token: makeToken('ses_lsp', filePath, 'plan') },
    })) as any;
    assert.equal(replayRes.result.ok, true);
    assert.equal(replayRes.result.content, JSON.stringify([{ name: 'foo', kind: 12 }]));

    server.close();
    dryServer.close();
    replayServer.close();
  } finally {
    await lsp.closeAll();
    rmSync(dir, { recursive: true, force: true });
  }
});

test('LspClientManager picks matching rootUri in multi-root workspaces and closes broken framing sessions', async () => {
  const dirA = mkdtempSync(join(tmpdir(), 'ruyi-lsp-root-a-'));
  const dirB = mkdtempSync(join(tmpdir(), 'ruyi-lsp-root-b-'));
  const rootA = realpathSync(dirA);
  const rootB = realpathSync(dirB);
  const fileB = join(rootB, 'mod.ts');
  writeFileSync(fileB, 'export const b = 1;\n', 'utf8');

  const rootEchoScript = `
let buf = Buffer.alloc(0);
let rootUri = '';
function send(msg) {
  const body = Buffer.from(JSON.stringify(msg), 'utf8');
  process.stdout.write('Content-Length: ' + body.length + '\\r\\n\\r\\n');
  process.stdout.write(body);
}
process.stdin.on('data', (chunk) => {
  buf = Buffer.concat([buf, chunk]);
  for (;;) {
    const end = buf.indexOf('\\r\\n\\r\\n');
    if (end < 0) break;
    const m = /^content-length:\\s*(\\d+)\\s*$/im.exec(buf.subarray(0, end).toString('ascii'));
    if (!m) break;
    const len = Number(m[1]);
    if (buf.length < end + 4 + len) break;
    const msg = JSON.parse(buf.subarray(end + 4, end + 4 + len).toString('utf8'));
    buf = buf.subarray(end + 4 + len);
    if (msg.method === 'initialize') {
      rootUri = msg.params.rootUri;
      send({ jsonrpc: '2.0', id: msg.id, result: { capabilities: {} } });
    } else if (msg.method === 'textDocument/hover') {
      send({ jsonrpc: '2.0', id: msg.id, result: { rootUri } });
    }
  }
});
`;

  const lsp = new LspClientManager();
  lsp.registerServer({
    name: 'mock-root',
    extensions: ['.ts'],
    command: process.execPath,
    args: ['-e', rootEchoScript],
    timeoutMs: 5000,
  });
  try {
    const res = await lsp.query([rootA, rootB], { op: 'hover', path: fileB, line: 0, character: 0 });
    assert.equal(res.ok, true);
    assert.equal((res.result as { rootUri?: string }).rootUri, `file://${rootB}`);

    // Framing error must close the corrupted session instead of leaving it stuck alive.
    const badLsp = new LspClientManager();
    badLsp.registerServer({
      name: 'bad-framing',
      extensions: ['.ts'],
      command: process.execPath,
      args: ['-e', 'process.stdout.write("X-Content-Length: 2\\r\\n\\r\\n{}")'],
      timeoutMs: 2000,
    });
    writeFileSync(join(rootA, 'bad.ts'), 'export const a = 1;\n', 'utf8');
    const badRes = await badLsp.query([rootA], { op: 'documentSymbol', path: join(rootA, 'bad.ts') });
    assert.equal(badRes.ok, false);
    assert.equal(badRes.error?.code, 'LSP_UNAVAILABLE');
    assert.match(badRes.error?.message ?? '', /framing error/);
    await badLsp.closeAll();
  } finally {
    await lsp.closeAll();
    rmSync(dirA, { recursive: true, force: true });
    rmSync(dirB, { recursive: true, force: true });
  }
});
