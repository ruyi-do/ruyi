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
