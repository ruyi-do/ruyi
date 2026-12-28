/**
 * Deterministic mechanical fallback summary (§6.3): file list + recent
 * commands + snippets of the last compacted items, used when the auxiliary
 * summarization call fails or is unavailable.
 */
export function buildMechanicalSummary(texts: string[]): string {
  const joined = texts.join('\n');
  const fileMatches = [...joined.matchAll(/(?:^|[\s"'(])((?:\/|\.\/)?[\w./@-]+\.(?:ts|tsx|js|jsx|mjs|md|txt|json|toml|py|go|rs|blood))/g)]
    .map((match) => match[1] as string)
    .filter((item) => item.length > 0);
  const files = [...new Set(fileMatches)].slice(0, 10);
  const searchable = joined.replace(/\\"/g, '"');
  const commandMatches = [...searchable.matchAll(/"command"\s*:\s*"((?:[^"\\]|\\.)*)"/g)].map((match) => {
    try {
      return JSON.parse(`"${match[1]}"`) as string;
    } catch {
      return match[1] as string;
    }
  });
  const commands = commandMatches.slice(-5);
  const recent = texts.slice(-3).map((text) => text.replace(/\s+/g, ' ').trim().slice(0, 140));
  const parts = [`[mechanical summary] compacted ${texts.length} item(s)`];
  if (files.length > 0) parts.push(`files: ${files.join(', ')}`);
  if (commands.length > 0) parts.push(`commands: ${commands.join(' | ')}`);
  if (recent.length > 0) parts.push(`recent: ${recent.join(' || ')}`);
  return parts.join('; ');
}
