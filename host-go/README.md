# host-go

**Primary Go 1.26 host runtime** (`7,295` non-test LOC across `14` packages, `38` `-race` tests, `CGO_ENABLED=0` cross-compilable across `darwin/arm64`, `linux/amd64`, and `linux/arm64`). Uses only the Go standard library plus pure-Go **`modernc.org/sqlite v1.64.0`**, schema-compatible with `host/src/session/schema.ts`.

## Packages

| Package | Responsibility |
| --- | --- |
| `eventstore` | Pure-Go SQLite append-only `event` table (`BEFORE UPDATE`/`DELETE` abort triggers), atomic idempotent `input` inbox, `snapshot`/`revert` CRUD, `ReferencedBlobHashes`, `SessionMode`, safe `DeleteSession` (restores trigger) |
| `blob` | Content-addressed SHA-256 `BlobStore` with atomic writes, dedup, quota errors, list/delete, referenced-hash `CollectGarbage` |
| `workspace` | `realpath` confinement, symlink/traversal/sensitive-dir rejection, atomic write |
| `capability` | Single-use capability token verifier (`session`, `effect`, `op`, `resource`, `write`, `plan`, `policyDigest`, expiry, replay) |
| `framing` | EHABI stdio NDJSON frame encoder/decoder with byte cap |
| `provider` | OpenCode-style `provider/model` registry, 8 built-in OpenAI-compatible presets, `ruyi.json`/`auth.json`/`{env:VAR}`, secret-free discovery |
| `adapter` | Streaming `/chat/completions` SSE client (`deepseek-object` vs `none` thinking format, `authOptional`, `tools` forwarding, indexed streaming `toolCalls` assembly + clean EOF flush) |
| `executil` | Seatbelt (macOS) / `bwrap` (Linux) sandboxed shell, env allowlist scrubbing, output cap, safe `pgid` kill guard |
| `jobs` | Background job manager wired into `shell.exec` and `/sessions/{id}/jobs` (4-job cap, 16 MiB output cap, live `PeekOutput`, 64 KiB `WriteInput`, timeout `SIGKILL` / `timed-out`, FIFO eviction beyond 32 exited/session, `KillSession`) |
| `lsp` | `Content-Length` framed stdio decoder/encoder and stdio LSP client wired into `lsp.query` |
| `snapshot` | Bare shadow-git repo with persistent index, dangling-symlink deletion, pre-`MkdirAll` ancestor confinement, dir replacement |
| `ehabi` | EHABI v1 NDJSON server (**20/20 methods**) split into cohesive modules (`server.go`, `policy.go`, `llm.go`, `tools.go`, `brokers.go`, `patch.go`, `compact.go`, `lsp.go`, `mcp.go`, `recovery.go`, `modes.go`, `runner.go`, `sessions.go`) |
| `httpapi` | `net/http` + SSE server (**39 routes**) with Origin CSRF guard, constant-time Bearer auth, `/health`, `/openapi.json`, `/providers`, `/models`, `/blobs` (`/gc`), `/sessions` (`DELETE`, `/resume`, `/fork`, `/interrupt`, `/mode`, `/export`, `/metrics`, `/control`, `/rules/{ruleId}/remove`, `/events`, `/prompt`, `/inputs`, `/policy`, `/approvals`, `/questions`, `/snapshots` + `/gc`, `/reverts`, `/revert/stage|commit|cancel`, `/jobs`, `/archive`, `/stream`) |
| `cmd/ruyi-host` | Standalone daemon entrypoint (`--db`, `--workspace`, `--host`, `--port`, `--token`, `--model`, `--blobs`, `--snapshots`, `--kernel`, `--enable-patch`) with graceful `SIGINT`/`SIGTERM` shutdown and smoke test |

## Verify

```sh
cd host-go
go test -race -count=1 ./...
go vet ./...
CGO_ENABLED=0 GOOS=darwin GOARCH=arm64 go build -trimpath -o /tmp/ruyi-host ./cmd/ruyi-host
```

Highlights:
- `TestPolicyDigestMatchesTSCanonicalDigest`: byte-for-byte parity with Node `protocol/src/policy.ts` (including `<`, `>`, `&` unescaped canonical JSON).
- `TestRealBloodKernelServeTurnWithGoHost`: real Blood `ruyi_kernel` (`serve` mode) ↔ Go EHABI ↔ Go SQLite ↔ Shadow-Git ↔ SSE mock (`0.21s`, `-race`, zero TypeScript).

## Remaining TS boundary

- `clients/web-ide/` stays in TypeScript for browser/VS Code ecosystems.
- `host/` (Node 24) is frozen as a **Reference Oracle** pending final test/npm cutover ([`host/README.md`](../host/README.md)).
