# ADR 0007: Single-Writer Request and Policy Identities

- **Status:** Accepted
- **Date:** 2026-12-29
- **Supersedes in part:** [ADR 0006](./0006-retire-typescript-contract-layer.md)

## Context

ADR 0006 kept RFC 8785-style canonical JSON as a cross-language contract and added `host-go/canonical` plus golden vectors for `canonicalJson` / `requestHash`. A runtime audit showed the cross-language requirement did not exist:

- `policyDigest` is computed only by the Go host from the folded policy snapshot. The Blood kernel never folds policy at runtime; it receives the digest from `ehabi.initialize` / `policy.get` and carries it in capability tokens as an opaque value. The host verifies tokens with its own fold.
- `requestHash` is computed only by the Blood kernel over its generated request string and written to `request/dispatch` and `effect/intent.argsHash`. The Go host does not recompute or verify it.
- `header_canon` is an internal kernel comparison between the current header and the previous `request/header` event.

The cross-language parity tests were enforcing a test-oracle contract left over from the retired TypeScript layer, not a runtime requirement.

## Decision

1. **Host owns `policyDigest` as a monotonic policy revision.** `FoldPolicy` returns `"pol.v2:<sessionId>:<lastPolicyEventSeq>"`, where `<lastPolicyEventSeq>` is the highest seq among `policy/set`, `permission/rule-added`, and `permission/rule-removed` events, or `-1` before any policy event. Any policy append advances the revision and invalidates tokens sealed with the previous digest. The kernel treats the value as opaque.
2. **Kernel owns `requestHash` over its deterministic request bytes.** The kernel computes `sha256("req.v2|" + request_source)` directly from the request string it builds. It stops re-serializing the request through canonical JSON for hashing. `requestHash` stays in `request/dispatch` and `effect/intent`.
3. **Header reuse uses an explicit `headerId`.** Each `request/header` event carries `headerId = sha256("hdr.v2|" + header_json)`. `project_log` reads `headerId` instead of canonicalizing the stored header object. Legacy events without `headerId` force a new header/series.
4. **Remove the canonical JSON contract:** delete `host-go/canonical`, `protocol/events/canonical/vectors.json`, `protocol/events/canonical/request-hash-vectors.json`, the Go canonical vector tests, and the Blood golden-vector tests that read those files. `kernel/canonical.blood` remains as a kernel-internal deterministic JSON renderer for projected message objects; it has no cross-language compatibility promise.
5. **No third-party canonical JSON dependency is added.** `host-go/go.mod` keeps `modernc.org/sqlite` as its only direct dependency.
6. **Domain separation and versioning:** `pol.v2:` / `req.v2|` / `hdr.v2|` prefixes prevent cross-domain hash reuse. A change to either identity scheme requires a version bump and an ADR update.

## Consequences

- `requestHash` and `policyDigest` values change from RFC 8785 digests to the new schemes. Existing recorded fixtures and logs need regeneration or version-gated handling. The repository is pre-1.0, so no compatibility shim is kept.
- External consumers can no longer recompute `requestHash` from logged JSON using JCS. If that requirement appears, use a typed canonical binary or a JCS library only at the export boundary and introduce a new hash version.
- The Go contract suite drops the canonical/requestHash vector tests; policy revision and kernel header/request identity are covered by `tests/go/contract_test.go`, `tests/go/invariants_test.go`, and Blood tests (`projection_tests.blood`, `canonical_tests.blood`).
