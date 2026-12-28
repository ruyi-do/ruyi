import { canonicalDigest } from './canonical.ts';
import type { SavedRule } from './core.ts';

/** A project-level saved rule entry kept in the folded policy snapshot. */
export interface PolicyRuleEntry {
  ruleId: string;
  action: string;
  resource: string;
}

/**
 * Folded policy snapshot (§3.2). `policyDigest` is `sha256(canonicalJson(snapshot))`
 * and is recomputed by the host from the append-only log; the kernel uses the
 * digest it received from initialize/policy.get when sealing capability tokens.
 */
export interface PolicySnapshot {
  approval: 'ask' | 'never';
  preset: string;
  rules: PolicyRuleEntry[];
  savedRules: PolicyRuleEntry[];
  workspaceRoots: string[];
}

export interface PolicyBaseOptions {
  approval?: 'ask' | 'never';
  preset?: string;
}

export function basePolicySnapshot(workspaceRoots: string[], options: PolicyBaseOptions = {}): PolicySnapshot {
  return {
    approval: options.approval ?? 'ask',
    preset: options.preset ?? 'build',
    rules: [],
    savedRules: [],
    workspaceRoots: [...workspaceRoots].sort(),
  };
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

function compareStrings(a: string, b: string): number {
  return a < b ? -1 : a > b ? 1 : 0;
}

/**
 * Deterministically fold `policy/set`, `permission/rule-added` and
 * `permission/rule-removed` events into the current policy snapshot.
 * Malformed payloads are ignored; the log is append-only so folding is stable.
 */
export function foldPolicySnapshot(
  workspaceRoots: string[],
  events: Iterable<{ type: string; data: unknown }>,
  options: PolicyBaseOptions = {},
): PolicySnapshot {
  let approval: 'ask' | 'never' = options.approval ?? 'ask';
  let preset = options.preset ?? 'build';
  let roots = [...workspaceRoots].sort();
  const rulesById = new Map<string, PolicyRuleEntry>();

  for (const event of events) {
    const data = event.data;
    if (!isRecord(data)) continue;
    if (event.type === 'policy/set') {
      const key = data['key'];
      const value = data['value'];
      if (key === 'preset' && typeof value === 'string' && value.length > 0) {
        preset = value;
      } else if (key === 'approval' && (value === 'ask' || value === 'never')) {
        approval = value;
      } else if (
        key === 'workspace-roots' &&
        Array.isArray(value) &&
        value.every((item) => typeof item === 'string' && item.length > 0)
      ) {
        roots = [...(value as string[])].sort();
      }
    } else if (event.type === 'permission/rule-added') {
      const ruleId = data['ruleId'];
      const action = data['action'];
      const resource = data['resource'];
      if (typeof ruleId === 'string' && ruleId.length > 0 && typeof action === 'string' && action.length > 0 && typeof resource === 'string' && resource.length > 0) {
        rulesById.set(ruleId, { ruleId, action, resource });
      }
    } else if (event.type === 'permission/rule-removed') {
      const ruleId = data['ruleId'];
      if (typeof ruleId === 'string') {
        rulesById.delete(ruleId);
      }
    }
  }

  const savedRules = [...rulesById.values()].sort((a, b) => compareStrings(a.ruleId, b.ruleId));
  return {
    approval,
    preset,
    rules: [],
    savedRules,
    workspaceRoots: roots,
  };
}

export function policyDigestOf(snapshot: PolicySnapshot): string {
  return canonicalDigest(snapshot);
}

/** The `{action, resource}` list shared with the kernel (without internal rule ids). */
export function savedRulesOf(snapshot: PolicySnapshot): SavedRule[] {
  return snapshot.savedRules.map((rule) => ({ action: rule.action, resource: rule.resource }));
}

/** Matches the kernel-side default shell policy: saved rule matches this exact command. */
export function permissionRuleMatches(action: string, resource: string, patternAction: string, patternResource: string): boolean {
  return action === patternAction && wildcardMatch(patternResource, resource);
}

/** Whole-value wildcard matching: `*` matches zero or more code points, `?` exactly one. */
export function wildcardMatch(pattern: string, text: string): boolean {
  const p = Array.from(pattern);
  const t = Array.from(text);
  let pi = 0;
  let ti = 0;
  let star = -1;
  let starTi = 0;
  while (ti < t.length) {
    if (pi < p.length && (p[pi] === '?' || p[pi] === t[ti])) {
      pi += 1;
      ti += 1;
    } else if (pi < p.length && p[pi] === '*') {
      star = pi;
      starTi = ti;
      pi += 1;
    } else if (star >= 0) {
      pi = star + 1;
      starTi += 1;
      ti = starTi;
    } else {
      return false;
    }
  }
  while (pi < p.length && p[pi] === '*') pi += 1;
  return pi === p.length;
}
