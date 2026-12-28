import { readFileSync } from 'node:fs';
import assert from 'node:assert/strict';
import { test } from 'node:test';
import {
  CanonicalJsonError,
  canonicalDigest,
  canonicalJson,
  sha256Hex,
} from '../src/canonical.ts';

interface Vector {
  name: string;
  input: unknown;
  canonical: string;
}

const vectors = JSON.parse(
  readFileSync(new URL('../events/canonical/vectors.json', import.meta.url), 'utf8'),
) as { version: string; cases: Vector[] };

test('canonicalJson matches golden vectors byte for byte', () => {
  assert.equal(vectors.version, '0');
  assert.ok(vectors.cases.length >= 8);
  for (const vector of vectors.cases) {
    assert.equal(canonicalJson(vector.input), vector.canonical, vector.name);
  }
});

test('canonicalJson uses UTF-16 code unit key ordering', () => {
  const value = { '\uE000': 1, '😀': 2 };
  assert.equal(canonicalJson(value), '{"😀":2,"\uE000":1}');
});

test('canonicalJson serializes -0 as 0 and rejects non-finite numbers', () => {
  assert.equal(canonicalJson(-0), '0');
  assert.throws(() => canonicalJson(Number.NaN), CanonicalJsonError);
  assert.throws(() => canonicalJson(Number.POSITIVE_INFINITY), CanonicalJsonError);
  assert.throws(() => canonicalJson(Number.NEGATIVE_INFINITY), CanonicalJsonError);
});

test('canonicalJson rejects lone surrogates in strings and keys', () => {
  assert.throws(() => canonicalJson('\ud800'), /lone surrogates/);
  assert.throws(() => canonicalJson({ a: 'x\udfffy' }), /lone surrogates/);
  assert.throws(() => canonicalJson({ '\ud800': 1 }), /lone surrogates/);
  assert.equal(canonicalJson('\ud83d\ude00'), '"😀"');
});

test('canonicalJson rejects values that are not JSON', () => {
  assert.throws(() => canonicalJson(undefined), CanonicalJsonError);
  assert.throws(() => canonicalJson({ a: undefined }), CanonicalJsonError);
  assert.throws(() => canonicalJson({ a: 1n }), CanonicalJsonError);
  assert.throws(() => canonicalJson({ a: () => 1 }), CanonicalJsonError);
  assert.throws(() => canonicalJson(new Date(0)), CanonicalJsonError);
  assert.throws(() => canonicalJson(new Map()), CanonicalJsonError);
  const sparse = [1, , 3];
  assert.throws(() => canonicalJson(sparse), CanonicalJsonError);
});

test('canonicalJson rejects cycles and unbounded depth', () => {
  const cyclic: Record<string, unknown> = {};
  cyclic.self = cyclic;
  assert.throws(() => canonicalJson(cyclic), /cyclic/);
  let deep: unknown = 0;
  for (let i = 0; i < 600; i += 1) deep = [deep];
  assert.throws(() => canonicalJson(deep), /maximum depth/);
});

test('digest helpers stay stable', () => {
  assert.equal(
    sha256Hex(''),
    'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
  );
  assert.equal(canonicalDigest({}), sha256Hex('{}'));
});
