import { spawn } from 'node:child_process';
import type { ChildProcess } from 'node:child_process';
import { existsSync, mkdtempSync, realpathSync, rmSync } from 'node:fs';
import { readFile, stat } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import type { EhabiSimulationPreview } from '../../../protocol/src/ehabi.ts';
import { CapabilityVerifier } from './capability.ts';
import type { CapabilityVerifierOptions } from './capability.ts';
import {
  atomicWriteText,
  readWorkspaceText,
  resolveWorkspacePath,
  sha256Text,
} from './workspace.ts';
import type { ReadTextResult, WorkspaceOpError } from './workspace.ts';

const MAX_EDIT_BYTES = 8 * 1024 * 1024;
const DEFAULT_SHELL_TIMEOUT_MS = 120_000;
const DEFAULT_MAX_OUTPUT_BYTES = 1024 * 1024;

export interface WriteResult {
  ok: boolean;
  path?: string;
  size?: number;
  contentHash?: string;
  error?: WorkspaceOpError;
  simulated?: true;
  preview?: EhabiSimulationPreview;
}

export interface EditResult extends WriteResult {
  replacements?: number;
}

export interface ShellResult {
  ok: boolean;
  exitCode: number;
  timedOut: boolean;
  stdout: string;
  stderr: string;
  truncated: boolean;
  durationMs?: number;
  error?: WorkspaceOpError;
  simulated?: true;
  preview?: EhabiSimulationPreview;
  jobId?: string;
}

export interface BackgroundShellSpawn {
  ok: true;
  child: ChildProcess;
  pid: number;
  pgid: number;
  command: string;
  workdir: string;
  pty: boolean;
  timeoutMs: number;
}

export interface BackgroundShellFailure {
  ok: false;
  error: WorkspaceOpError;
}

export interface ToolExecutorOptions {
  verifier?: CapabilityVerifier;
  verifierOptions?: CapabilityVerifierOptions;
  shellTimeoutMs?: number;
  maxOutputBytes?: number;
  platform?: NodeJS.Platform;
  sandboxExecPath?: string;
  bwrapPath?: string;
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

function fail(code: string, message: string): { ok: false; error: WorkspaceOpError } {
  return { ok: false, error: { code, message } };
}

function sandboxEscape(path: string): string {
  return path.replace(/\\/g, '\\\\').replace(/"/g, '\\"');
}

function countOccurrences(haystack: string, needle: string): number {
  let count = 0;
  let from = 0;
  for (;;) {
    const index = haystack.indexOf(needle, from);
    if (index < 0) return count;
    count += 1;
    from = index + needle.length;
  }
}

/**
 * Executes host-side effects behind EHABI: read/write/edit are confined to
 * workspace roots via realpath checks; write/edit/shell require a valid
 * one-time capability token verified against the concrete effect; shell runs
 * inside a platform sandbox with a whitelisted environment and timeout.
 */
const PTY_BRIDGE_SCRIPT =
  'import os,pty,select,subprocess,sys;' +
  '\ndef wa(fd,b):\n' +
  ' v=memoryview(b)\n' +
  ' while v:\n' +
  '  n=os.write(fd,v)\n' +
  '  if n<=0: raise OSError(5,"short write")\n' +
  '  v=v[n:]\n' +
  'm,s=pty.openpty();' +
  'p=subprocess.Popen(["/bin/sh","-c",sys.argv[1]],stdin=s,stdout=s,stderr=s,close_fds=True);' +
  'os.close(s);' +
  'si=sys.stdin.fileno();so=True;wo=True;' +
  '\nwhile True:\n' +
  ' rf=[m]+([si] if so else [])\n' +
  ' r,_,_=select.select(rf,[],[],0.05)\n' +
  ' if si in r:\n' +
  '  try: d=os.read(si,4096)\n' +
  '  except OSError: d=b""\n' +
  '  if not d: so=False\n' +
  '  else:\n' +
  '   try: wa(m,d)\n' +
  '   except OSError: so=False\n' +
  ' if m in r:\n' +
  '  try: o=os.read(m,4096)\n' +
  '  except OSError: break\n' +
  '  if not o: break\n' +
  '  if wo:\n' +
  '   try: wa(1,o)\n' +
  '   except OSError: wo=False\n' +
  ' if p.poll() is not None:\n' +
  '  while True:\n' +
  '   r2,_,_=select.select([m],[],[],0.01)\n' +
  '   if not r2: break\n' +
  '   try: o=os.read(m,4096)\n' +
  '   except OSError: break\n' +
  '   if not o: break\n' +
  '   if wo:\n' +
  '    try: wa(1,o)\n' +
  '    except OSError: wo=False\n' +
  '  break\n' +
  'os.close(m);raise SystemExit(p.wait())';

export class ToolExecutor {
  private readonly roots: string[];
  private readonly verifier: CapabilityVerifier;
  private readonly shellTimeoutMs: number;
  private readonly maxOutputBytes: number;
  private readonly platform: NodeJS.Platform;
  private readonly sandboxExecPath: string;
  private readonly bwrapPath: string;
  private shellHome: string | undefined;

  constructor(workspaceRoots: string[], options: ToolExecutorOptions = {}) {
    this.roots = workspaceRoots.map((root) => {
      try {
        return realpathSync(root);
      } catch {
        return root;
      }
    });
    this.verifier = options.verifier ?? new CapabilityVerifier(options.verifierOptions ?? {});
    this.shellTimeoutMs = options.shellTimeoutMs ?? DEFAULT_SHELL_TIMEOUT_MS;
    this.maxOutputBytes = options.maxOutputBytes ?? DEFAULT_MAX_OUTPUT_BYTES;
    this.platform = options.platform ?? process.platform;
    this.sandboxExecPath = options.sandboxExecPath ?? '/usr/bin/sandbox-exec';
    this.bwrapPath = options.bwrapPath ?? '/usr/bin/bwrap';
  }

  get capabilityVerifier(): CapabilityVerifier {
    return this.verifier;
  }

  read(requested: string): Promise<ReadTextResult> {
    return readWorkspaceText(this.roots, requested);
  }

  /** DryRun FsWrite: validate confinement + capability token, compute preview, never touch disk. */
  async simulateWrite(
    params: unknown,
    sessionId: string,
    policyDecision: 'would_allow' | 'would_ask' | 'would_deny',
    policyDigest?: string,
  ): Promise<WriteResult> {
    if (!isRecord(params) || typeof params['path'] !== 'string' || typeof params['content'] !== 'string') {
      return fail('INVALID_ARGS', 'write requires string path and content');
    }
    const resolved = await resolveWorkspacePath(this.roots, params['path'], { allowMissing: true });
    if (!resolved.ok) return fail(resolved.error.code, resolved.error.message);
    const check = this.verifier.verifyAndConsume(
      {
        sessionId,
        effectKind: 'FsWrite',
        op: 'write',
        resource: resolved.path,
        write: true,
        ...(policyDigest !== undefined ? { policyDigest } : {}),
      },
      params['token'],
    );
    if (!check.ok) return fail(check.code, check.message);
    const content = params['content'];
    const size = Buffer.byteLength(content, 'utf8');
    const contentHash = sha256Text(content);
    const previewLines = content.length > 400 ? `${content.slice(0, 400)}…` : content;
    const diff = `--- /dev/null\n+++ ${resolved.path}\n@@ -0,0 +1,${content.length === 0 ? 0 : content.split('\n').length} @@\n${previewLines
      .split('\n')
      .map((line) => `+${line}`)
      .join('\n')}`;
    const preview: EhabiSimulationPreview = {
      summary: `would write ${size} bytes to ${resolved.path} (sha256 ${contentHash})`,
      target: resolved.path,
      diff,
      pathConclusion: 'within-workspace',
      policyDecision,
    };
    return { ok: true, path: resolved.path, size, contentHash, simulated: true, preview };
  }

  /** DryRun FsWrite(edit): validate + read for preview only, never touch disk. */
  async simulateEdit(
    params: unknown,
    sessionId: string,
    policyDecision: 'would_allow' | 'would_ask' | 'would_deny',
    policyDigest?: string,
  ): Promise<EditResult> {
    if (
      !isRecord(params) ||
      typeof params['path'] !== 'string' ||
      typeof params['oldString'] !== 'string' ||
      typeof params['newString'] !== 'string'
    ) {
      return fail('INVALID_ARGS', 'edit requires string path, oldString and newString');
    }
    const oldString = params['oldString'];
    const newString = params['newString'];
    if (oldString.length === 0) return fail('INVALID_ARGS', 'oldString must not be empty');
    const replaceAll = params['replaceAll'] === true;
    if (params['replaceAll'] !== undefined && typeof params['replaceAll'] !== 'boolean') {
      return fail('INVALID_ARGS', 'replaceAll must be boolean');
    }
    const resolved = await resolveWorkspacePath(this.roots, params['path'], { allowMissing: false });
    if (!resolved.ok) return fail(resolved.error.code, resolved.error.message);
    const check = this.verifier.verifyAndConsume(
      {
        sessionId,
        effectKind: 'FsWrite',
        op: 'edit',
        resource: resolved.path,
        write: true,
        ...(policyDigest !== undefined ? { policyDigest } : {}),
      },
      params['token'],
    );
    if (!check.ok) return fail(check.code, check.message);
    let current: string;
    try {
      const info = await stat(resolved.path);
      if (!info.isFile()) return fail('NOT_A_FILE', 'target is not a regular file');
      if (info.size > MAX_EDIT_BYTES) return fail('TOO_LARGE', `file exceeds ${MAX_EDIT_BYTES} bytes`);
      current = await readFile(resolved.path, 'utf8');
    } catch (error) {
      const code = (error as NodeJS.ErrnoException).code;
      if (code === 'ENOENT') return fail('NOT_FOUND', 'file not found in workspace');
      return fail('IO_ERROR', (error as Error).message);
    }
    const occurrences = countOccurrences(current, oldString);
    if (occurrences === 0) return fail('NOT_FOUND', 'oldString does not occur in the file');
    if (occurrences > 1 && !replaceAll) {
      return fail('NOT_UNIQUE_MATCH', `oldString occurs ${occurrences} times; pass replaceAll or a unique match`);
    }
    const next = replaceAll
      ? current.split(oldString).join(newString)
      : current.slice(0, current.indexOf(oldString)) +
        newString +
        current.slice(current.indexOf(oldString) + oldString.length);
    const size = Buffer.byteLength(next, 'utf8');
    const contentHash = sha256Text(next);
    const replacements = replaceAll ? occurrences : 1;
    const preview: EhabiSimulationPreview = {
      summary: `would edit ${resolved.path} (${replacements} replacement(s), sha256 ${contentHash})`,
      target: resolved.path,
      diff: `--- ${resolved.path}\n+++ ${resolved.path}\n-${oldString.slice(0, 200)}\n+${newString.slice(0, 200)}`,
      pathConclusion: 'within-workspace',
      policyDecision,
    };
    return { ok: true, path: resolved.path, size, contentHash, replacements, simulated: true, preview };
  }

  /** DryRun ShellExec: validate + capability check, return rendered command preview, never spawn. */
  async simulateShell(
    params: unknown,
    sessionId: string,
    policyDecision: 'would_allow' | 'would_ask' | 'would_deny',
    policyDigest?: string,
  ): Promise<ShellResult> {
    const invalid = (message: string): ShellResult => ({
      ok: false,
      exitCode: -1,
      timedOut: false,
      stdout: '',
      stderr: '',
      truncated: false,
      error: { code: 'INVALID_ARGS', message },
    });
    if (!isRecord(params) || typeof params['command'] !== 'string' || params['command'].trim().length === 0) {
      return invalid('shell requires a non-empty string command');
    }
    const command = params['command'];
    const workdirParam = params['workdir'] === undefined ? '.' : params['workdir'];
    if (typeof workdirParam !== 'string' || workdirParam.length === 0) {
      return invalid('workdir must be a non-empty string');
    }
    if (params['timeoutMs'] !== undefined) {
      if (typeof params['timeoutMs'] !== 'number' || !Number.isFinite(params['timeoutMs']) || params['timeoutMs'] <= 0) {
        return invalid('timeoutMs must be a positive number');
      }
    }
    const workdir = await resolveWorkspacePath(this.roots, workdirParam, { allowMissing: false });
    if (!workdir.ok) {
      return { ok: false, exitCode: -1, timedOut: false, stdout: '', stderr: '', truncated: false, error: workdir.error };
    }
    try {
      const info = await stat(workdir.path);
      if (!info.isDirectory()) {
        return {
          ok: false,
          exitCode: -1,
          timedOut: false,
          stdout: '',
          stderr: '',
          truncated: false,
          error: { code: 'NOT_A_DIRECTORY', message: 'workdir is not a directory' },
        };
      }
    } catch {
      return {
        ok: false,
        exitCode: -1,
        timedOut: false,
        stdout: '',
        stderr: '',
        truncated: false,
        error: { code: 'NOT_FOUND', message: 'workdir not found' },
      };
    }
    const check = this.verifier.verifyAndConsume(
      {
        sessionId,
        effectKind: 'ShellExec',
        op: 'exec',
        resource: command,
        write: true,
        ...(policyDigest !== undefined ? { policyDigest } : {}),
      },
      params['token'],
    );
    if (!check.ok) {
      return {
        ok: false,
        exitCode: -1,
        timedOut: false,
        stdout: '',
        stderr: '',
        truncated: false,
        error: { code: check.code, message: check.message },
      };
    }
    const summary = `[dry-run] would run: ${command} (cwd ${workdir.path}; policy ${policyDecision}; no command executed)`;
    const preview: EhabiSimulationPreview = {
      summary,
      target: workdir.path,
      argv: ['/bin/sh', '-c', command],
      pathConclusion: 'within-workspace',
      policyDecision,
    };
    return {
      ok: true,
      exitCode: 0,
      timedOut: false,
      stdout: summary,
      stderr: '',
      truncated: false,
      durationMs: 0,
      simulated: true,
      preview,
    };
  }

  async write(params: unknown, sessionId: string, policyDigest?: string): Promise<WriteResult> {
    if (!isRecord(params) || typeof params['path'] !== 'string' || typeof params['content'] !== 'string') {
      return fail('INVALID_ARGS', 'write requires string path and content');
    }
    const resolved = await resolveWorkspacePath(this.roots, params['path'], { allowMissing: true });
    if (!resolved.ok) return fail(resolved.error.code, resolved.error.message);
    const check = this.verifier.verifyAndConsume(
      {
        sessionId,
        effectKind: 'FsWrite',
        op: 'write',
        resource: resolved.path,
        write: true,
        ...(policyDigest !== undefined ? { policyDigest } : {}),
      },
      params['token'],
    );
    if (!check.ok) return fail(check.code, check.message);
    const content = params['content'];
    try {
      await atomicWriteText(resolved.path, content);
    } catch (error) {
      return fail('IO_ERROR', (error as Error).message);
    }
    return {
      ok: true,
      path: resolved.path,
      size: Buffer.byteLength(content, 'utf8'),
      contentHash: sha256Text(content),
    };
  }

  async edit(params: unknown, sessionId: string, policyDigest?: string): Promise<EditResult> {
    if (
      !isRecord(params) ||
      typeof params['path'] !== 'string' ||
      typeof params['oldString'] !== 'string' ||
      typeof params['newString'] !== 'string'
    ) {
      return fail('INVALID_ARGS', 'edit requires string path, oldString and newString');
    }
    const oldString = params['oldString'];
    const newString = params['newString'];
    if (oldString.length === 0) return fail('INVALID_ARGS', 'oldString must not be empty');
    const replaceAll = params['replaceAll'] === true;
    if (params['replaceAll'] !== undefined && typeof params['replaceAll'] !== 'boolean') {
      return fail('INVALID_ARGS', 'replaceAll must be boolean');
    }
    const resolved = await resolveWorkspacePath(this.roots, params['path'], { allowMissing: false });
    if (!resolved.ok) return fail(resolved.error.code, resolved.error.message);
    const check = this.verifier.verifyAndConsume(
      {
        sessionId,
        effectKind: 'FsWrite',
        op: 'edit',
        resource: resolved.path,
        write: true,
        ...(policyDigest !== undefined ? { policyDigest } : {}),
      },
      params['token'],
    );
    if (!check.ok) return fail(check.code, check.message);
    let current: string;
    try {
      const info = await stat(resolved.path);
      if (!info.isFile()) return fail('NOT_A_FILE', 'target is not a regular file');
      if (info.size > MAX_EDIT_BYTES) return fail('TOO_LARGE', `file exceeds ${MAX_EDIT_BYTES} bytes`);
      current = await readFile(resolved.path, 'utf8');
    } catch (error) {
      const code = (error as NodeJS.ErrnoException).code;
      if (code === 'ENOENT') return fail('NOT_FOUND', 'file not found in workspace');
      return fail('IO_ERROR', (error as Error).message);
    }
    const occurrences = countOccurrences(current, oldString);
    if (occurrences === 0) return fail('NOT_FOUND', 'oldString does not occur in the file');
    if (occurrences > 1 && !replaceAll) {
      return fail('NOT_UNIQUE_MATCH', `oldString occurs ${occurrences} times; pass replaceAll or a unique match`);
    }
    const next = replaceAll
      ? current.split(oldString).join(newString)
      : current.slice(0, current.indexOf(oldString)) +
        newString +
        current.slice(current.indexOf(oldString) + oldString.length);
    try {
      await atomicWriteText(resolved.path, next);
    } catch (error) {
      return fail('IO_ERROR', (error as Error).message);
    }
    return {
      ok: true,
      path: resolved.path,
      size: Buffer.byteLength(next, 'utf8'),
      contentHash: sha256Text(next),
      replacements: replaceAll ? occurrences : 1,
    };
  }

  /**
   * Start a detached background shell (or PTY-backed shell when `pty: true`)
   * after the same validation, workspace confinement, sandbox and token checks
   * as foreground shell. The caller (JobManager) owns event/table/blob lifecycle.
   */
  async startBackgroundShell(
    params: unknown,
    sessionId: string,
    policyDigest?: string,
  ): Promise<BackgroundShellSpawn | BackgroundShellFailure> {
    const fail = (code: string, message: string): BackgroundShellFailure => ({
      ok: false,
      error: { code, message },
    });
    if (!isRecord(params) || typeof params['command'] !== 'string' || params['command'].trim().length === 0) {
      return fail('INVALID_ARGS', 'shell requires a non-empty string command');
    }
    if (params['background'] !== undefined && typeof params['background'] !== 'boolean') {
      return fail('INVALID_ARGS', 'background must be boolean');
    }
    if (params['pty'] !== undefined && typeof params['pty'] !== 'boolean') {
      return fail('INVALID_ARGS', 'pty must be boolean');
    }
    const command = params['command'];
    const pty = params['pty'] === true;
    const workdirParam = params['workdir'] === undefined ? '.' : params['workdir'];
    if (typeof workdirParam !== 'string' || workdirParam.length === 0) {
      return fail('INVALID_ARGS', 'workdir must be a non-empty string');
    }
    let timeoutMs = this.shellTimeoutMs;
    if (params['timeoutMs'] !== undefined) {
      if (
        typeof params['timeoutMs'] !== 'number' ||
        !Number.isFinite(params['timeoutMs']) ||
        params['timeoutMs'] <= 0
      ) {
        return fail('INVALID_ARGS', 'timeoutMs must be a positive number');
      }
      timeoutMs = Math.min(Math.floor(params['timeoutMs']), this.shellTimeoutMs);
    }
    const workdir = await resolveWorkspacePath(this.roots, workdirParam, { allowMissing: false });
    if (!workdir.ok) return { ok: false, error: workdir.error };
    try {
      const info = await stat(workdir.path);
      if (!info.isDirectory()) return fail('NOT_A_DIRECTORY', 'workdir is not a directory');
    } catch {
      return fail('NOT_FOUND', 'workdir not found');
    }
    const check = this.verifier.verifyAndConsume(
      {
        sessionId,
        effectKind: 'ShellExec',
        op: 'exec',
        resource: command,
        write: true,
        ...(policyDigest !== undefined ? { policyDigest } : {}),
      },
      params['token'],
    );
    if (!check.ok) return fail(check.code, check.message);
    const sandbox = this.buildSandbox(command, workdir.path, pty);
    if (!sandbox.ok) return { ok: false, error: sandbox.error };
    const home = this.ensureShellHome();
    const env: NodeJS.ProcessEnv = {
      PATH: process.env.PATH ?? '/usr/bin:/bin',
      LANG: 'C.UTF-8',
      TERM: pty ? 'xterm-256color' : 'dumb',
      HOME: home,
      TMPDIR: home,
    };
    let child: ChildProcess;
    try {
      child = spawn(sandbox.command, sandbox.args, {
        cwd: workdir.path,
        env,
        stdio: [pty ? 'pipe' : 'ignore', 'pipe', 'pipe'],
        detached: this.platform !== 'win32',
      });
    } catch (error) {
      return fail('SPAWN_FAILED', (error as Error).message);
    }
    if (child.pid === undefined) {
      try {
        child.kill('SIGKILL');
      } catch {
        // ignore
      }
      return fail('SPAWN_FAILED', 'background process did not receive a pid');
    }
    return {
      ok: true,
      child,
      pid: child.pid,
      pgid: child.pid,
      command,
      workdir: workdir.path,
      pty,
      timeoutMs,
    };
  }

  async shell(params: unknown, sessionId: string, policyDigest?: string): Promise<ShellResult> {
    const invalid = (message: string): ShellResult => ({
      ok: false,
      exitCode: -1,
      timedOut: false,
      stdout: '',
      stderr: '',
      truncated: false,
      error: { code: 'INVALID_ARGS', message },
    });
    if (!isRecord(params) || typeof params['command'] !== 'string' || params['command'].trim().length === 0) {
      return invalid('shell requires a non-empty string command');
    }
    const command = params['command'];
    const workdirParam = params['workdir'] === undefined ? '.' : params['workdir'];
    if (typeof workdirParam !== 'string' || workdirParam.length === 0) {
      return invalid('workdir must be a non-empty string');
    }
    let timeoutMs = this.shellTimeoutMs;
    if (params['timeoutMs'] !== undefined) {
      if (
        typeof params['timeoutMs'] !== 'number' ||
        !Number.isFinite(params['timeoutMs']) ||
        params['timeoutMs'] <= 0
      ) {
        return invalid('timeoutMs must be a positive number');
      }
      timeoutMs = Math.min(Math.floor(params['timeoutMs']), this.shellTimeoutMs);
    }
    const workdir = await resolveWorkspacePath(this.roots, workdirParam, { allowMissing: false });
    if (!workdir.ok) {
      return { ok: false, exitCode: -1, timedOut: false, stdout: '', stderr: '', truncated: false, error: workdir.error };
    }
    try {
      const info = await stat(workdir.path);
      if (!info.isDirectory()) {
        return {
          ok: false,
          exitCode: -1,
          timedOut: false,
          stdout: '',
          stderr: '',
          truncated: false,
          error: { code: 'NOT_A_DIRECTORY', message: 'workdir is not a directory' },
        };
      }
    } catch {
      return {
        ok: false,
        exitCode: -1,
        timedOut: false,
        stdout: '',
        stderr: '',
        truncated: false,
        error: { code: 'NOT_FOUND', message: 'workdir not found' },
      };
    }
    const check = this.verifier.verifyAndConsume(
      {
        sessionId,
        effectKind: 'ShellExec',
        op: 'exec',
        resource: command,
        write: true,
        ...(policyDigest !== undefined ? { policyDigest } : {}),
      },
      params['token'],
    );
    if (!check.ok) {
      return {
        ok: false,
        exitCode: -1,
        timedOut: false,
        stdout: '',
        stderr: '',
        truncated: false,
        error: { code: check.code, message: check.message },
      };
    }

    const sandbox = this.buildSandbox(command, workdir.path);
    if (!sandbox.ok) {
      return {
        ok: false,
        exitCode: -1,
        timedOut: false,
        stdout: '',
        stderr: '',
        truncated: false,
        error: sandbox.error,
      };
    }
    const home = this.ensureShellHome();
    const env: NodeJS.ProcessEnv = {
      PATH: process.env.PATH ?? '/usr/bin:/bin',
      LANG: 'C.UTF-8',
      TERM: 'dumb',
      HOME: home,
      TMPDIR: home,
    };
    const startedAt = Date.now();
    return await new Promise<ShellResult>((resolve) => {
      let settled = false;
      let timedOut = false;
      let truncated = false;
      const stdoutChunks: Buffer[] = [];
      const stderrChunks: Buffer[] = [];
      let stdoutBytes = 0;
      let stderrBytes = 0;
      const finish = (result: ShellResult): void => {
        if (settled) return;
        settled = true;
        clearTimeout(timer);
        resolve(result);
      };
      let child: ReturnType<typeof spawn>;
      try {
        child = spawn(sandbox.command, sandbox.args, {
          cwd: workdir.path,
          env,
          stdio: ['ignore', 'pipe', 'pipe'],
          detached: this.platform !== 'win32',
        });
      } catch (error) {
        finish({
          ok: false,
          exitCode: -1,
          timedOut: false,
          stdout: '',
          stderr: '',
          truncated: false,
          error: { code: 'SPAWN_FAILED', message: (error as Error).message },
        });
        return;
      }
      const timer = setTimeout(() => {
        timedOut = true;
        try {
          if (child.pid !== undefined && this.platform !== 'win32') process.kill(-child.pid, 'SIGKILL');
          else child.kill('SIGKILL');
        } catch {
          try {
            child.kill('SIGKILL');
          } catch {
            // process already gone
          }
        }
      }, timeoutMs);
      child.stdout?.on('data', (chunk: Buffer) => {
        const remaining = this.maxOutputBytes - stdoutBytes;
        if (remaining <= 0) {
          truncated = true;
          return;
        }
        const part = chunk.length > remaining ? chunk.subarray(0, remaining) : chunk;
        stdoutChunks.push(part);
        stdoutBytes += part.length;
        if (part.length < chunk.length) truncated = true;
      });
      child.stderr?.on('data', (chunk: Buffer) => {
        const remaining = this.maxOutputBytes - stderrBytes;
        if (remaining <= 0) {
          truncated = true;
          return;
        }
        const part = chunk.length > remaining ? chunk.subarray(0, remaining) : chunk;
        stderrChunks.push(part);
        stderrBytes += part.length;
        if (part.length < chunk.length) truncated = true;
      });
      child.once('error', (error) => {
        finish({
          ok: false,
          exitCode: -1,
          timedOut: false,
          stdout: '',
          stderr: '',
          truncated: false,
          error: { code: 'SPAWN_FAILED', message: error.message },
        });
      });
      child.once('close', (code) => {
        finish({
          ok: true,
          exitCode: typeof code === 'number' ? code : -1,
          timedOut,
          stdout: Buffer.concat(stdoutChunks).toString('utf8'),
          stderr: Buffer.concat(stderrChunks).toString('utf8'),
          truncated,
          durationMs: Date.now() - startedAt,
        });
      });
    });
  }

  cleanup(): void {
    if (this.shellHome !== undefined) {
      try {
        rmSync(this.shellHome, { recursive: true, force: true });
      } catch {
        // best effort cleanup
      }
      this.shellHome = undefined;
    }
  }

  private ensureShellHome(): string {
    if (this.shellHome === undefined) {
      this.shellHome = mkdtempSync(join(tmpdir(), 'ruyi-shell-home-'));
    }
    return this.shellHome;
  }

  private buildSandbox(
    command: string,
    workdir: string,
    pty = false,
  ): { ok: true; command: string; args: string[] } | { ok: false; error: WorkspaceOpError } {
    const home = this.ensureShellHome();
    if (this.platform === 'darwin') {
      if (!existsSync(this.sandboxExecPath)) {
        return { ok: false, error: { code: 'SANDBOX_UNAVAILABLE', message: 'sandbox-exec is not available' } };
      }
      const writable = new Set<string>(this.roots);
      writable.add(home);
      const allowWrites = [...writable].map((root) => `(allow file-write* (subpath "${sandboxEscape(root)}"))`).join('');
      const realHome = process.env['HOME'] ?? '';
      const sensitivePaths = [
        ...(realHome.length > 0
          ? [
              join(realHome, '.ssh'),
              join(realHome, '.aws'),
              join(realHome, '.gnupg'),
              join(realHome, '.kube'),
              join(realHome, '.config', 'gcloud'),
            ]
          : []),
      ];
      const denyReads = [
        ...sensitivePaths.map((p) => `(subpath "${sandboxEscape(p)}")`),
        '(literal "/etc/shadow")',
      ].join(' ');
      const deviceWrites = pty
        ? '(allow file-write* (literal "/dev/null") (literal "/dev/ptmx") (regex #"^/dev/ttys[0-9]+$"))'
        : '';
      const profile = `(version 1)(allow default)(deny network-outbound)(deny file-read* ${denyReads})(deny file-write*)${allowWrites}${deviceWrites}`;
      if (pty) {
        if (existsSync('/usr/bin/python3')) {
          return {
            ok: true,
            command: this.sandboxExecPath,
            args: ['-p', profile, '/usr/bin/python3', '-c', PTY_BRIDGE_SCRIPT, command],
          };
        }
        return {
          ok: true,
          command: this.sandboxExecPath,
          args: ['-p', profile, '/usr/bin/script', '-q', '/dev/null', '/bin/sh', '-c', command],
        };
      }
      return { ok: true, command: this.sandboxExecPath, args: ['-p', profile, '/bin/sh', '-c', command] };
    }
    if (this.platform === 'linux') {
      if (!existsSync(this.bwrapPath)) {
        return {
          ok: false,
          error: { code: 'SANDBOX_UNAVAILABLE', message: 'bubblewrap (bwrap) is required for shell sandboxing' },
        };
      }
      const args: string[] = ['--ro-bind', '/', '/'];
      for (const root of this.roots) args.push('--bind', root, root);
      args.push('--bind', home, home, '--dev-bind', '/dev', '/dev', '--unshare-net', '--chdir', workdir);
      if (pty) {
        if (existsSync('/usr/bin/python3')) {
          args.push('/usr/bin/python3', '-c', PTY_BRIDGE_SCRIPT, command);
        } else {
          args.push('/usr/bin/script', '-q', '-c', command, '/dev/null');
        }
      } else {
        args.push('/bin/sh', '-c', command);
      }
      return { ok: true, command: this.bwrapPath, args };
    }
    return { ok: false, error: { code: 'SANDBOX_UNAVAILABLE', message: `no shell sandbox for platform ${this.platform}` } };
  }

}
