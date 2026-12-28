import { createHash } from 'node:crypto';

export type JsonValue =
  | null
  | boolean
  | number
  | string
  | JsonValue[]
  | { [key: string]: JsonValue };

export class CanonicalJsonError extends Error {
  constructor(message: string) {
    super(message);
    this.name = 'CanonicalJsonError';
  }
}

const MAX_DEPTH = 512;

function assertWellFormedUnicode(text: string): void {
  for (let i = 0; i < text.length; i += 1) {
    const unit = text.charCodeAt(i);
    if (unit >= 0xd800 && unit <= 0xdbff) {
      const next = text.charCodeAt(i + 1);
      if (!(next >= 0xdc00 && next <= 0xdfff)) {
        throw new CanonicalJsonError('lone surrogates are not canonical JSON');
      }
      i += 1;
    } else if (unit >= 0xdc00 && unit <= 0xdfff) {
      throw new CanonicalJsonError('lone surrogates are not canonical JSON');
    }
  }
}

function serialize(value: unknown, depth: number, ancestors: Set<object>): string {
  if (depth > MAX_DEPTH) {
    throw new CanonicalJsonError(`maximum depth ${MAX_DEPTH} exceeded`);
  }
  if (value === null) return 'null';
  switch (typeof value) {
    case 'boolean':
      return value ? 'true' : 'false';
    case 'number':
      if (!Number.isFinite(value)) {
        throw new CanonicalJsonError('non-finite numbers are not canonical JSON');
      }
      // ES6 shortest round-trip form; -0 serializes as "0".
      return JSON.stringify(value);
    case 'string':
      assertWellFormedUnicode(value);
      return JSON.stringify(value);
    case 'object': {
      if (Array.isArray(value)) {
        if (ancestors.has(value)) throw new CanonicalJsonError('cyclic value');
        ancestors.add(value);
        try {
          const parts: string[] = [];
          for (let i = 0; i < value.length; i += 1) {
            if (!(i in value)) {
              throw new CanonicalJsonError('sparse arrays are not canonical JSON');
            }
            parts.push(serialize(value[i], depth + 1, ancestors));
          }
          return `[${parts.join(',')}]`;
        } finally {
          ancestors.delete(value);
        }
      }
      const proto = Object.getPrototypeOf(value);
      if (proto !== Object.prototype && proto !== null) {
        throw new CanonicalJsonError('only plain objects are canonical JSON');
      }
      if (ancestors.has(value)) throw new CanonicalJsonError('cyclic value');
      ancestors.add(value);
      try {
        const record = value as Record<string, unknown>;
        // Default sort compares UTF-16 code units, matching RFC 8785.
        const keys = Object.keys(record).sort();
        const parts: string[] = [];
        for (const key of keys) {
          const item = record[key];
          if (item === undefined) {
            throw new CanonicalJsonError(`undefined value for key ${JSON.stringify(key)}`);
          }
          assertWellFormedUnicode(key);
          parts.push(`${JSON.stringify(key)}:${serialize(item, depth + 1, ancestors)}`);
        }
        return `{${parts.join(',')}}`;
      } finally {
        ancestors.delete(value);
      }
    }
    default:
      throw new CanonicalJsonError(`unsupported value type: ${typeof value}`);
  }
}

/** Byte-level canonical JSON shared by kernel and host (RFC 8785 subset, §1.8). */
export function canonicalJson(value: unknown): string {
  return serialize(value, 0, new Set<object>());
}

export function sha256Hex(text: string): string {
  return createHash('sha256').update(text, 'utf8').digest('hex');
}

export function canonicalDigest(value: unknown): string {
  return sha256Hex(canonicalJson(value));
}

/** §1.8 requestHash: sha256 over canonicalJson({header, messages, adapterVersion, projectionVersion}). */
export function requestHash(payload: unknown): string {
  return canonicalDigest(payload);
}
