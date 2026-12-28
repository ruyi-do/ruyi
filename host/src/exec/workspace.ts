import { createHash, randomUUID } from 'node:crypto';
import { mkdir, readFile, realpath, rename, stat, unlink, writeFile } from 'node:fs/promises';
import { basename, dirname, isAbsolute, join, resolve, sep } from 'node:path';

const MAX_READ_BYTES = 8 * 1024 * 1024;

export interface WorkspaceOpError {
  code: string;
  message: string;
}

export type ResolvePathResult =
  | { ok: true; path: string; root: string }
  | { ok: false; error: WorkspaceOpError };

export function sha256Text(text: string): string {
  return createHash('sha256').update(text, 'utf8').digest('hex');
}

function isWithin(root: string, candidate: string): boolean {
  const prefix = root.endsWith(sep) ? root : root + sep;
  return candidate === root || candidate.startsWith(prefix);
}

function isSensitivePath(absPath: string): boolean {
  const normalized = absPath.split(sep).join('/').toLowerCase();
  const segments = normalized.split('/');
  for (const blocked of ['.ssh', '.aws', '.gnupg', '.kube']) {
    if (segments.includes(blocked)) return true;
  }
  return normalized.includes('/.config/gcloud') || normalized === '/etc/shadow';
}

async function canonicalRoots(roots: string[]): Promise<{ raw: string; real: string }[]> {
  const out: { raw: string; real: string }[] = [];
  for (const root of roots) {
    try {
      const real = await realpath(root);
      out.push({ raw: root, real });
    } catch {
      // Missing root directories cannot anchor workspace operations.
    }
  }
  return out;
}

/**
 * Resolve a requested workspace path to its canonical absolute location.
 * Rejects escapes outside configured roots, sensitive credential locations,
 * and (unless allowMissing) nonexistent targets. Symlinks are resolved through
 * realpath, so a link inside a root that points outside is denied.
 */
export async function resolveWorkspacePath(
  roots: string[],
  requested: string,
  options: { allowMissing?: boolean } = {},
): Promise<ResolvePathResult> {
  if (typeof requested !== 'string' || requested.length === 0 || requested.includes('\0')) {
    return { ok: false, error: { code: 'INVALID_PATH', message: 'path must be a non-empty string' } };
  }
  const canonical = await canonicalRoots(roots);
  if (canonical.length === 0) {
    return { ok: false, error: { code: 'PATH_DENIED', message: 'no workspace roots are available' } };
  }
  const anchor = canonical[0];
  if (anchor === undefined) {
    return { ok: false, error: { code: 'PATH_DENIED', message: 'no workspace roots are available' } };
  }
  const lexical = isAbsolute(requested) ? resolve(requested) : resolve(anchor.real, requested);
  const lexicalRoot = canonical.find((root) => isWithin(root.real, lexical) || isWithin(root.raw, lexical));
  if (lexicalRoot === undefined) {
    return { ok: false, error: { code: 'PATH_DENIED', message: 'path is outside the workspace roots' } };
  }
  const rootReal = lexicalRoot.real;

  let realTarget: string;
  try {
    realTarget = await realpath(lexical);
  } catch {
    if (options.allowMissing !== true) {
      return { ok: false, error: { code: 'NOT_FOUND', message: 'file not found in workspace' } };
    }
    // Walk up to the nearest existing ancestor, then reattach the missing tail.
    let ancestor = lexical;
    const tail: string[] = [];
    let realAncestor: string | undefined;
    for (;;) {
      try {
        realAncestor = await realpath(ancestor);
        break;
      } catch {
        const parent = dirname(ancestor);
        if (parent === ancestor) break;
        tail.unshift(basename(ancestor));
        ancestor = parent;
      }
    }
    if (realAncestor === undefined) {
      return { ok: false, error: { code: 'PATH_DENIED', message: 'no existing ancestor for the target path' } };
    }
    realTarget = join(realAncestor, ...tail);
  }
  if (!isWithin(rootReal, realTarget)) {
    return { ok: false, error: { code: 'PATH_DENIED', message: 'path resolves outside the workspace roots' } };
  }
  if (isSensitivePath(realTarget)) {
    return { ok: false, error: { code: 'PATH_DENIED', message: 'path is in a hard-denied sensitive location' } };
  }
  return { ok: true, path: realTarget, root: rootReal };
}

export interface ReadTextResult {
  ok: boolean;
  path?: string;
  content?: string;
  size?: number;
  error?: WorkspaceOpError;
}

export async function readWorkspaceText(roots: string[], requested: string): Promise<ReadTextResult> {
  const resolved = await resolveWorkspacePath(roots, requested);
  if (!resolved.ok) return { ok: false, error: resolved.error };
  try {
    const info = await stat(resolved.path);
    if (!info.isFile()) {
      return { ok: false, error: { code: 'NOT_A_FILE', message: 'target is not a regular file' } };
    }
    if (info.size > MAX_READ_BYTES) {
      return { ok: false, error: { code: 'TOO_LARGE', message: `file exceeds ${MAX_READ_BYTES} bytes` } };
    }
    const buffer = await readFile(resolved.path);
    const content = new TextDecoder('utf-8', { fatal: true }).decode(buffer);
    return { ok: true, path: resolved.path, content, size: buffer.length };
  } catch (error) {
    return { ok: false, error: { code: 'IO_ERROR', message: (error as Error).message } };
  }
}

/** Atomic write: temp file in the target directory, fsync not exposed by fs/promises, then rename. */
export async function atomicWriteText(path: string, content: string): Promise<void> {
  await mkdir(dirname(path), { recursive: true });
  const temp = join(dirname(path), `.ruyi-tmp-${randomUUID()}`);
  try {
    await writeFile(temp, content, 'utf8');
    await rename(temp, path);
  } catch (error) {
    try {
      await unlink(temp);
    } catch {
      // temp may never have been created
    }
    throw error;
  }
}
