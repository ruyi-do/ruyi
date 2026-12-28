import assert from 'node:assert/strict';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import { ExtensionRegistry, FORBIDDEN_EXTENSION_KEYS } from '../src/extensions/registry.ts';
import { applyWorkspacePatch } from '../src/extensions/patch.ts';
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
