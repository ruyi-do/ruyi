export { HOST_VERSION, EhabiServer, genesisPolicyDigest } from './ehabi/server.ts';
export {
  NdjsonDecoder,
  encodeFrame,
  FrameTooLargeError,
  FrameDecodeError,
} from './ehabi/framing.ts';
export { EventStore, EventStoreError } from './session/event-store.ts';
export {
  DeepSeekAdapter,
  LlmRequestError,
  HOST_USER_AGENT,
  buildProviderRequestBody,
  toProviderMessages,
  inBandPatternCode,
} from './adapter/deepseek/adapter.ts';
export { DeepSeekStreamDecoder, mapDeepSeekUsage } from './adapter/deepseek/stream-decoder.ts';
export { BlockAssembler, StreamProtocolError } from './adapter/deepseek/block-assembler.ts';
export { classifyProviderHttpError } from './adapter/deepseek/errors.ts';
export type { ChatAdapter, DeepSeekCallRequest } from './adapter/deepseek/adapter.ts';
export { HostHttpServer, HttpError } from './server/http-api.ts';
export { ToolExecutor } from './exec/tool-executor.ts';
export { CapabilityVerifier } from './exec/capability.ts';
export type { AdmitInputParams, AdmitInputResult, ClaimInputResult, ClaimBoundary, InboxKind, InboxStatus, InputRecord, SessionEventListener } from './session/event-store.ts';
export { SessionManager } from './session/session-manager.ts';
export type { LiveSession, SessionManagerOptions } from './session/session-manager.ts';
export { recoverSession } from './session/recovery.ts';
export type { RecoveryReport, RecoveryOutcome, RecoveryNotice, RecoverSessionOptions } from './session/recovery.ts';
export {
  computeSessionMetrics,
  exportMetricsJsonl,
  exportOtelTraces,
  pushOtlpTraces,
  percentiles,
  PRICE_TABLE_VERSION,
  DEFAULT_PRICE_TABLE,
} from './obs/metrics.ts';
export type { SessionMetrics, TurnMetric, StepMetric, OtelExportPayload } from './obs/metrics.ts';
export {
  McpClientManager,
  resolveMcpServerConfigs,
  mapMcpTool,
  mapMcpToolName,
  scrubMcpEnv,
  DEFAULT_MCP_TIMEOUT_MS,
  DEFAULT_MCP_ENV_ALLOWLIST,
} from './mcp/client.ts';
export type {
  McpServerConfig,
  McpProjectOverrides,
  McpMappedTool,
  McpCallResult,
  McpToolListChangeEvent,
  McpConfigRejection,
} from './mcp/client.ts';
export { ExtensionRegistry, FORBIDDEN_EXTENSION_KEYS } from './extensions/registry.ts';
export type {
  ExtensionManifest,
  ExtensionRejection,
  PromptSectionExtension,
  SkillPackExtension,
  PresetExtension,
  SubagentSpecExtension,
  ToolPluginExtension,
} from './extensions/registry.ts';
export { applyWorkspacePatch, parseUnifiedPatch } from './extensions/patch.ts';
export { validateAttachment, MAX_ATTACHMENT_BYTES } from './extensions/attachments.ts';
export { buildOpenApiSpec } from './server/openapi.ts';
export {
  BlobStore,
  BlobQuotaError,
  DEFAULT_BLOB_GRACE_PERIOD_MS,
  DEFAULT_SESSION_BLOB_QUOTA_BYTES,
  DEFAULT_TOTAL_BLOB_QUOTA_BYTES,
} from './blob/blob-store.ts';
export type { BlobRecord, BlobPutResult, BlobGcResult, BlobStoreOptions } from './blob/blob-store.ts';
export { applyControlInput, drainControlInputs } from './session/controls.ts';
export type { ControlAction, ControlExecutionResult } from './session/controls.ts';
export { maybeSpillOutput, readBlobRange, SPILL_MAX_LINES, SPILL_MAX_BYTES } from './context/spill.ts';
export type { SpillOptions, SpillResult } from './context/spill.ts';
export { calibrateCharsPerToken } from './context/token-meter.ts';
export {
  LspClientManager,
  LspFrameDecoder,
  encodeLspFrame,
  LSP_QUERY_OPS,
  DEFAULT_LSP_TIMEOUT_MS,
  DEFAULT_LSP_ENV_ALLOWLIST,
} from './lsp/client.ts';
export type {
  LspServerConfig,
  LspQueryOp,
  LspQueryRequest,
  LspQueryResult,
} from './lsp/client.ts';
export {
  ProviderRegistry,
  BUILTIN_PROVIDERS,
  DEFAULT_MODEL_REF,
  parseModelRef,
  resolveEnvPlaceholder,
  loadProviderConfigFile,
} from './provider/registry.ts';
export type {
  ProviderAuthSource,
  ModelPricing,
  ModelDefinition,
  ProviderDefinition,
  ProviderConfigFile,
  ProviderSummary,
  ModelSummary,
  ParsedModelRef,
  ProviderRegistryOptions,
} from './provider/registry.ts';
