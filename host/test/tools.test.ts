import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { existsSync, mkdtempSync, readFileSync, realpathSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import type { SessionId } from '../../protocol/src/core.ts';
import type { JsonRpcSuccess } from '../../protocol/src/ehabi.ts';
import { EhabiServer } from '../src/ehabi/server.ts';
import { ToolExecutor } from '../src/exec/tool-executor.ts';
import { sha256Text } from '../src/exec/workspace.ts';
import { EventStore } from '../src/session/event-store.ts';

function makeToken(overrides: Record<string, unknown> = {}, sessionId = 'ses_tools') {
  const now = Date.now();
  return {
    capId: `cap_${randomUUID()}`,
    sessionId,
    turn: 1,
    step: 1,
    callId: 'call_1',
    effectKind: 'FsWrite',
    ops: ['write'],
    resources: [],
    write: true,
    preset: 'build',
    policyDigest: 'digest-test',
    issuedAt: now,
    expiresAt: now + 60_000,
    ...overrides,
  };
}

async function startToolsServer(root: string, options: { sessionId?: string; toolExecutor?: ToolExecutor } = {}) {
  const store = new EventStore();
  const sessionId = (options.sessionId ?? 'ses_tools') as SessionId;
  const server = new EhabiServer({
    workspaceRoots: [root],
    eventStore: store,
    policyDigestFor: () => 'digest-test',
    ...(options.toolExecutor !== undefined ? { toolExecutor: options.toolExecutor } : {}),
  });
  await server.handle({
    jsonrpc: '2.0',
    id: 1,
    method: 'ehabi.initialize',
    params: { protocolVersion: '1', kernelVersion: '0.0.25', sessionId, capabilities: ['ndjson'] },
  });
  let nextId = 2;
  const call = async (method: string, params: unknown): Promise<any> => {
    const response = (await server.handle({ jsonrpc: '2.0', id: nextId++, method, params })) as JsonRpcSuccess;
    return response.result;
  };
  return { store, server, call, sessionId };
}

test('fs.write and fs.edit succeed inside the workspace with valid tokens', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'ruyi-tools-'));
  const root = realpathSync(dir);
  const { store, server, call, sessionId } = await startToolsServer(root);
  try {
    const target = join(root, 'notes', 'a.txt');
    const write = await call('fs.write', {
      path: target,
      content: 'hello world',
      token: makeToken({ resources: [target] }),
    });
    assert.equal(write.ok, true);
    assert.equal(write.path, target);
    assert.equal(write.size, Buffer.byteLength('hello world'));
    assert.equal(write.contentHash, sha256Text('hello world'));
    assert.equal(readFileSync(target, 'utf8'), 'hello world');

    const readFresh = async (file: string, callId: string) => {
      const read = await call('fs.read', {
        path: file,
        callId,
        token: makeToken({ effectKind: 'FsRead', ops: ['read'], resources: [file], write: false }),
      });
      assert.equal(read.ok, true);
      return read;
    };

    const firstRead = await readFresh(target, 'call_read_1');
    assert.equal(firstRead.content, 'hello world');
    const observed = store
      .readAll(sessionId)
      .filter((event) => event.type === 'fs/observed') as any[];
    assert.equal(observed.length, 1);
    assert.equal(observed[0].data.path, target);
    assert.equal(observed[0].data.contentHash, sha256Text('hello world'));
    assert.equal(observed[0].data.size, Buffer.byteLength('hello world'));
    assert.equal(observed[0].data.callId, 'call_read_1');

    const edit = await call('fs.edit', {
      path: target,
      oldString: 'world',
      newString: 'ruyi',
      token: makeToken({ ops: ['edit'], resources: [target] }),
    });
    assert.equal(edit.ok, true);
    assert.equal(edit.replacements, 1);
    assert.equal(edit.contentHash, sha256Text('hello ruyi'));
    assert.equal(readFileSync(target, 'utf8'), 'hello ruyi');

    await readFresh(target, 'call_read_2');
    const missingNeedle = await call('fs.edit', {
      path: target,
      oldString: 'nope',
      newString: 'x',
      token: makeToken({ ops: ['edit'], resources: [target] }),
    });
    assert.equal(missingNeedle.ok, false);
    assert.equal(missingNeedle.error.code, 'NOT_FOUND');

    const duplicate = await call('fs.write', {
      path: target,
      content: 'x x',
      token: makeToken({ resources: [target] }),
    });
    assert.equal(duplicate.ok, true);
    await readFresh(target, 'call_read_3');
    const ambiguous = await call('fs.edit', {
      path: target,
      oldString: 'x',
      newString: 'y',
      token: makeToken({ ops: ['edit'], resources: [target] }),
    });
    assert.equal(ambiguous.ok, false);
    assert.equal(ambiguous.error.code, 'NOT_UNIQUE_MATCH');
    assert.equal(readFileSync(target, 'utf8'), 'x x');

    const replaceAll = await call('fs.edit', {
      path: target,
      oldString: 'x',
      newString: 'y',
      replaceAll: true,
      token: makeToken({ ops: ['edit'], resources: [target] }),
    });
    assert.equal(replaceAll.ok, true);
    assert.equal(replaceAll.replacements, 2);
    assert.equal(readFileSync(target, 'utf8'), 'y y');

    const badArgs = await call('fs.write', { path: target, content: 7, token: makeToken({ resources: [target] }) });
    assert.equal(badArgs.ok, false);
    assert.equal(badArgs.error.code, 'INVALID_ARGS');
  } finally {
    server.close();
    store.close();
    rmSync(dir, { recursive: true, force: true });
  }
});

test('fs.read requires a FsRead token and fs.edit requires a fresh fs/observed read', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'ruyi-tools-read-'));
  const root = realpathSync(dir);
  const { store, server, call, sessionId } = await startToolsServer(root);
  try {
    const target = join(root, 'file.txt');
    const write = await call('fs.write', {
      path: target,
      content: 'v1',
      token: makeToken({ resources: [target] }),
    });
    assert.equal(write.ok, true);
    const readToken = () =>
      makeToken({ effectKind: 'FsRead', ops: ['read'], resources: [target], write: false });

    const noToken = await call('fs.read', { path: target });
    assert.equal(noToken.ok, false);
    assert.equal(noToken.error.code, 'CAPABILITY_DENIED');
    const wrongToken = await call('fs.read', {
      path: target,
      token: makeToken({ effectKind: 'FsRead', ops: ['read'], resources: [join(root, 'other.txt')], write: false }),
    });
    assert.equal(wrongToken.ok, false);
    assert.equal(wrongToken.error.code, 'CAPABILITY_DENIED');

    // Editing without any prior observed read fails closed.
    const staleNoRead = await call('fs.edit', {
      path: target,
      oldString: 'v1',
      newString: 'v2',
      token: makeToken({ ops: ['edit'], resources: [target] }),
    });
    assert.equal(staleNoRead.ok, false);
    assert.equal(staleNoRead.error.code, 'STALE_READ');
    assert.equal(readFileSync(target, 'utf8'), 'v1');

    const read1 = await call('fs.read', { path: target, callId: 'call_read_1', token: readToken() });
    assert.equal(read1.ok, true);
    assert.equal(read1.content, 'v1');
    const observedEvents = store
      .readAll(sessionId)
      .filter((event) => event.type === 'fs/observed') as any[];
    assert.equal(observedEvents.length, 1);
    assert.equal(observedEvents[0].data.path, target);
    assert.equal(observedEvents[0].data.contentHash, sha256Text('v1'));
    assert.equal(observedEvents[0].data.size, 2);
    assert.equal(observedEvents[0].data.callId, 'call_read_1');
    assert.ok(typeof observedEvents[0].data.mtimeNs === 'number' && observedEvents[0].data.mtimeNs > 0);

    const edit1 = await call('fs.edit', {
      path: target,
      oldString: 'v1',
      newString: 'v2',
      token: makeToken({ ops: ['edit'], resources: [target] }),
    });
    assert.equal(edit1.ok, true);
    assert.equal(readFileSync(target, 'utf8'), 'v2');

    // External modification invalidates the observation hash.
    writeFileSync(target, 'external');
    const staleChanged = await call('fs.edit', {
      path: target,
      oldString: 'v2',
      newString: 'v3',
      token: makeToken({ ops: ['edit'], resources: [target] }),
    });
    assert.equal(staleChanged.ok, false);
    assert.equal(staleChanged.error.code, 'STALE_READ');
    assert.equal(readFileSync(target, 'utf8'), 'external');

    const read2 = await call('fs.read', { path: target, callId: 'call_read_2', token: readToken() });
    assert.equal(read2.ok, true);
    assert.equal(read2.content, 'external');
    const edit2 = await call('fs.edit', {
      path: target,
      oldString: 'external',
      newString: 'v4',
      token: makeToken({ ops: ['edit'], resources: [target] }),
    });
    assert.equal(edit2.ok, true);
    assert.equal(readFileSync(target, 'utf8'), 'v4');
    assert.equal(
      store.readAll(sessionId).filter((event) => event.type === 'fs/observed').length,
      2,
    );
  } finally {
    server.close();
    store.close();
    rmSync(dir, { recursive: true, force: true });
  }
});

test('fs.write enforces workspace confinement and capability-token rules', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'ruyi-tools-'));
  const outside = mkdtempSync(join(tmpdir(), 'ruyi-tools-outside-'));
  const root = realpathSync(dir);
  const outsideReal = realpathSync(outside);
  const { store, server, call } = await startToolsServer(root);
  try {
    const target = join(root, 'capture.txt');
    const outsideTarget = join(outsideReal, 'escape.txt');

    // Outside root is denied even when the token claims that resource.
    const outsideAttempt = await call('fs.write', {
      path: outsideTarget,
      content: 'nope',
      token: makeToken({ resources: [outsideTarget] }),
    });
    assert.equal(outsideAttempt.ok, false);
    assert.equal(outsideAttempt.error.code, 'PATH_DENIED');
    assert.equal(existsSync(outsideTarget), false);

    // Sensitive paths remain denied even inside a workspace root.
    const sshTarget = join(root, '.ssh', 'authorized_keys');
    const sensitive = await call('fs.write', {
      path: sshTarget,
      content: 'nope',
      token: makeToken({ resources: [sshTarget] }),
    });
    assert.equal(sensitive.ok, false);
    assert.equal(sensitive.error.code, 'PATH_DENIED');
    assert.equal(existsSync(sshTarget), false);

    const attempts: { label: string; token: unknown; expected: string }[] = [
      { label: 'missing token', token: undefined, expected: 'CAPABILITY_DENIED' },
      { label: 'malformed token', token: 'not-a-token', expected: 'CAPABILITY_UNKNOWN' },
      { label: 'wrong session', token: makeToken({ resources: [target] }, 'ses_other'), expected: 'CAPABILITY_DENIED' },
      { label: 'wrong effect kind', token: makeToken({ resources: [target], effectKind: 'FsRead' }), expected: 'CAPABILITY_DENIED' },
      { label: 'wrong op', token: makeToken({ resources: [target], ops: ['edit'] }), expected: 'CAPABILITY_DENIED' },
      { label: 'wrong resource', token: makeToken({ resources: [join(root, 'other.txt')] }), expected: 'CAPABILITY_DENIED' },
      { label: 'read-only token', token: makeToken({ resources: [target], write: false }), expected: 'CAPABILITY_DENIED' },
      { label: 'plan preset', token: makeToken({ resources: [target], preset: 'plan' }), expected: 'CAPABILITY_DENIED' },
      {
        label: 'stale policy digest',
        token: makeToken({ resources: [target], policyDigest: 'old-digest' }),
        expected: 'CAPABILITY_DENIED',
      },
      {
        label: 'expired token',
        token: makeToken({ resources: [target], issuedAt: Date.now() - 10_000, expiresAt: Date.now() - 1 }),
        expected: 'CAPABILITY_DENIED',
      },
      {
        label: 'future token',
        token: makeToken({ resources: [target], issuedAt: Date.now() + 60_000, expiresAt: Date.now() + 120_000 }),
        expected: 'CAPABILITY_DENIED',
      },
    ];
    for (const attempt of attempts) {
      const result = await call('fs.write', { path: target, content: 'denied', token: attempt.token });
      assert.equal(result.ok, false, attempt.label);
      assert.equal(result.error.code, attempt.expected, attempt.label);
      assert.equal(existsSync(target), false, `${attempt.label} must not write the file`);
    }

    // Single-use: the same valid token cannot be consumed twice.
    const token = makeToken({ resources: [target] });
    const first = await call('fs.write', { path: target, content: 'first', token });
    assert.equal(first.ok, true);
    const replay = await call('fs.write', { path: target, content: 'second', token });
    assert.equal(replay.ok, false);
    assert.equal(replay.error.code, 'CAPABILITY_REPLAYED');
    assert.equal(readFileSync(target, 'utf8'), 'first');
  } finally {
    server.close();
    store.close();
    rmSync(dir, { recursive: true, force: true });
    rmSync(outside, { recursive: true, force: true });
  }
});

test('shell.exec runs sandboxed inside the workspace and scrubs credentials', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'ruyi-shell-'));
  const outside = mkdtempSync(join(tmpdir(), 'ruyi-shell-outside-'));
  const root = realpathSync(dir);
  const outsideReal = realpathSync(outside);
  const { store, server, call } = await startToolsServer(root);
  const previousSecret = process.env.RUYI_TEST_SECRET;
  process.env.RUYI_TEST_SECRET = 'top-secret-value';
  try {
    const shellToken = (command: string) =>
      makeToken({ effectKind: 'ShellExec', ops: ['exec'], resources: [command], write: true });

    const echo = await call('shell.exec', { command: 'printf shell-ok', token: shellToken('printf shell-ok') });
    assert.equal(echo.ok, true);
    assert.equal(echo.exitCode, 0);
    assert.equal(echo.stdout, 'shell-ok');
    assert.equal(echo.stderr, '');
    assert.equal(echo.timedOut, false);

    const writeInside = await call('shell.exec', {
      command: 'printf inside > inside.txt',
      token: shellToken('printf inside > inside.txt'),
    });
    assert.equal(writeInside.ok, true);
    assert.equal(writeInside.exitCode, 0);
    assert.equal(readFileSync(join(root, 'inside.txt'), 'utf8'), 'inside');

    const escapeCommand = `printf escaped > '${join(outsideReal, 'escape.txt')}'`;
    const escape = await call('shell.exec', { command: escapeCommand, token: shellToken(escapeCommand) });
    assert.equal(escape.ok, true);
    if (process.platform === 'darwin') {
      assert.notEqual(escape.exitCode, 0, 'sandbox must deny writes outside the workspace');
    }
    assert.equal(existsSync(join(outsideReal, 'escape.txt')), false);

    const envCommand = 'printenv RUYI_TEST_SECRET';
    const envCheck = await call('shell.exec', { command: envCommand, token: shellToken(envCommand) });
    assert.equal(envCheck.ok, true);
    assert.notEqual(envCheck.exitCode, 0);
    assert.equal(envCheck.stdout.includes('top-secret-value'), false);

    const homeCommand = 'printenv HOME';
    const homeCheck = await call('shell.exec', { command: homeCommand, token: shellToken(homeCommand) });
    assert.equal(homeCheck.ok, true);
    assert.match(homeCheck.stdout.trim(), /ruyi-shell-home-/);
    assert.notEqual(homeCheck.stdout.trim(), process.env.HOME);

    const sleepCommand = 'sleep 5';
    const timedOut = await call('shell.exec', {
      command: sleepCommand,
      timeoutMs: 120,
      token: shellToken(sleepCommand),
    });
    assert.equal(timedOut.ok, true);
    assert.equal(timedOut.timedOut, true);
    assert.equal(timedOut.exitCode, -1);
    assert.ok(timedOut.durationMs < 3000);

    const workdirEscape = await call('shell.exec', {
      command: 'pwd',
      workdir: '../outside',
      token: shellToken('pwd'),
    });
    assert.equal(workdirEscape.ok, false);
    assert.equal(workdirEscape.error.code, 'PATH_DENIED');

    const noToken = await call('shell.exec', { command: 'pwd' });
    assert.equal(noToken.ok, false);
    assert.equal(noToken.error.code, 'CAPABILITY_DENIED');

    const wrongResource = await call('shell.exec', {
      command: 'pwd',
      token: shellToken('printf other'),
    });
    assert.equal(wrongResource.ok, false);
    assert.equal(wrongResource.error.code, 'CAPABILITY_DENIED');

    const reused = await call('shell.exec', { command: 'printf shell-ok', token: shellToken('printf shell-ok') });
    assert.equal(reused.ok, true);
    const reusedAgain = await call('shell.exec', {
      command: 'printf shell-ok',
      token: makeToken({ effectKind: 'ShellExec', ops: ['exec'], resources: ['printf shell-ok'] }),
    });
    assert.equal(reusedAgain.ok, true);
  } finally {
    if (previousSecret === undefined) delete process.env.RUYI_TEST_SECRET;
    else process.env.RUYI_TEST_SECRET = previousSecret;
    server.close();
    store.close();
    rmSync(dir, { recursive: true, force: true });
    rmSync(outside, { recursive: true, force: true });
  }
});

test('shell output truncation cap is enforced and clock.now is exposed', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'ruyi-shell-'));
  const root = realpathSync(dir);
  const executor = new ToolExecutor([root], { maxOutputBytes: 8 });
  const { store, server, call } = await startToolsServer(root, { toolExecutor: executor });
  try {
    const command = 'printf 0123456789abcdef';
    const result = await call('shell.exec', {
      command,
      token: makeToken({ effectKind: 'ShellExec', ops: ['exec'], resources: [command] }),
    });
    assert.equal(result.ok, true);
    assert.equal(result.stdout, '01234567');
    assert.equal(result.truncated, true);

    const clock = await call('clock.now', {});
    assert.equal(typeof clock.nowMs, 'number');
    assert.ok(clock.nowMs > 0);

    const before = Date.now();
    const token = makeToken({ resources: [join(root, 'now.txt')] });
    const write = await call('fs.write', { path: join(root, 'now.txt'), content: 'ok', token });
    assert.equal(write.ok, true);
    assert.ok(Date.now() >= before);
  } finally {
    server.close();
    store.close();
    rmSync(dir, { recursive: true, force: true });
  }
});
