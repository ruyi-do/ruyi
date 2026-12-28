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
