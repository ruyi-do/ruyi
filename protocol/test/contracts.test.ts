import { readFileSync } from 'node:fs';
import assert from 'node:assert/strict';
import { test } from 'node:test';
import {
  CAPABILITY_EFFECTS,
  EHABI_PROTOCOL_VERSION,
  EVENT_TYPES,
  JSON_RPC_ERRORS,
  MAX_EHABI_FRAME_BYTES,
  META_EFFECTS,
  SURFACE_EVENT_TYPES,
  effectClass,
  isSurfaceEventType,
  validateEventInput,
} from '../src/index.ts';
import type { EventInput } from '../src/index.ts';

test('event catalog lists unique types and covers surface events', () => {
  assert.equal(new Set(EVENT_TYPES).size, EVENT_TYPES.length);
  for (const type of SURFACE_EVENT_TYPES) {
    assert.ok((EVENT_TYPES as readonly string[]).includes(type), type);
    assert.equal(isSurfaceEventType(type), true);
  }
  assert.equal(isSurfaceEventType('tool/call'), false);
});

test('event input validation enforces surface metadata rules', () => {
  const turnStart: EventInput = { type: 'turn/start', data: { turn: 1 } };
  validateEventInput(turnStart);

  assert.throws(
    () => validateEventInput({ type: 'turn/start', data: { turn: 1 }, surfaceOp: 'append' } as EventInput),
    /must not carry surface metadata/,
  );

  assert.throws(
    () =>
      validateEventInput({
        type: 'user/message',
        data: { content: [{ type: 'text', text: 'hi' }], source: { kind: 'user' } },
      } as EventInput),
    /requires surfaceOp/,
  );

  validateEventInput({
    type: 'user/message',
    data: { content: [{ type: 'text', text: 'hi' }], source: { kind: 'user' } },
    surfaceOp: 'append',
  });

  assert.throws(
    () =>
      validateEventInput({
        type: 'compaction/summary',
        data: { summary: 's', replacedSeqs: [], sourceEventSeqs: [], strategy: 'mechanical' },
        surfaceOp: { op: 'replace', startSeq: 5, endSeq: 2 },
      } as EventInput),
    /invalid replace range/,
  );

  assert.throws(
    () => validateEventInput({ type: 'not/an-event', data: {} } as unknown as EventInput),
    /unknown event type/,
  );
});

test('effect vocabulary is closed and splits capability vs meta effects', () => {
  const all = [...CAPABILITY_EFFECTS, ...META_EFFECTS];
  assert.equal(new Set(all).size, all.length);
  for (const kind of CAPABILITY_EFFECTS) assert.equal(effectClass(kind), 'capability');
  for (const kind of META_EFFECTS) assert.equal(effectClass(kind), 'meta');

  const shared = JSON.parse(
    readFileSync(new URL('../rules/effects.json', import.meta.url), 'utf8'),
  ) as { version: string; capability: string[]; meta: string[] };
  assert.equal(shared.version, '0');
  assert.deepEqual([...CAPABILITY_EFFECTS], shared.capability);
  assert.deepEqual([...META_EFFECTS], shared.meta);
});

test('permission precedence vectors are well formed', () => {
  const file = JSON.parse(
    readFileSync(new URL('../rules/precedence-vectors.json', import.meta.url), 'utf8'),
  ) as {
    version: string;
    cases: {
      name: string;
      requests: { action: string; resource: string; guardViolations: string[] }[];
      rules: { action: string; resource: string; effect: string }[];
      savedRules: { action: string; resource: string }[];
      hardPolicies: { action: string; resource: string }[];
      expected: string;
    }[];
  };
  assert.equal(file.version, '0');
  assert.ok(file.cases.length >= 8);
  const names = new Set<string>();
  for (const item of file.cases) {
    assert.ok(!names.has(item.name), `duplicate vector ${item.name}`);
    names.add(item.name);
    assert.ok(item.requests.length > 0, item.name);
    assert.ok(['allow', 'ask', 'deny'].includes(item.expected), item.name);
    for (const rule of item.rules) {
      assert.ok(['allow', 'ask', 'deny'].includes(rule.effect), item.name);
    }
  }
});

test('DeepSeek API profile is versioned and marked unverified', () => {
  const profile = JSON.parse(
    readFileSync(new URL('../deepseek/profile.json', import.meta.url), 'utf8'),
  ) as Record<string, unknown>;
  assert.equal(typeof profile.profileVersion, 'string');
  assert.match(String(profile.profileVersion), /unverified/);
  for (const key of ['baseUrl', 'models', 'stream', 'usage', 'errors', 'notes']) {
    assert.ok(key in profile, key);
  }
});

test('EHABI constants match the protocol contract', () => {
  assert.equal(EHABI_PROTOCOL_VERSION, '1');
  assert.equal(MAX_EHABI_FRAME_BYTES, 16 * 1024 * 1024);
  assert.equal(JSON_RPC_ERRORS.methodNotFound, -32601);
  assert.equal(JSON_RPC_ERRORS.invalidParams, -32602);
});
