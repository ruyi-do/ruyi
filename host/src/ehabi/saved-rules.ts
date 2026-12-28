import { dirname, isAbsolute, resolve, sep } from 'node:path';
import type { EhabiSavedRule } from '../../../protocol/src/ehabi.ts';

export interface SavedRuleContext {
  action: string;
  resource: string;
  suggestedRule?: EhabiSavedRule;
  workspaceRoots: string[];
}

const SHELL_FORBIDDEN = /[;&|<>`$()\n\r\0\\]/;

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

function isWithinRoot(root: string, candidate: string): boolean {
  const prefix = root.endsWith(sep) ? root : root + sep;
  return candidate === root || candidate.startsWith(prefix);
}

/**
 * Validate an `Allow always` savedRule (§5.4): it must be exactly the tool's
 * suggested pattern; shell patterns must be a safe command prefix (never bare
 * `*`), edit/write patterns must stay under a workspace root and never be `*`
 * or `**` (wildcards allowed only after a concrete in-root prefix), and
 * wildcard `*` for read-like actions requires explicit second confirmation.
 */
export function validateSavedRule(
  raw: unknown,
  context: SavedRuleContext,
  confirmWildcard: boolean,
): { ok: true; rule: EhabiSavedRule } | { ok: false; code: string; message: string } {
  const invalid = (code: string, message: string) => ({ ok: false as const, code, message });
  if (!isRecord(raw) || typeof raw.action !== 'string' || typeof raw.resource !== 'string') {
    return invalid('INVALID_SAVED_RULE', 'savedRule must be {action, resource} strings');
  }
  const action = raw.action;
  const resource = raw.resource;
  if (action.length === 0 || resource.length === 0) {
    return invalid('INVALID_SAVED_RULE', 'savedRule action and resource must be non-empty');
  }
  if (action !== context.action) {
    return invalid('INVALID_SAVED_RULE', 'savedRule action must match the requested action');
  }
  if (context.suggestedRule === undefined) {
    return invalid('SAVED_RULE_NOT_SUGGESTED', 'this request has no suggested saved pattern');
  }
  if (action !== context.suggestedRule.action || resource !== context.suggestedRule.resource) {
    return invalid('SAVED_RULE_NOT_SUGGESTED', 'savedRule must equal the tool-suggested pattern');
  }
  if (action === 'shell') {
    if (resource === '*' || !resource.endsWith(' *')) {
      return invalid('INVALID_SAVED_RULE', 'shell savedRule must be a command prefix ending with " *"');
    }
    const prefix = resource.slice(0, -2);
    if (prefix.trim().length === 0 || prefix.includes('*') || SHELL_FORBIDDEN.test(prefix)) {
      return invalid('INVALID_SAVED_RULE', 'shell savedRule prefix contains forbidden characters or is empty');
    }
    return { ok: true, rule: { action, resource } };
  }
  if (action === 'edit' || action === 'write' || action === 'patch') {
    if (resource === '*' || resource === '**') {
      return invalid('INVALID_SAVED_RULE', 'edit savedRule cannot be a bare wildcard');
    }
    if (resource.split(/[\\/]/).includes('..')) {
      return invalid('INVALID_SAVED_RULE', 'savedRule cannot contain .. segments');
    }
    if (!isAbsolute(resource)) {
      return invalid('INVALID_SAVED_RULE', 'edit savedRule must be an absolute workspace path');
    }
    const wildcardAt = resource.search(/[\*\?]/);
    const concrete = wildcardAt >= 0 ? resource.slice(0, wildcardAt) : resource;
    const base = concrete.endsWith('/') ? concrete : dirname(concrete);
    const baseResolved = resolve(base);
    if (!context.workspaceRoots.some((root) => isWithinRoot(root, baseResolved))) {
      return invalid('SAVED_RULE_OUTSIDE_WORKSPACE', 'edit savedRule must stay inside a workspace root');
    }
    if (baseResolved === '/' || concrete.replace(/[\*\/]/g, '').length === 0) {
      return invalid('INVALID_SAVED_RULE', 'edit savedRule needs a concrete in-workspace path');
    }
    return { ok: true, rule: { action, resource } };
  }
  if (action === 'read' || action === 'glob' || action === 'grep') {
    if (resource === '*' && !confirmWildcard) {
      return invalid('WILDCARD_CONFIRMATION_REQUIRED', 'saving "*" for read-like actions requires confirmWildcard');
    }
  } else if (resource === '*' && !confirmWildcard) {
    return invalid('WILDCARD_CONFIRMATION_REQUIRED', 'saving a bare wildcard requires confirmWildcard');
  }
  return { ok: true, rule: { action, resource } };
}
