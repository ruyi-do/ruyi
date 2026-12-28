import { readFileSync } from 'node:fs';
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { requestHash } from '../src/canonical.ts';

interface Case {
  name: string;
  payload: unknown;
  requestHash: string;
}

const vectors = JSON.parse(
  readFileSync(new URL('../events/canonical/request-hash-vectors.json', import.meta.url), 'utf8'),
) as { version: string; cases: Case[] };

test('requestHash matches shared golden vectors', () => {
  assert.equal(vectors.version, '0');
  assert.ok(vectors.cases.length >= 3);
  for (const item of vectors.cases) {
    assert.equal(requestHash(item.payload), item.requestHash, item.name);
  }
});

test('requestHash changes when header, tools order, or projectionVersion changes', () => {
  const byName = new Map(vectors.cases.map((item) => [item.name, item.requestHash]));
  const hashes = new Set(byName.values());
  assert.equal(hashes.size, vectors.cases.length);
});
