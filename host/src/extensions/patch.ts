import { readFile, rename, stat, unlink, writeFile } from 'node:fs/promises';
import { randomUUID } from 'node:crypto';
import { dirname, join } from 'node:path';
import { resolveWorkspacePath, sha256Text } from '../exec/workspace.ts';

export interface PatchHunk {
  oldStart: number;
  oldLines: string[];
  newLines: string[];
}

export interface ParsedFilePatch {
  path: string;
  hunks: PatchHunk[];
}

export interface ApplyPatchResult {
  ok: boolean;
  files?: Array<{ path: string; beforeHash: string; afterHash: string; hunks: number }>;
  error?: { code: string; message: string };
}

/**
 * Parse a compact unified diff into per-file hunks for workspace-confined
 * atomic application. Only enabled when adapter capability allows `patch`.
 */
export function parseUnifiedPatch(patchText: string): ParsedFilePatch[] {
  const lines = patchText.replace(/\r\n/g, '\n').split('\n');
  const files: ParsedFilePatch[] = [];
  let current: ParsedFilePatch | null = null;
  let currentHunk: PatchHunk | null = null;
  let oldRemaining = 0;
  let newRemaining = 0;

  const finishHunk = (): void => {
    if (currentHunk !== null && (oldRemaining > 0 || newRemaining > 0)) {
      throw new Error(
        `truncated hunk at line ${currentHunk.oldStart}: remaining old=${oldRemaining} new=${newRemaining}`,
      );
    }
    currentHunk = null;
    oldRemaining = 0;
    newRemaining = 0;
  };

  for (const line of lines) {
    if (currentHunk !== null && (oldRemaining > 0 || newRemaining > 0)) {
      if (line.startsWith('\\ ')) continue;
      if (line.startsWith(' ')) {
        const text = line.slice(1);
        currentHunk.oldLines.push(text);
        currentHunk.newLines.push(text);
        oldRemaining -= 1;
        newRemaining -= 1;
      } else if (line.startsWith('-')) {
        currentHunk.oldLines.push(line.slice(1));
        oldRemaining -= 1;
      } else if (line.startsWith('+')) {
        currentHunk.newLines.push(line.slice(1));
        newRemaining -= 1;
      } else {
        throw new Error(`unexpected line inside hunk: ${JSON.stringify(line)}`);
      }
      if (oldRemaining < 0 || newRemaining < 0) {
        throw new Error(`hunk exceeds declared line count at line ${currentHunk.oldStart}`);
      }
      if (oldRemaining === 0 && newRemaining === 0) {
        finishHunk();
      }
      continue;
    }
    if (line.startsWith('--- ')) {
      finishHunk();
      continue;
    }
    if (line.startsWith('+++ ')) {
      finishHunk();
      const withoutTimestamp = line.slice(4).split('\t')[0] ?? '';
      const rawPath = withoutTimestamp.trim().replace(/^b\//, '');
      if (rawPath.length === 0 || rawPath === '/dev/null') {
        throw new Error('patch file deletions or empty paths are not supported');
      }
      current = { path: rawPath, hunks: [] };
      files.push(current);
      continue;
    }
    if (line.startsWith('@@ ')) {
      finishHunk();
      if (current === null) throw new Error('hunk header before file header');
      const match = /^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@/.exec(line);
      if (match === null) throw new Error(`malformed hunk header: ${line}`);
      oldRemaining = match[2] !== undefined ? Number(match[2]) : 1;
      newRemaining = match[4] !== undefined ? Number(match[4]) : 1;
      currentHunk = {
        oldStart: Number(match[1]),
        oldLines: [],
        newLines: [],
      };
      current.hunks.push(currentHunk);
      if (oldRemaining === 0 && newRemaining === 0) {
        finishHunk();
      }
      continue;
    }
  }
  finishHunk();
  for (const file of files) {
    if (file.hunks.length === 0) {
      throw new Error(`file patch for ${file.path} has no hunks`);
    }
  }
  return files;
}

function applyHunks(original: string, hunks: PatchHunk[]): string {
  const lines = original.replace(/\r\n/g, '\n').split('\n');
  let offset = 0;
  for (const hunk of hunks) {
    if (!Number.isInteger(hunk.oldStart) || hunk.oldStart < 1) {
      throw new Error(`invalid hunk start line: ${hunk.oldStart}`);
    }
    const startIdx = hunk.oldStart - 1 + offset;
    if (startIdx < 0 || startIdx + hunk.oldLines.length > lines.length) {
      throw new Error(`hunk range out of bounds at line ${startIdx + 1}`);
    }
    for (let i = 0; i < hunk.oldLines.length; i += 1) {
      if (lines[startIdx + i] !== hunk.oldLines[i]) {
        throw new Error(
          `hunk mismatch at line ${startIdx + i + 1}: expected ${JSON.stringify(hunk.oldLines[i])}, got ${JSON.stringify(lines[startIdx + i])}`,
        );
      }
    }
    lines.splice(startIdx, hunk.oldLines.length, ...hunk.newLines);
    offset += hunk.newLines.length - hunk.oldLines.length;
  }
  return lines.join('\n');
}

export async function applyWorkspacePatch(
  workspaceRoots: string[],
  patchText: string,
  options: { patchEnabled?: boolean } = {},
): Promise<ApplyPatchResult> {
  if (options.patchEnabled !== true) {
    return {
      ok: false,
      error: {
        code: 'CAPABILITY_DENIED',
        message: 'patch tool is disabled unless adapter capability enables patch',
      },
    };
  }
  let parsed: ParsedFilePatch[];
  try {
    parsed = parseUnifiedPatch(patchText);
  } catch (error) {
    return { ok: false, error: { code: 'INVALID_PATCH', message: (error as Error).message } };
  }
  if (parsed.length === 0) {
    return { ok: false, error: { code: 'INVALID_PATCH', message: 'patch contains no file entries' } };
  }

  // Validate and prepare all targets before writing any file (all-or-nothing check).
  const seenTargets = new Set<string>();
  const prepared: Array<{ absPath: string; mode: number; beforeHash: string; afterHash: string; nextText: string; hunks: number }> = [];
  for (const file of parsed) {
    const resolved = await resolveWorkspacePath(workspaceRoots, file.path, { allowMissing: false });
    if (!resolved.ok) {
      return { ok: false, error: resolved.error };
    }
    if (seenTargets.has(resolved.path)) {
      return {
        ok: false,
        error: { code: 'INVALID_PATCH', message: `duplicate patch target: ${file.path}` },
      };
    }
    seenTargets.add(resolved.path);
    const [original, fileStat] = await Promise.all([readFile(resolved.path, 'utf8'), stat(resolved.path)]);
    let nextText: string;
    try {
      nextText = applyHunks(original, file.hunks);
    } catch (error) {
      return { ok: false, error: { code: 'PATCH_CONFLICT', message: (error as Error).message } };
    }
    prepared.push({
      absPath: resolved.path,
      mode: fileStat.mode & 0o777,
      beforeHash: sha256Text(original),
      afterHash: sha256Text(nextText),
      nextText,
      hunks: file.hunks.length,
    });
  }

  const results: Array<{ path: string; beforeHash: string; afterHash: string; hunks: number }> = [];
  for (const item of prepared) {
    const tmp = join(dirname(item.absPath), `.ruyi-patch-${randomUUID()}.tmp`);
    try {
      await writeFile(tmp, item.nextText, { encoding: 'utf8', mode: item.mode });
      await rename(tmp, item.absPath);
    } catch (error) {
      await unlink(tmp).catch(() => undefined);
      throw error;
    }
    results.push({
      path: item.absPath,
      beforeHash: item.beforeHash,
      afterHash: item.afterHash,
      hunks: item.hunks,
    });
  }
  return { ok: true, files: results };
}
