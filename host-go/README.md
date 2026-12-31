# host-go

**Sole production Go 1.26 host runtime** (`32,800+` non-test LOC across `20` packages, `CGO_ENABLED=0` cross-compilable across `darwin/arm64`, `linux/amd64`, and `linux/arm64`). Uses only the Go standard library plus pure-Go **`modernc.org/sqlite v1.64.0`** for durable, trigger-enforced append-only SQLite storage.

> Legacy TS `host/` has been retired to Git tag `archive/ts-host` ([ADR 0003](../docs/adr/0003-dual-host-and-unified-go-cli.md)).

## Packages

| Package | Responsibility |
| --- | --- |
| `eventstore` | Pure-Go SQLite append-only `event` table (`BEFORE UPDATE`/`DELETE` abort triggers) persisting `surfaceOp`/`sourceEventSeqs`/`ignorable`, atomic idempotent `input` inbox, `snapshot`/`revert` CRUD, `ReferencedBlobHashes`, `SessionMode`, safe `DeleteSession` (restores trigger) |
| `blob` | Content-addressed SHA-256 `BlobStore` with atomic writes, dedup, quota errors, list/delete, referenced-hash `CollectGarbage` |
| `workspace` | `realpath` confinement, symlink/traversal/sensitive-dir rejection, atomic write |
| `capability` | Single-use capability token verifier (`session`, `effect`, `op`, `resource`, `write`, `plan`, `policyDigest`, expiry, replay) |
| `framing` | EHABI stdio NDJSON frame encoder/decoder with byte cap |
| `provider` | OpenCode-style `provider/model` registry, 2 built-in OpenAI-compatible presets (`deepseek`, `magpie` with `/v1/models` discovery), `ruyi.json`/`auth.json`/`{env:VAR}`, secret-free discovery |
| `adapter` | Streaming `/chat/completions` SSE client (`deepseek-object` vs `none` thinking format, `authOptional`, `tools` forwarding, indexed streaming `toolCalls` assembly + clean EOF flush) |
| `executil` | Seatbelt (macOS) / `bwrap` (Linux) sandboxed shell, env allowlist scrubbing, output cap, safe `pgid` kill guard |
| `jobs` | Background job manager wired into `shell.exec` and `/sessions/{id}/jobs` (4-job cap, 16 MiB output cap, live `PeekOutput`, 64 KiB `WriteInput`, timeout `SIGKILL` / `timed-out`, FIFO eviction beyond 32 exited/session, `KillSession`) |
| `lsp` | `Content-Length` framed stdio decoder/encoder and stdio LSP client wired into `lsp.query` |
| `snapshot` | Bare shadow-git repo with persistent index, dangling-symlink deletion, pre-`MkdirAll` ancestor confinement, dir replacement |
| `ehabi` | EHABI v1 NDJSON server (20 RPC methods plus `$/cancelRequest`, 21 handlers total, incl. `log.read` for kernel-side projection reload) and host-owned `policyDigest` revision (`pol.v2:<session>:<lastPolicyEventSeq>`) split into cohesive modules (`server.go`, `policy.go`, `llm.go`, `tools.go`, `brokers.go`, `patch.go`, `compact.go`, `lsp.go`, `mcp.go`, `recovery.go`, `modes.go`, `runner.go`, `sessions.go`) |
| `httpapi` | `net/http` + SSE server (**105 registered handlers**) with Origin CSRF guard, constant-time Bearer auth, `/health`, `/openapi.json`, `/providers` (`/reload`), `/models`, `/blobs` (`/gc`), `/sessions` (`DELETE`, `/resume`, `/fork`, `/interrupt`, `/mode`, `/export`, `/metrics`, `/control`, `/rules/{ruleId}/remove`, `/events`, `/prompt`, `/inputs`, `/policy`, `/approvals`, `/questions`, `/snapshots` + `/diff` + `/gc`, `/reverts`, `/revert/stage|commit|cancel`, `/jobs`, `/archive`, `/stream`) |
| `mcpclient` | MCP stdio/HTTP client manager and synthetic tool bridge |
| `skills` | Skill discovery and loading |
| `extensions` | Extension registry, subagent/attachment specs, and preview helpers |
| `scheduler` | Cron/schedule persistence and execution scheduling |
| `teams` | Multi-agent team coordination store and state |
| `browser` | Browser control wrapper (CDP / URL launcher) |
| `cmd/ruyi-host` | Standalone daemon entrypoint (`--db`, `--workspace`, `--host`, `--port`, `--token`, `--model`, `--blobs`, `--snapshots`, `--kernel`, `--enable-patch`, `--watch-parent-stdin`) with graceful `SIGINT`/`SIGTERM`/parent-EOF shutdown and smoke test |

## Verify

```sh
cd host-go
go test -race -count=1 ./...
go vet ./...
CGO_ENABLED=0 GOOS=darwin GOARCH=arm64 go build -trimpath -o /tmp/ruyi-host ./cmd/ruyi-host
```
