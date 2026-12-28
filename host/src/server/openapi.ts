/**
 * Minimal OpenAPI 3.1 contract for the host local HTTP + SSE API (§8.1).
 * Exported at `GET /openapi.json`.
 */
export function buildOpenApiSpec(hostVersion: string): Record<string, unknown> {
  return {
    openapi: '3.1.0',
    info: {
      title: 'Ruyi Host API',
      version: hostVersion,
      description: 'Local HTTP + SSE API for stateless TUI, CLI, and Web/IDE clients.',
    },
    paths: {
      '/health': { get: { summary: 'Health check' } },
      '/openapi.json': { get: { summary: 'OpenAPI 3.1 document' } },
      '/blobs': { get: { summary: 'List blobs and total size' } },
      '/blobs/{hash}': { get: { summary: 'Fetch blob bytes by sha256 hash' } },
      '/blobs/gc': { post: { summary: 'Garbage-collect unreferenced blobs past grace period' } },
      '/fixtures': { get: { summary: 'Export recorded replay fixture bundle' } },
      '/fixtures/import': { post: { summary: 'Import replay fixtures into shared store' } },
      '/sessions': {
        get: { summary: 'List sessions (?includeArchived=false supported)' },
        post: { summary: 'Create a session (real / dry-run / replay)' },
      },
      '/sessions/{id}': {
        get: { summary: 'Get session summary' },
        delete: { summary: 'Delete session and all its events/metadata' },
      },
      '/sessions/{id}/archive': { post: { summary: 'Archive or unarchive session' } },
      '/sessions/{id}/export': { get: { summary: 'Export session bundle (JSON or ?format=jsonl)' } },
      '/sessions/{id}/control': { post: { summary: 'Admit/apply control input (mode.set, compact, revert)' } },
      '/sessions/{id}/controls/drain': { post: { summary: 'Process queued control inputs' } },
      '/sessions/{id}/resume': { post: { summary: 'Resume session and run crash recovery' } },
      '/sessions/{id}/fork': { post: { summary: 'Fork session with session/end-seed marker' } },
      '/sessions/{id}/mode': { post: { summary: 'Set preset (build/plan) or approval policy (ask/never)' } },
      '/sessions/{id}/interrupt': { post: { summary: 'Cancel admitted inputs and interrupt turn' } },
      '/sessions/{id}/prompt': { post: { summary: 'Admit steer or queue prompt' } },
      '/sessions/{id}/inputs': { get: { summary: 'List durable inbox inputs' } },
      '/sessions/{id}/inputs/{inputId}/cancel': { post: { summary: 'Cancel an admitted input' } },
      '/sessions/{id}/approvals': { get: { summary: 'List pending approvals' } },
      '/sessions/{id}/approvals/{approvalId}/respond': { post: { summary: 'Respond to pending approval' } },
      '/sessions/{id}/questions': { get: { summary: 'List pending questions' } },
      '/sessions/{id}/questions/{questionId}/answer': { post: { summary: 'Answer pending question' } },
      '/sessions/{id}/policy': { get: { summary: 'Get folded policy snapshot and digest' } },
      '/sessions/{id}/rules/{ruleId}/remove': { post: { summary: 'Remove saved permission rule' } },
      '/sessions/{id}/snapshots': { get: { summary: 'List shadow-git snapshots' } },
      '/sessions/{id}/snapshots/gc': { post: { summary: 'Prune old snapshot metadata beyond recent N steps' } },
      '/sessions/{id}/jobs': { get: { summary: 'List background shell/PTY jobs for session' } },
      '/sessions/{id}/jobs/{jobId}/kill': { post: { summary: 'Terminate a running background job' } },
      '/sessions/{id}/reverts': { get: { summary: 'List revert state and ranges' } },
      '/sessions/{id}/revert/stage': { post: { summary: 'Stage undo revert' } },
      '/sessions/{id}/revert/commit': { post: { summary: 'Commit staged revert' } },
      '/sessions/{id}/revert/cancel': { post: { summary: 'Cancel staged revert (redo)' } },
      '/sessions/{id}/events': { get: { summary: 'Read events after cursor' } },
      '/sessions/{id}/history': { get: { summary: 'Read revert-projected human history' } },
      '/sessions/{id}/stream': { get: { summary: 'SSE event stream with ?after= cursor replay' } },
      '/sessions/{id}/metrics': { get: { summary: 'Aggregated latency/cache/cost/quality metrics' } },
      '/sessions/{id}/export/jsonl': { get: { summary: 'Structured JSONL metrics export' } },
      '/sessions/{id}/export/otel': { get: { summary: 'OTLP/JSON trace export (turn.{id}.step.{n})' } },
      '/sessions/{id}/extensions': { get: { summary: 'Registered policy-layer extensions and rejections' } },
      '/sessions/{id}/mcp': { get: { summary: 'Connected MCP servers, tools, and config rejections' } },
    },
  };
}
