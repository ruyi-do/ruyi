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
