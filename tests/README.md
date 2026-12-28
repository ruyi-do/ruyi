# Tests

Status: scaffold. Test suites land as their milestones close (§7.3, §11).

- `fixtures/`: recorded DeepSeek streams, Replay fixtures, malformed SSE captures
- `invariants/`: property tests, crash injection, sandbox escape set, parallel conflict cases, saved-rule negatives
- `eval/`: 24-task end-to-end set (16 dev / 8 holdout), `baseline.lock`, measurement scripts

Current automated tests live next to their packages: `protocol/test/`, `host/test/`, and `probe/blood/p0_tests.blood`.
