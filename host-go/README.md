# host-go

Go 1.26 host runtime (`CGO_ENABLED=0` cross-compilable across `darwin/arm64`, `linux/amd64`, and `linux/arm64`). Uses only the Go standard library plus pure-Go **`modernc.org/sqlite`** for durable, trigger-enforced append-only SQLite storage schema-compatible with `host/src/session/schema.ts`.

| Package | Responsibility |
| --- | --- |
| `eventstore` | Pure-Go SQLite (`modernc.org/sqlite`) append-only `event` table with `BEFORE UPDATE`/`DELETE` abort triggers, durable idempotent `input` inbox, `snapshot` records, `session` archive/list, schema-compatible with the Node reference host |
| `blob` | Content-addressed SHA-256 `BlobStore` with atomic writes, dedup, quota errors, list/delete, referenced-hash `CollectGarbage` |
| `workspace` | `realpath` confinement, symlink/traversal/sensitive-dir rejection, atomic write |
| `capability` | Single-use capability token verifier (`session`, `effect`, `op`, `resource`, `write`, `plan`, `policyDigest`, expiry, replay) |
| `framing` | EHABI stdio NDJSON frame encoder/decoder with byte cap |
| `provider` | OpenCode-style `provider/model` registry, 8 built-in OpenAI-compatible presets, `ruyi.json`/`auth.json`/`{env:VAR}`, secret-free discovery |
| `adapter` | Streaming `/chat/completions` SSE client (`deepseek-object` vs `none` thinking format, `authOptional`, `tools` forwarding, indexed streaming `toolCalls` assembly + clean EOF flush) |
| `executil` | Seatbelt (macOS) / `bwrap` (Linux) sandboxed shell, env allowlist scrubbing, output cap, safe `pgid` kill guard |
| `jobs` | Background job manager wired into `shell.exec` and `/sessions/{id}/jobs` (4-job cap, 16 MiB output cap, live `PeekOutput`, 64 KiB `WriteInput`, timeout `SIGKILL` / `timed-out`, FIFO eviction of exited jobs beyond 32/session, `KillSession`) |
| `lsp` | `Content-Length` framed stdio decoder/encoder and stdio LSP client wired into `lsp.query` |
| `snapshot` | Bare shadow-git repo with persistent index, dangling-symlink deletion, pre-`MkdirAll` ancestor confinement, dir replacement |
| `ehabi` | EHABI v1 NDJSON server (**20/20 methods**: `ehabi.initialize`, `log.append`, `clock.now`, `policy.get`, `inbox.claim`, `permission.ask`, `question.ask`, `snapshot.create`, `snapshot.restore`, `compact.summarize`, `fs.read`/`fs.write`/`fs.edit`/`fs.patch`, `lsp.query`, `mcp.list`/`mcp.call`, sandboxed/background `shell.exec` with timeout, streaming `llm.call` with `toolCalls`, `$/cancelRequest`) + Real/DryRun/Replay `FixtureStore` + RFC 8785 no-HTML-escape `FoldPolicy` + idempotent `RecoverSession` + concurrent `RunKernel` |
| `httpapi` | `net/http` + SSE server (**39 routes**) with Origin CSRF guard, constant-time Bearer auth, `/health`, `/openapi.json`, `/providers`, `/models`, `/blobs` (`/gc`), `/sessions` (`DELETE`, `/resume`, `/fork`, `/interrupt`, `/mode`, `/export`, `/metrics`, `/control`, `/rules/{ruleId}/remove`, `/events`, `/prompt`, `/inputs`, `/policy`, `/approvals`, `/questions`, `/snapshots` + `/gc`, `/reverts`, `/revert/stage|commit|cancel`, `/jobs`, `/archive`, `/stream`) |
| `cmd/ruyi-host` | Standalone daemon entrypoint (`--db`, `--workspace`, `--host`, `--port`, `--token`, `--model`, `--blobs`, `--snapshots`, `--kernel`, `--enable-patch`) with graceful `SIGINT`/`SIGTERM` shutdown and smoke test |

## Verify

```sh
cd host-go
go test -v -race ./...
go vet ./...
CGO_ENABLED=0 GOOS=darwin GOARCH=arm64 go build -trimpath -o /tmp/ruyi-host ./cmd/ruyi-host
```

## Remaining TS boundary

- `clients/web-ide/` remains in TypeScript for browser/VS Code ecosystems.
- `host/` (Node 24) remains available as the EHABI/TS reference host alongside `host-go/`.
