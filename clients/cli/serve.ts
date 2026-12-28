import { accessSync, constants, existsSync, mkdirSync } from 'node:fs';
import { homedir } from 'node:os';
import { delimiter, dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { EventStore } from '../../host/src/session/event-store.ts';
import { HostHttpServer } from '../../host/src/server/http-api.ts';
import { SessionManager } from '../../host/src/session/session-manager.ts';
import { ProviderRegistry } from '../../host/src/provider/registry.ts';
import { defaultAuthFilePath } from './auth.ts';

function isExecutable(filePath: string): boolean {
  try {
    accessSync(filePath, constants.X_OK);
    return true;
  } catch {
    return false;
  }
}

export function resolveKernelBinary(explicit?: string, env: NodeJS.ProcessEnv = process.env): string | undefined {
  if (explicit && isExecutable(explicit)) return explicit;
  const envBin = env['BLOOD_KERNEL_BIN'] ?? env['RUYI_KERNEL_BIN'];
  if (envBin && isExecutable(envBin)) return envBin;

  const here = dirname(fileURLToPath(import.meta.url));
  const candidates = [
    join(here, 'ruyi_kernel'),
    join(here, '../../.probe-out/ruyi_kernel'),
    join(here, '../../../.probe-out/ruyi_kernel'),
  ];
  for (const candidate of candidates) {
    if (isExecutable(candidate)) return candidate;
  }
  const pathEnv = env['PATH'] ?? '';
  for (const dir of pathEnv.split(delimiter)) {
    if (!dir) continue;
    const candidate = join(dir, 'ruyi_kernel');
    if (isExecutable(candidate)) return candidate;
  }
  return undefined;
}

export interface ServeCommandOptions {
  host: string;
  port: number;
  dbPath?: string;
  workspaceRoot?: string;
  token?: string;
  model?: string;
  kernelBin?: string;
  env?: NodeJS.ProcessEnv;
  stdout?: (s: string) => void;
  stderr?: (s: string) => void;
}

export interface StartedHostHandle {
  url: string;
  host: string;
  port: number;
  dbPath: string;
  workspaceRoot: string;
  defaultModel: string;
  kernelBinary?: string;
  close(): Promise<void>;
}

export async function startLocalHost(options: ServeCommandOptions): Promise<StartedHostHandle> {
  const env = options.env ?? process.env;
  const workspaceRoot = resolve(options.workspaceRoot ?? process.cwd());
  const dbPath =
    options.dbPath === ':memory:'
      ? ':memory:'
      : resolve(options.dbPath ?? join(homedir(), '.local', 'share', 'ruyi', 'sessions.db'));
  if (dbPath !== ':memory:' && !existsSync(dirname(dbPath))) {
    mkdirSync(dirname(dbPath), { recursive: true });
  }

  const providerRegistry = new ProviderRegistry({
    env,
    authFilePath: defaultAuthFilePath(env),
    ...(options.model !== undefined ? { defaultModel: options.model } : {}),
  });
  const store = new EventStore(dbPath);
  const kernelBinary = resolveKernelBinary(options.kernelBin, env);
  const createRoutingAdapter = (sessionId: string) => ({
    async *stream(call: Parameters<ReturnType<ProviderRegistry['createRoutingAdapter']>['stream']>[0]) {
      let activeRoute = providerRegistry.getDefaultModel();
      const events = store.readAll(sessionId as never);
      for (let i = events.length - 1; i >= 0; i -= 1) {
        const ev = events[i]!;
        if (ev.type === 'policy/set') {
          const data = ev.data as { key?: unknown; value?: unknown };
          if (data.key === 'route' && typeof data.value === 'string' && data.value.trim().length > 0) {
            activeRoute = data.value.trim();
            break;
          }
        }
      }
      const adapter = providerRegistry.createAdapter(activeRoute);
      yield* adapter.stream({
        ...call,
        config: { ...call.config, model: activeRoute },
      });
    },
  });
  const sessionManager =
    kernelBinary !== undefined
      ? new SessionManager({
          store,
          kernelBinaryPath: kernelBinary,
          model: providerRegistry.getDefaultModel(),
          createChatAdapter: (sessionId) => createRoutingAdapter(sessionId),
        })
      : undefined;

  const http = new HostHttpServer({
    store,
    defaultWorkspaceRoots: [workspaceRoot],
    providerRegistry,
    ...(sessionManager !== undefined ? { sessionManager } : {}),
    ...(options.token !== undefined && options.token.length > 0 ? { clientToken: options.token } : {}),
  });
  const started = await http.start(options.port, options.host);
  return {
    url: started.url,
    host: options.host,
    port: started.port,
    dbPath,
    workspaceRoot,
    defaultModel: providerRegistry.getDefaultModel(),
    ...(kernelBinary !== undefined ? { kernelBinary } : {}),
    async close(): Promise<void> {
      await http.close();
      await sessionManager?.closeAll();
      store.close();
    },
  };
}

export async function runServeCommand(options: ServeCommandOptions): Promise<number> {
  const stdout = options.stdout ?? ((s: string) => process.stdout.write(s));
  const stderr = options.stderr ?? ((s: string) => process.stderr.write(s));
  const handle = await startLocalHost(options);
  stdout(
    `[ruyi serve] listening at ${handle.url}\n` +
      `  workspace: ${handle.workspaceRoot}\n` +
      `  database:  ${handle.dbPath}\n` +
      `  model:     ${handle.defaultModel}\n` +
      `  kernel:    ${handle.kernelBinary ?? 'none (HTTP/event-store mode; build kernel via pnpm kernel:build)'}\n` +
      `  auth:      ${options.token ? 'Bearer token enabled' : 'none (localhost only)'}\n`,
  );
  if (!handle.kernelBinary) {
    stderr('[ruyi serve] warning: ruyi_kernel not found; sessions can be inspected/managed, but live turns require ruyi_kernel.\n');
  }
  await new Promise<void>((resolveDone) => {
    const shutdown = () => {
      process.removeListener('SIGINT', shutdown);
      process.removeListener('SIGTERM', shutdown);
      void handle.close().finally(resolveDone);
    };
    process.on('SIGINT', shutdown);
    process.on('SIGTERM', shutdown);
  });
  return 0;
}
