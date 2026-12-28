import assert from 'node:assert/strict';
import { existsSync, mkdtempSync, readFileSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import type { SessionId } from '../../protocol/src/core.ts';
import { CapabilityVerifier } from '../src/exec/capability.ts';
import { ToolExecutor } from '../src/exec/tool-executor.ts';
import { HostHttpServer } from '../src/server/http-api.ts';
import { EventStore } from '../src/session/event-store.ts';

test('HTTP clientToken enforces Bearer auth (0600 file), leaves /health open, and blocks cross-origin requests', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'ruyi-auth-'));
  const tokenPath = join(dir, 'client-token');
  const store = new EventStore(':memory:');
  const http = new HostHttpServer({ store, defaultWorkspaceRoots: [dir], clientTokenPath: tokenPath });
  const { url } = await http.start(0);
  try {
    assert.equal(existsSync(tokenPath), true);
    const mode = statSync(tokenPath).mode & 0o777;
    assert.equal(mode, 0o600);
    const token = readFileSync(tokenPath, 'utf8').trim();
    assert.ok(token.length >= 16);

    assert.equal((await fetch(`${url}/health`)).status, 200);
    assert.equal((await fetch(`${url}/sessions`)).status, 401);
    assert.equal((await fetch(`${url}/sessions`, { headers: { authorization: 'Bearer wrong' } })).status, 401);
    assert.equal((await fetch(`${url}/sessions`, { headers: { authorization: `Bearer ${token}` } })).status, 200);

    // Cross-origin CSRF / DNS-rebinding rejection
    const cross = await fetch(`${url}/sessions`, {
      headers: { authorization: `Bearer ${token}`, origin: 'https://evil.example' },
    });
    assert.equal(cross.status, 403);
    const local = await fetch(`${url}/sessions`, {
      headers: { authorization: `Bearer ${token}`, origin: 'http://127.0.0.1:3000' },
    });
    assert.equal(local.status, 200);
  } finally {
    await http.close();
    store.close();
    rmSync(dir, { recursive: true, force: true });
  }
});

test('Seatbelt blocks reading ~/.ssh inside shell.exec on macOS', async (t) => {
  if (process.platform !== 'darwin') {
    t.skip('macOS Seatbelt test');
    return;
  }
  const fakeHome = mkdtempSync(join(tmpdir(), 'ruyi-sb-home-'));
  const ws = mkdtempSync(join(tmpdir(), 'ruyi-sb-ws-'));
  const origHome = process.env['HOME'];
  try {
    const sshDir = join(fakeHome, '.ssh');
    const { mkdirSync } = await import('node:fs');
    mkdirSync(sshDir, { recursive: true });
    const secretFile = join(sshDir, 'id_test');
    writeFileSync(secretFile, 'SUPER_SECRET_KEY', 'utf8');
    process.env['HOME'] = fakeHome;

    const now = Date.now();
    const verifier = new CapabilityVerifier({ now: () => now });
    const executor = new ToolExecutor([ws], { verifier });
    const command = `cat "${secretFile}"`;
    const token = {
      capId: 'cap_sb_1',
      sessionId: 'ses_sb',
      turn: 1,
      step: 1,
      effectKind: 'ShellExec',
      ops: ['exec'],
      resources: [command],
      write: false,
      preset: 'build',
      policyDigest: 'digest',
      issuedAt: now,
      expiresAt: now + 60_000,
    };
    const res = await executor.shell({ command, token }, 'ses_sb', 'digest');
    assert.notEqual(res.exitCode, 0, 'Seatbelt must deny reading ~/.ssh');
    assert.equal(res.stdout.includes('SUPER_SECRET_KEY'), false);
  } finally {
    process.env['HOME'] = origHome;
    rmSync(fakeHome, { recursive: true, force: true });
    rmSync(ws, { recursive: true, force: true });
  }
});

test('deleteSession preserves event_no_delete trigger on remaining sessions', () => {
  const store = new EventStore(':memory:');
  const s1 = 'ses_del_1' as SessionId;
  const s2 = 'ses_del_2' as SessionId;
  store.openSession(s1, ['/tmp']);
  store.openSession(s2, ['/tmp']);
  store.append(s1, [{ type: 'turn/start', data: { turn: 1 } }]);
  store.append(s2, [{ type: 'turn/start', data: { turn: 1 } }]);
  assert.equal(store.deleteSession(s1), true);
  const db = (store as unknown as { db: { exec: (sql: string) => void } }).db;
  assert.throws(() => db.exec('DELETE FROM event'), /append-only/);
  store.close();
});

test('CapabilityVerifier rejects tokens with non-positive TTL (expiresAt <= issuedAt)', () => {
  const now = 10_000;
  const verifier = new CapabilityVerifier({ now: () => now });
  const bad = verifier.verifyAndConsume(
    { sessionId: 's', effectKind: 'FsRead', op: 'read', resource: '/a', write: false, policyDigest: 'd' },
    {
      capId: 'cap_bad_ttl',
      sessionId: 's',
      turn: 1,
      step: 1,
      effectKind: 'FsRead',
      ops: ['read'],
      resources: ['/a'],
      write: false,
      preset: 'build',
      policyDigest: 'd',
      issuedAt: now + 500,
      expiresAt: now + 500,
    },
  );
  assert.equal(bad.ok, false);
  if (!bad.ok) assert.equal(bad.code, 'CAPABILITY_UNKNOWN');
});
