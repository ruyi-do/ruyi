# CLI client

Implemented in [`ruyi.ts`](./ruyi.ts). Zero-dependency Node 24 headless CLI over the host HTTP + SSE API:

- `node clients/cli/ruyi.ts headless "task" [--url URL] [--session-id ID] [--json] [--permission-mode build|plan] [--approval-policy ask|never] [--delivery steer|queue]`
- `node clients/cli/ruyi.ts sessions [--url URL]`
- `node clients/cli/ruyi.ts metrics --session-id ID [--format json|jsonl|otel] [--url URL]`
