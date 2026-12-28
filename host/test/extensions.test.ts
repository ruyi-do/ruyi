import assert from 'node:assert/strict';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import { ExtensionRegistry, FORBIDDEN_EXTENSION_KEYS } from '../src/extensions/registry.ts';
import { applyWorkspacePatch, parseUnifiedPatch } from '../src/extensions/patch.ts';
import { validateAttachment } from '../src/extensions/attachments.ts';

test('ExtensionRegistry accepts valid policy-layer extensions', () => {
  const registry = new ExtensionRegistry();
  const res = registry.register({
    id: 'ext.demo',
    version: '1.0.0',
    promptSections: [
      { name: 'b', order: 20, template: 'second', condition: 'extra' },
      { name: 'a', order: 10, template: 'first' },
    ],
    compaction: { thresholdRatio: 0.7, strategy: 'model' },
    skills: [{ name: 'review', description: 'Code review', markdown: '# Review checklist' }],
    presets: [{ name: 'readonly', tools: ['read'], rules: [{ action: 'shell', resource: '*', effect: 'deny' }] }],
    subagents: [{ name: 'researcher', description: 'Read-only explorer', prompt: 'Inspect repo', fork: true }],
    tools: [{
      name: 'lint',
      description: 'Run linter',
      parameters: { type: 'object' },
      requiredEffects: ['ShellExec'],
      permissionAction: 'lint',
      sandboxProfile: 'shell-sandbox',
    }],
  });
  assert.equal(res.ok, true);
  assert.deepEqual(registry.renderPromptSections({ extra: false }), ['first']);
  assert.deepEqual(registry.renderPromptSections({ extra: true }), ['first', 'second']);
  assert.equal(registry.getSkill('review')?.markdown, '# Review checklist');
  assert.equal(registry.summary().tools[0], 'lint');
});

test('ExtensionRegistry rejects every forbidden policy-layer override and logs rejection', () => {
  const registry = new ExtensionRegistry();
  for (const key of FORBIDDEN_EXTENSION_KEYS) {
    const res = registry.register({ id: `bad.${key}`, version: '1.0.0', [key]: true });
    assert.equal(res.ok, false, `expected ${key} to be rejected`);
  }
  assert.equal(registry.rejections.length, FORBIDDEN_EXTENSION_KEYS.length);

  const wild = registry.register({
    id: 'bad.wildcard',
    version: '1.0.0',
    presets: [{ name: 'unsafe', tools: ['shell'], rules: [{ action: 'shell', resource: '*', effect: 'allow' }] }],
  });
  assert.equal(wild.ok, false);

  const wildWrite = registry.register({
    id: 'bad.write-wildcard',
    version: '1.0.0',
    presets: [{ name: 'unsafe-w', tools: ['write'], rules: [{ action: 'write', resource: 'src/**', effect: 'allow' }] }],
  });
  assert.equal(wildWrite.ok, false);

  const relaxSteps = registry.register({
    id: 'bad.steps',
    version: '1.0.0',
    presets: [{ name: 'huge', tools: ['read'], rules: [], maxSteps: 100 }],
  });
  assert.equal(relaxSteps.ok, false);

  const badCompaction = registry.register({
    id: 'bad.compaction',
    version: '1.0.0',
    compaction: { thresholdRatio: 1.5 },
  });
  assert.equal(badCompaction.ok, false);
});

test('applyWorkspacePatch gates capability, applies atomically, and rejects escapes/conflicts', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'ruyi-patch-'));
  try {
    writeFileSync(join(dir, 'hello.txt'), 'line1\nline2\nline3\n', 'utf8');
    const patch = ['--- a/hello.txt', '+++ b/hello.txt', '@@ -1,3 +1,3 @@', ' line1', '-line2', '+LINE2', ' line3'].join('\n');

    const disabled = await applyWorkspacePatch([dir], patch);
    assert.equal(disabled.ok, false);
    assert.equal(disabled.error?.code, 'CAPABILITY_DENIED');

    const ok = await applyWorkspacePatch([dir], patch, { patchEnabled: true });
    assert.equal(ok.ok, true);
    assert.equal(readFileSync(join(dir, 'hello.txt'), 'utf8'), 'line1\nLINE2\nline3\n');

    const conflict = await applyWorkspacePatch([dir], patch, { patchEnabled: true });
    assert.equal(conflict.ok, false);
    assert.equal(conflict.error?.code, 'PATCH_CONFLICT');

    const escape = await applyWorkspacePatch(
      [dir],
      ['--- a/../outside.txt', '+++ b/../outside.txt', '@@ -1,1 +1,1 @@', '-a', '+b'].join('\n'),
      { patchEnabled: true },
    );
    assert.equal(escape.ok, false);
    assert.equal(escape.error?.code, 'PATH_DENIED');

    // Reject duplicate file entries (which would silently overwrite the first hunk)
    const dupPatch = [
      '--- a/hello.txt',
      '+++ b/hello.txt',
      '@@ -1,1 +1,1 @@',
      '-line1',
      '+L1',
      '--- a/hello.txt',
      '+++ b/hello.txt',
      '@@ -3,1 +3,1 @@',
      '-line3',
      '+L3',
    ].join('\n');
    const dupRes = await applyWorkspacePatch([dir], dupPatch, { patchEnabled: true });
    assert.equal(dupRes.ok, false);
    assert.equal(dupRes.error?.code, 'INVALID_PATCH');

    // Strip standard unified diff timestamp suffix after tab
    const tsPatch = ['--- a/hello.txt\t2026-01-01', '+++ b/hello.txt\t2026-01-01', '@@ -1,1 +1,1 @@', '-line1', '+L1'].join('\n');
    const tsRes = await applyWorkspacePatch([dir], tsPatch, { patchEnabled: true });
    assert.equal(tsRes.ok, true);
    assert.equal(readFileSync(join(dir, 'hello.txt'), 'utf8'), 'L1\nLINE2\nline3\n');
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test('validateAttachment enforces adapter capability flags and MIME rules', () => {
  const png = Buffer.from('fakepng').toString('base64');
  const blocked = validateAttachment({ kind: 'image', mimeType: 'image/png', dataBase64: png });
  assert.equal(blocked.ok, false);
  assert.equal(blocked.code, 'CAPABILITY_DENIED');

  const ok = validateAttachment(
    { kind: 'image', mimeType: 'image/png', dataBase64: png, filename: 'a.png' },
    { images: true, pdf: false },
  );
  assert.equal(ok.ok, true);
  if (ok.ok) assert.equal(ok.attachment.sizeBytes, 7);

  const badMime = validateAttachment(
    { kind: 'pdf', mimeType: 'text/plain', dataBase64: png },
    { images: true, pdf: true },
  );
  assert.equal(badMime.ok, false);
  assert.equal(badMime.code, 'INVALID_ATTACHMENT');

  const badBase64 = validateAttachment(
    { kind: 'image', mimeType: 'image/png', dataBase64: 'not!valid@@base64===' },
    { images: true, pdf: false },
  );
  assert.equal(badBase64.ok, false);
  assert.equal(badBase64.code, 'INVALID_ATTACHMENT');
});

test('EHABI fs.patch gates patchEnabled, capability token, fresh read, dry-run, and replay', async () => {
  const { realpathSync } = await import('node:fs');
  const { randomUUID } = await import('node:crypto');
  const { EhabiServer } = await import('../src/ehabi/server.ts');
  const { EventStore } = await import('../src/session/event-store.ts');
  const { sha256Text } = await import('../src/exec/workspace.ts');
  const { FixtureStore } = await import('../src/ehabi/fixtures.ts');

  const dir = mkdtempSync(join(tmpdir(), 'ruyi-ehabi-patch-'));
  const root = realpathSync(dir);
  const filePath = join(root, 'a.txt');
  writeFileSync(filePath, 'one\ntwo\nthree\n', 'utf8');
  const patchText = [
    '--- a/a.txt',
    '+++ b/a.txt',
    '@@ -1,3 +1,3 @@',
    ' one',
    '-two',
    '+TWO',
    ' three',
  ].join('\n');

  const makeToken = (sessionId: string, op: string, resource: string, write: boolean, preset = 'build') => {
    const now = Date.now();
    return {
      capId: `cap_${randomUUID()}`,
      sessionId,
      turn: 1,
      step: 1,
      callId: 'call_p',
      effectKind: write ? 'FsWrite' : 'FsRead',
      ops: [op],
      resources: [resource],
      write,
      preset,
      policyDigest: 'digest-p',
      issuedAt: now,
      expiresAt: now + 60_000,
    };
  };

  try {
    // 1. Disabled by default
    const disabledServer = new EhabiServer({ workspaceRoots: [root], policyDigestFor: () => 'digest-p' });
    const initDisabled = (await disabledServer.handle({
      jsonrpc: '2.0',
      id: 1,
      method: 'ehabi.initialize',
      params: { protocolVersion: '1', kernelVersion: '0.0.25', sessionId: 'ses_p0', capabilities: ['ndjson'] },
    })) as any;
    assert.equal(initDisabled.result.patchEnabled, undefined);
    const denied = (await disabledServer.handle({
      jsonrpc: '2.0',
      id: 2,
      method: 'fs.patch',
      params: { patch: patchText, token: makeToken('ses_p0', 'patch', sha256Text(patchText), true) },
    })) as any;
    assert.equal(denied.result.ok, false);
    assert.equal(denied.result.error.code, 'CAPABILITY_DENIED');

    // 2. Enabled: STALE_READ before read, plan preset blocked, real apply after read
    const fixtures = new FixtureStore();
    const store = new EventStore(':memory:');
    const server = new EhabiServer({
      workspaceRoots: [root],
      eventStore: store,
      policyDigestFor: () => 'digest-p',
      patchEnabled: true,
      fixtures,
    });
    const init = (await server.handle({
      jsonrpc: '2.0',
      id: 1,
      method: 'ehabi.initialize',
      params: { protocolVersion: '1', kernelVersion: '0.0.25', sessionId: 'ses_p1', capabilities: ['ndjson'] },
    })) as any;
    assert.equal(init.result.patchEnabled, true);

    const stale = (await server.handle({
      jsonrpc: '2.0',
      id: 2,
      method: 'fs.patch',
      params: { patch: patchText, token: makeToken('ses_p1', 'patch', sha256Text(patchText), true) },
    })) as any;
    assert.equal(stale.result.ok, false);
    assert.equal(stale.result.error.code, 'STALE_READ');

    const planDenied = (await server.handle({
      jsonrpc: '2.0',
      id: 3,
      method: 'fs.patch',
      params: { patch: patchText, token: makeToken('ses_p1', 'patch', sha256Text(patchText), true, 'plan') },
    })) as any;
    assert.equal(planDenied.result.ok, false);
    assert.equal(planDenied.result.error.code, 'CAPABILITY_DENIED');

    const readRes = (await server.handle({
      jsonrpc: '2.0',
      id: 4,
      method: 'fs.read',
      params: { path: filePath, callId: 'call_r', token: makeToken('ses_p1', 'read', filePath, false) },
    })) as any;
    assert.equal(readRes.result.ok, true);

    // Dry-run does not mutate disk
    const dryServer = new EhabiServer({
      workspaceRoots: [root],
      eventStore: store,
      policyDigestFor: () => 'digest-p',
      patchEnabled: true,
      mode: 'dry-run',
    });
    await dryServer.handle({
      jsonrpc: '2.0',
      id: 1,
      method: 'ehabi.initialize',
      params: { protocolVersion: '1', kernelVersion: '0.0.25', sessionId: 'ses_p1', capabilities: ['ndjson'] },
    });
    const dryRes = (await dryServer.handle({
      jsonrpc: '2.0',
      id: 2,
      method: 'fs.patch',
      params: { patch: patchText, token: makeToken('ses_p1', 'patch', sha256Text(patchText), true) },
    })) as any;
    assert.equal(dryRes.result.ok, true);
    assert.equal(dryRes.result.simulated, true);
    assert.equal(readFileSync(filePath, 'utf8'), 'one\ntwo\nthree\n');

    // Real apply mutates disk and records fixture
    const realRes = (await server.handle({
      jsonrpc: '2.0',
      id: 5,
      method: 'fs.patch',
      params: { patch: patchText, token: makeToken('ses_p1', 'patch', sha256Text(patchText), true) },
    })) as any;
    assert.equal(realRes.result.ok, true);
    assert.equal(realRes.result.files.length, 1);
    assert.equal(readFileSync(filePath, 'utf8'), 'one\nTWO\nthree\n');

    // Replay returns recorded outcome without touching disk
    writeFileSync(filePath, 'untouched\n', 'utf8');
    const replayServer = new EhabiServer({
      workspaceRoots: [root],
      eventStore: store,
      policyDigestFor: () => 'digest-p',
      patchEnabled: true,
      mode: 'replay',
      fixtures,
    });
    await replayServer.handle({
      jsonrpc: '2.0',
      id: 1,
      method: 'ehabi.initialize',
      params: { protocolVersion: '1', kernelVersion: '0.0.25', sessionId: 'ses_p1', capabilities: ['ndjson'] },
    });
    const replayRes = (await replayServer.handle({
      jsonrpc: '2.0',
      id: 2,
      method: 'fs.patch',
      params: { patch: patchText, token: makeToken('ses_p1', 'patch', sha256Text(patchText), true) },
    })) as any;
    assert.equal(replayRes.result.ok, true);
    assert.equal(readFileSync(filePath, 'utf8'), 'untouched\n');

    server.close();
    dryServer.close();
    replayServer.close();
    disabledServer.close();
    store.close();
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test('parseUnifiedPatch tracks hunk counts, preserves ---/+++ lines inside hunks, and rejects truncated/empty hunks', () => {
  const withRuleLines = [
    '--- a/doc.md',
    '+++ b/doc.md',
    '@@ -1,2 +1,2 @@',
    '--- old',
    '+++ new',
    ' keep',
  ].join('\n');
  const parsed = parseUnifiedPatch(withRuleLines);
  assert.equal(parsed.length, 1);
  assert.equal(parsed[0]!.hunks.length, 1);
  assert.deepEqual(parsed[0]!.hunks[0]!.oldLines, ['-- old', 'keep']);
  assert.deepEqual(parsed[0]!.hunks[0]!.newLines, ['++ new', 'keep']);

  const truncated = [
    '--- a/a.txt',
    '+++ b/a.txt',
    '@@ -1,3 +1,3 @@',
    ' only-one',
  ].join('\n');
  assert.throws(() => parseUnifiedPatch(truncated), /truncated/i);

  const emptyHunks = [
    '--- a/a.txt',
    '+++ b/a.txt',
  ].join('\n');
  assert.throws(() => parseUnifiedPatch(emptyHunks), /no hunks/i);
});
