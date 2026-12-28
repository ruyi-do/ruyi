export type CapabilityErrorCode =
  | 'CAPABILITY_DENIED'
  | 'CAPABILITY_UNKNOWN'
  | 'CAPABILITY_REPLAYED';

export type CapabilityCheckResult =
  | { ok: true }
  | { ok: false; code: CapabilityErrorCode; message: string };

export interface CapabilityExpectation {
  sessionId: string;
  effectKind: string;
  op: string;
  /** Canonical resource: absolute resolved path for fs ops, exact command text for ShellExec. */
  resource: string;
  write: boolean;
  /** Host-folded policy digest the token must be sealed against (§3.2). */
  policyDigest?: string;
}

export interface CapabilityVerifierOptions {
  now?: () => number;
  clockSkewMs?: number;
}

function deny(code: CapabilityErrorCode, message: string): CapabilityCheckResult {
  return { ok: false, code, message };
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

/**
 * Host-side capability token verification (§3.2). The kernel issues one-time
 * structured tokens; the host independently checks session/turn binding,
 * effect kind, op allowlist, resource match, read/write scope, preset,
 * expiry, and single-use consumption. It never trusts the kernel's resource
 * claims without matching them against the concrete request.
 */
export class CapabilityVerifier {
  private readonly used = new Set<string>();
  private readonly now: () => number;
  private readonly clockSkewMs: number;

  constructor(options: CapabilityVerifierOptions = {}) {
    this.now = options.now ?? Date.now;
    this.clockSkewMs = options.clockSkewMs ?? 5000;
  }

  verifyAndConsume(expected: CapabilityExpectation, rawToken: unknown): CapabilityCheckResult {
    if (rawToken === undefined || rawToken === null) {
      return deny('CAPABILITY_DENIED', 'capability token is required');
    }
    if (!isRecord(rawToken)) {
      return deny('CAPABILITY_UNKNOWN', 'capability token must be an object');
    }
    const token = rawToken;
    for (const field of ['capId', 'sessionId', 'effectKind', 'preset', 'policyDigest']) {
      const value = token[field];
      if (typeof value !== 'string' || value.length === 0) {
        return deny('CAPABILITY_UNKNOWN', `malformed capability token: ${field}`);
      }
    }
    if (typeof token['write'] !== 'boolean') {
      return deny('CAPABILITY_UNKNOWN', 'malformed capability token: write');
    }
    if (typeof token['turn'] !== 'number' || !Number.isInteger(token['turn']) || token['turn'] < 1) {
      return deny('CAPABILITY_UNKNOWN', 'malformed capability token: turn');
    }
    if (typeof token['step'] !== 'number' || !Number.isInteger(token['step']) || token['step'] < 1) {
      return deny('CAPABILITY_UNKNOWN', 'malformed capability token: step');
    }
    if (
      typeof token['issuedAt'] !== 'number' ||
      typeof token['expiresAt'] !== 'number' ||
      !Number.isFinite(token['issuedAt']) ||
      !Number.isFinite(token['expiresAt'])
    ) {
      return deny('CAPABILITY_UNKNOWN', 'malformed capability token: timestamps');
    }
    const ops = token['ops'];
    const resources = token['resources'];
    if (!Array.isArray(ops) || !ops.every((op) => typeof op === 'string')) {
      return deny('CAPABILITY_UNKNOWN', 'malformed capability token: ops');
    }
    if (!Array.isArray(resources) || !resources.every((item) => typeof item === 'string')) {
      return deny('CAPABILITY_UNKNOWN', 'malformed capability token: resources');
    }

    const capId = token['capId'] as string;
    if (token['sessionId'] !== expected.sessionId) {
      return deny('CAPABILITY_DENIED', 'capability token belongs to another session');
    }
    if (token['effectKind'] !== expected.effectKind) {
      return deny('CAPABILITY_DENIED', 'capability token effectKind mismatch');
    }
    if (!ops.includes(expected.op)) {
      return deny('CAPABILITY_DENIED', `capability token does not allow op ${expected.op}`);
    }
    if (!resources.includes(expected.resource)) {
      return deny('CAPABILITY_DENIED', 'capability token does not match the requested resource');
    }
    if (expected.write && token['write'] !== true) {
      return deny('CAPABILITY_DENIED', 'capability token is read-only');
    }
    if (token['preset'] === 'plan' && expected.write) {
      return deny('CAPABILITY_DENIED', 'plan preset forbids write effects');
    }
    if (expected.policyDigest !== undefined && token['policyDigest'] !== expected.policyDigest) {
      return deny('CAPABILITY_DENIED', 'capability token policyDigest does not match the current policy snapshot');
    }
    const now = this.now();
    const issuedAt = token['issuedAt'] as number;
    const expiresAt = token['expiresAt'] as number;
    if (expiresAt <= issuedAt) {
      return deny('CAPABILITY_UNKNOWN', 'malformed capability token: expiresAt must be after issuedAt');
    }
    if (now + this.clockSkewMs < issuedAt) {
      return deny('CAPABILITY_DENIED', 'capability token is issued in the future');
    }
    if (now >= expiresAt) {
      return deny('CAPABILITY_DENIED', 'capability token has expired');
    }
    if (this.used.has(capId)) {
      return deny('CAPABILITY_REPLAYED', 'capability token was already consumed');
    }
    this.used.add(capId);
    return { ok: true };
  }

  isConsumed(capId: string): boolean {
    return this.used.has(capId);
  }
}
