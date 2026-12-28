import { spawn } from 'node:child_process';
import { existsSync, readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

export interface PackageInfo {
  name: string;
  version: string;
}

export type InstallMethod = 'npm' | 'pnpm' | 'bun' | 'source';

export interface UpdateArgs {
  tag: string;
  check: boolean;
  json: boolean;
}

export interface UpdateDeps {
  fetchImpl?: typeof fetch;
  stdout?: (s: string) => void;
  stderr?: (s: string) => void;
  packageInfo?: PackageInfo;
  installMethod?: InstallMethod;
  runInstall?: (command: string, args: string[]) => Promise<number>;
}

export function getPackageInfo(): PackageInfo {
  const here = dirname(fileURLToPath(import.meta.url));
  for (const rel of ['../../package.json', '../../../package.json']) {
    const candidate = join(here, rel);
    try {
      if (existsSync(candidate)) {
        const pkg = JSON.parse(readFileSync(candidate, 'utf8')) as { name?: unknown; version?: unknown };
        const name = typeof pkg.name === 'string' && pkg.name.length > 0 ? pkg.name : '@ruyido/ruyi';
        const version = typeof pkg.version === 'string' && pkg.version.length > 0 ? pkg.version : '0.0.0';
        return { name, version };
      }
    } catch {
      // try next candidate
    }
  }
  return { name: '@ruyido/ruyi', version: '0.0.0' };
}

export function getPackageVersion(): string {
  return getPackageInfo().version;
}

export function compareSemver(a: string, b: string): number {
  const parse = (raw: string): { core: [number, number, number]; pre: string[] } | undefined => {
    const match = /^v?(\d+)\.(\d+)\.(\d+)(?:-([0-9A-Za-z.-]+))?(?:\+.*)?$/.exec(raw.trim());
    if (!match) return undefined;
    return {
      core: [Number(match[1]), Number(match[2]), Number(match[3])],
      pre: match[4] ? match[4].split('.') : [],
    };
  };
  const pa = parse(a);
  const pb = parse(b);
  if (!pa || !pb) return a === b ? 0 : -1;
  for (let i = 0; i < 3; i += 1) {
    if (pa.core[i]! !== pb.core[i]!) return pa.core[i]! < pb.core[i]! ? -1 : 1;
  }
  if (pa.pre.length === 0 && pb.pre.length === 0) return 0;
  if (pa.pre.length === 0) return 1;
  if (pb.pre.length === 0) return -1;
  const len = Math.max(pa.pre.length, pb.pre.length);
  for (let i = 0; i < len; i += 1) {
    const xa = pa.pre[i];
    const xb = pb.pre[i];
    if (xa === undefined) return -1;
    if (xb === undefined) return 1;
    if (xa === xb) continue;
    const na = /^\d+$/.test(xa) ? Number(xa) : undefined;
    const nb = /^\d+$/.test(xb) ? Number(xb) : undefined;
    if (na !== undefined && nb !== undefined) return na < nb ? -1 : 1;
    if (na !== undefined) return -1;
    if (nb !== undefined) return 1;
    return xa < xb ? -1 : 1;
  }
  return 0;
}

export function detectInstallMethod(entryPath: string = fileURLToPath(import.meta.url)): InstallMethod {
  const normalized = entryPath.replace(/\\/g, '/');
  if (!normalized.includes('/node_modules/')) {
    const here = dirname(entryPath);
    for (const rel of ['../..', '../../..']) {
      if (existsSync(join(here, rel, '.git'))) return 'source';
    }
  }
  if (normalized.includes('/.pnpm/') || normalized.includes('/pnpm/global/')) return 'pnpm';
  if (normalized.includes('/.bun/install/global/')) return 'bun';
  return 'npm';
}

export function buildUpdateCommand(
  method: InstallMethod,
  packageName: string,
  targetVersion: string,
): { command: string; args: string[] } {
  const spec = `${packageName}@${targetVersion}`;
  if (method === 'pnpm') return { command: 'pnpm', args: ['add', '-g', spec] };
  if (method === 'bun') return { command: 'bun', args: ['add', '-g', spec] };
  if (method === 'source') return { command: 'git', args: ['pull'] };
  return { command: 'npm', args: ['install', '-g', spec] };
}

export async function runUpdate(args: UpdateArgs, deps: UpdateDeps = {}): Promise<number> {
  const fetchImpl = deps.fetchImpl ?? fetch;
  const stdout = deps.stdout ?? ((s: string) => process.stdout.write(s));
  const stderr = deps.stderr ?? ((s: string) => process.stderr.write(s));
  const pkg = deps.packageInfo ?? getPackageInfo();
  const method = deps.installMethod ?? detectInstallMethod();
  const registryUrl = `https://registry.npmjs.org/${encodeURIComponent(pkg.name)}/${encodeURIComponent(args.tag)}`;

  const res = await fetchImpl(registryUrl, { signal: AbortSignal.timeout(10_000) });
  if (!res.ok) {
    throw new Error(`failed to query npm registry (${res.status}) for ${pkg.name}@${args.tag}`);
  }
  const meta = (await res.json()) as { version?: unknown };
  if (typeof meta.version !== 'string' || meta.version.length === 0) {
    throw new Error(`npm registry returned no version for ${pkg.name}@${args.tag}`);
  }
  const targetVersion = meta.version;
  const cmp = compareSemver(pkg.version, targetVersion);
  const updateAvailable = args.tag === 'latest' ? cmp < 0 : cmp !== 0;
  const cmd = buildUpdateCommand(method, pkg.name, targetVersion);
  const cmdText = `${cmd.command} ${cmd.args.join(' ')}`;

  const emit = (payload: Record<string, unknown>, text: string): void => {
    if (args.json) {
      stdout(`${JSON.stringify(payload, null, 2)}\n`);
    } else {
      stdout(`${text}\n`);
    }
  };

  if (!updateAvailable) {
    emit(
      { packageName: pkg.name, currentVersion: pkg.version, targetVersion, updateAvailable: false, method, updated: false },
      `[ruyi] ${pkg.name} is already up to date (${pkg.version}).`,
    );
    return 0;
  }

  if (args.check) {
    const hint = method === 'source' ? 'git pull && pnpm install --frozen-lockfile && pnpm build' : cmdText;
    emit(
      { packageName: pkg.name, currentVersion: pkg.version, targetVersion, updateAvailable: true, method, command: hint, updated: false },
      `[ruyi] update available: ${pkg.version} -> ${targetVersion}\nRun: ${hint}`,
    );
    return 0;
  }

  if (method === 'source') {
    stderr(
      `[ruyi] running from a source checkout (${pkg.version} -> ${targetVersion} available).\n` +
        'Update manually with: git pull && pnpm install --frozen-lockfile && pnpm build\n',
    );
    return 1;
  }

  const runInstall =
    deps.runInstall ??
    ((command: string, cmdArgs: string[]) =>
      new Promise<number>((resolve, reject) => {
        const child = spawn(command, cmdArgs, { stdio: 'inherit', env: process.env });
        child.once('error', (error) => reject(error));
        child.once('exit', (code, signal) => resolve(typeof code === 'number' ? code : signal ? 128 : 1));
      }));

  if (!args.json) {
    stdout(`[ruyi] updating ${pkg.name}: ${pkg.version} -> ${targetVersion} (${cmdText})\n`);
  }
  const code = await runInstall(cmd.command, cmd.args);
  if (code !== 0) {
    stderr(`[ruyi] update failed with exit code ${code}\n`);
    return code;
  }
  emit(
    { packageName: pkg.name, currentVersion: pkg.version, targetVersion, updateAvailable: true, method, command: cmdText, updated: true },
    `[ruyi] updated ${pkg.name} to ${targetVersion}.`,
  );
  return 0;
}
