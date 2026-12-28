# DeepSeek stream fixtures

Synthetic provider SSE captures matching the pinned `protocol/deepseek/profile.json`
field names. They cover interleaved reasoning/text deltas, parallel tool-call
argument fragments, `length` truncation, empty `stop`, usage after finish_reason
with cache-hit accounting, and an in-band context-length error. Live API captures
replace/extend these in M3 after gate G2 verification (`profileVersion` bump).
