export const DEFAULT_CONTEXT_WINDOW = 128_000;
export const DEFAULT_COMPACTION_THRESHOLD_RATIO = 0.75;

/** Conservative provider-neutral token estimate (§6.1): ~4 characters per token. */
export function estimateTokens(text: string): number {
  return Math.ceil(text.length / 4);
}

export function compactionThresholdTokens(
  contextWindow: number,
  ratio: number = DEFAULT_COMPACTION_THRESHOLD_RATIO,
): number {
  return Math.max(1, Math.floor(contextWindow * ratio));
}

export function pressureRatio(usedTokens: number, contextWindow: number): number {
  if (contextWindow <= 0) return 1;
  return usedTokens / contextWindow;
}

export function shouldCompact(
  usedTokens: number,
  contextWindow: number,
  ratio: number = DEFAULT_COMPACTION_THRESHOLD_RATIO,
): boolean {
  return usedTokens >= compactionThresholdTokens(contextWindow, ratio);
}

/**
 * Calibrate the chars-per-token ratio using authoritative provider `usage`
 * (§6.1). Clamped to [1.5, 8.0] with exponential smoothing so estimates stay
 * stable across varying content mixes.
 */
export function calibrateCharsPerToken(
  observedTokens: number,
  observedChars: number,
  previousRatio = 4,
): number {
  if (observedTokens <= 0 || observedChars <= 0) return previousRatio;
  const sample = Math.max(1.5, Math.min(8, observedChars / observedTokens));
  return Math.round((previousRatio * 0.7 + sample * 0.3) * 100) / 100;
}
