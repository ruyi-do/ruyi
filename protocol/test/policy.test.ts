import assert from 'node:assert/strict';
import { test } from 'node:test';
import { canonicalDigest } from '../src/canonical.ts';
import {
  basePolicySnapshot,
  foldPolicySnapshot,
  permissionRuleMatches,
  policyDigestOf,
  savedRulesOf,
  wildcardMatch,
} from '../src/policy.ts';

test('empty fold matches the genesis policy snapshot and digest', () => {
  const snapshot = foldPolicySnapshot(['/b', '/a'], []);
  assert.deepEqual(snapshot, {
    approval: 'ask',
    preset: 'build',
    rules: [],
    savedRules: [],
    workspaceRoots: ['/a', '/b'],
  });
  assert.equal(
    policyDigestOf(snapshot),
    canonicalDigest({
      approval: 'ask',
      preset: 'build',
      rules: [],
      savedRules: [],
      workspaceRoots: ['/a', '/b'],
    }),
  );
  assert.deepEqual(basePolicySnapshot(['/b', '/a']), snapshot);
  assert.deepEqual(savedRulesOf(snapshot), []);
});

test('fold applies policy/set preset, approval and workspace-roots in order', () => {
  const snapshot = foldPolicySnapshot(['/work'], [
    { type: 'policy/set', data: { key: 'preset', value: 'plan' } },
    { type: 'policy/set', data: { key: 'approval', value: 'never' } },
    { type: 'policy/set', data: { key: 'workspace-roots', value: ['/z', '/a'] } },
    { type: 'policy/set', data: { key: 'route', value: { model: 'x' } } },
    { type: 'policy/set', data: { key: 'preset', value: '' } },
    { type: 'policy/set', data: { key: 'approval', value: 'maybe' } },
    { type: 'policy/set', data: { key: 'workspace-roots', value: ['/ok', 7] } },
  ]);
  assert.equal(snapshot.preset, 'plan');
  assert.equal(snapshot.approval, 'never');
  assert.deepEqual(snapshot.workspaceRoots, ['/a', '/z']);

  // Later valid policy/set overrides earlier values.
  const overridden = foldPolicySnapshot(['/work'], [
    { type: 'policy/set', data: { key: 'preset', value: 'plan' } },
    { type: 'policy/set', data: { key: 'preset', value: 'build' } },
    { type: 'policy/set', data: { key: 'approval', value: 'never' } },
    { type: 'policy/set', data: { key: 'approval', value: 'ask' } },
  ]);
  assert.equal(overridden.preset, 'build');
  assert.equal(overridden.approval, 'ask');
});

test('fold tracks permission rule additions, replacements and removals deterministically', () => {
  const events = [
    {
      type: 'permission/rule-added',
      data: { ruleId: 'rule_b', action: 'shell', resource: 'git *', scope: 'project' },
    },
    {
      type: 'permission/rule-added',
      data: { ruleId: 'rule_a', action: 'shell', resource: 'npm test *', scope: 'project' },
    },
    {
      type: 'permission/rule-added',
      data: { ruleId: 'rule_c', action: 'edit', resource: '/work/src/*.ts', scope: 'project' },
    },
    { type: 'permission/rule-added', data: { ruleId: '', action: 'shell', resource: '*' } },
    { type: 'permission/rule-added', data: { action: 'shell', resource: '*' } },
  ];
  const first = foldPolicySnapshot(['/work'], events);
  assert.deepEqual(
    first.savedRules.map((rule) => rule.ruleId),
    ['rule_a', 'rule_b', 'rule_c'],
  );
  assert.deepEqual(savedRulesOf(first), [
    { action: 'shell', resource: 'npm test *' },
    { action: 'shell', resource: 'git *' },
    { action: 'edit', resource: '/work/src/*.ts' },
  ]);

  // Replacing a ruleId in place and removing another keeps sorted deterministic output.
  const second = foldPolicySnapshot(['/work'], [
    ...events,
    { type: 'permission/rule-added', data: { ruleId: 'rule_b', action: 'shell', resource: 'git status *' } },
    { type: 'permission/rule-removed', data: { ruleId: 'rule_a' } },
    { type: 'permission/rule-removed', data: { ruleId: 'missing' } },
    { type: 'permission/rule-removed', data: {} },
  ]);
  assert.deepEqual(second.savedRules, [
    { ruleId: 'rule_b', action: 'shell', resource: 'git status *' },
    { ruleId: 'rule_c', action: 'edit', resource: '/work/src/*.ts' },
  ]);
  assert.notEqual(policyDigestOf(second), policyDigestOf(first));

  // Removing all saved rules returns to the genesis digest (policy/set untouched).
  const cleared = foldPolicySnapshot(['/work'], [
    ...events,
    { type: 'permission/rule-removed', data: { ruleId: 'rule_a' } },
    { type: 'permission/rule-removed', data: { ruleId: 'rule_b' } },
    { type: 'permission/rule-removed', data: { ruleId: 'rule_c' } },
  ]);
  assert.equal(policyDigestOf(cleared), policyDigestOf(basePolicySnapshot(['/work'])));
});

test('wildcard and permission rule matching follow the kernel precedence semantics', () => {
  assert.equal(wildcardMatch('git *', 'git status --short'), true);
  assert.equal(wildcardMatch('git *', 'git'), false);
  assert.equal(wildcardMatch('git *', 'npm test'), false);
  assert.equal(wildcardMatch('/work/src/*.ts', '/work/src/a.ts'), true);
  assert.equal(wildcardMatch('/work/src/*.ts', '/work/src/deep/a.ts'), true);
  assert.equal(wildcardMatch('a?c', 'abc'), true);
  assert.equal(wildcardMatch('a?c', 'ac'), false);
  assert.equal(permissionRuleMatches('shell', 'git status', 'shell', 'git *'), true);
  assert.equal(permissionRuleMatches('shell', 'git status', 'edit', 'git *'), false);
  assert.equal(permissionRuleMatches('read', '/work/a.txt', 'read', '/work/*'), true);
});
