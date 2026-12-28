#!/usr/bin/env node
import { spawnSync } from 'node:child_process';
import { accessSync, constants } from 'node:fs';
import { delimiter, dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

function isExecutable(filePath: string): boolean {
  try {
    accessSync(filePath, constants.X_OK);
    return true;
  } catch {
    return false;
  }
}

export function resolveRuyiBinary(env: NodeJS.ProcessEnv = process.env): string | undefined {
  const explicit = env['RUYI_BIN'] ?? env['RUYI_TUI_BIN'];
  if (explicit && isExecutable(explicit)) return explicit;

  const here = dirname(fileURLToPath(import.meta.url));
  const candidates = [
    join(here, 'ruyi'),
    join(here, '../../bin/ruyi'),
    join(here, '../../../bin/ruyi'),
    join(here, '../../.probe-out/ruyi'),
    join(here, '../../../.probe-out/ruyi'),
  ];
  for (const candidate of candidates) {
    if (isExecutable(candidate)) return candidate;
  }

  const pathEnv = env['PATH'] ?? '';
  for (const dir of pathEnv.split(delimiter)) {
    if (!dir) continue;
    const candidate = join(dir, 'ruyi');
    if (candidate === fileURLToPath(import.meta.url)) continue;
    if (isExecutable(candidate)) return candidate;
  }
  return undefined;
}

export function main(argv: string[] = process.argv.slice(2), env: NodeJS.ProcessEnv = process.env): number {
  const binary = resolveRuyiBinary(env);
  if (!binary) {
    process.stderr.write(
      [
        'ruyi: native Go binary not found.',
        'Install a release tarball from https://github.com/ruyi-do/ruyi/releases',
        'or build locally: (cd clients/tui && CGO_ENABLED=0 go build -o ../../.probe-out/ruyi .)',
        'You can also set RUYI_BIN=/path/to/ruyi.',
        '',
      ].join('\n'),
    );
    return 1;
  }
  const result = spawnSync(binary, argv, { stdio: 'inherit', env });
  if (result.error) {
    process.stderr.write(`ruyi: failed to launch ${binary}: ${result.error.message}\n`);
    return 1;
  }
  return result.status ?? 1;
}

const isDirectRun =
  typeof process.argv[1] === 'string' &&
  fileURLToPath(import.meta.url) === process.argv[1];
if (isDirectRun) {
  process.exit(main());
}
