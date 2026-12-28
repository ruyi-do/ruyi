# host-go

Pure Go 1.24 standard-library host runtime packages (`CGO_ENABLED=0`, zero external dependencies), replacing non-SQLite Node/TS host subsystems cleanly:

| Package | Responsibility |
| --- | --- |
| `blob` | Content-addressed SHA-256 `BlobStore` with atomic writes, dedup, quota errors, list/delete |
| `workspace` | `realpath` confinement, symlink/traversal/sensitive-dir rejection, atomic write |
| `capability` | Single-use capability token verifier (`session`, `effect`, `op`, `resource`, `write`, `plan`, `policyDigest`, expiry, replay) |
| `framing` | EHABI stdio NDJSON frame encoder/decoder with byte cap |
| `provider` | OpenCode-style `provider/model` registry, 8 built-in OpenAI-compatible presets, `ruyi.json`/`auth.json`/`{env:VAR}`, secret-free discovery |
| `adapter` | Streaming `/chat/completions` SSE client (`deepseek-object` vs `none` thinking format, `authOptional` support) |
| `executil` | Seatbelt (macOS) / `bwrap` (Linux) sandboxed shell, env allowlist scrubbing, output cap, safe `pgid` kill guard |
| `jobs` | Background job manager (4-job cap, 16 MiB output cap, live `PeekOutput`, 64 KiB `WriteInput`, TERM kill) |
| `lsp` | `Content-Length` framed stdio decoder/encoder with line-anchored header validation |
| `snapshot` | Bare shadow-git repo with persistent index, dangling-symlink deletion, pre-`MkdirAll` ancestor confinement, dir replacement |
| `httpapi` | `net/http` server with Origin CSRF guard, constant-time Bearer auth, `/health`, `/openapi.json`, `/providers`, `/models`, `/blobs` |
| `cmd/ruyi-host` | Standalone daemon entrypoint with graceful `SIGINT`/`SIGTERM` shutdown |

## Verify

```sh
cd host-go
go test -v -race ./...
go vet ./...
CGO_ENABLED=0 GOOS=darwin GOARCH=arm64 go build -trimpath -o /tmp/ruyi-host ./cmd/ruyi-host
```

## Remaining TS boundary

- `host/src/session/event-store.ts` remains in Node 24 (`node:sqlite` built-in) until a Go SQLite driver choice (`modernc.org/sqlite` for pure-Go zero-CGO cross-compilation) is approved.
- `clients/web-ide/` remains in TypeScript for browser/VS Code ecosystems.
