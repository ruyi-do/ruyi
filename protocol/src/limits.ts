/**
 * Bounded default and hard-limit table from spec §12.4.
 * Defaults may be tightened by configuration; hard caps may never be relaxed.
 */
export const LIMITS = {
  softStepLimit: 24,
  hardStepLimit: 64,
  repeatCallLimit: 2,
  repeatFailureLimit: 3,
  noProgressLimit: 6,
  maxEhabiFrameBytes: 16 * 1024 * 1024,
  defaultShellTimeoutMs: 120_000,
  maxShellTimeoutMs: 600_000,
  maxBackgroundJobsPerSession: 4,
  maxBackgroundOutputBytes: 16 * 1024 * 1024,
  spillMaxLines: 2000,
  spillMaxBytes: 50 * 1024,
  compactionThresholdRatio: 0.75,
  snapshotRetainSteps: 20,
  blobGracePeriodMs: 7 * 24 * 60 * 60 * 1000,
  sessionBlobQuotaBytes: 1024 * 1024 * 1024,
  totalBlobQuotaBytes: 10 * 1024 * 1024 * 1024,
  defaultMaxConcurrentSessions: 4,
  sseTransientBufferFrames: 256,
  defaultMcpTimeoutMs: 60_000,
  inboxLongPollMaxMs: 30_000,
} as const;

export function clampHardLimit(requested: number | undefined, defaultValue: number, hardMax: number): number {
  const candidate = requested !== undefined && Number.isFinite(requested) ? requested : defaultValue;
  return Math.max(1, Math.min(Math.floor(candidate), hardMax));
}

export function isShellWildcardAllowed(resource: string): boolean {
  return resource.trim() !== '*';
}

export function isWriteWildcardAllowed(resource: string): boolean {
  const trimmed = resource.trim();
  return trimmed !== '*' && trimmed !== '**' && !trimmed.includes('**');
}
