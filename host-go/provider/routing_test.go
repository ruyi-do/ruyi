package provider

import (
	"os"
	"path/filepath"
	"reflect"
	"testing"
	"time"
)

func TestParseRetryAfterAndBackoffDelay(t *testing.T) {
	now := time.Date(2026, 12, 31, 4, 0, 0, 0, time.UTC)

	if d, ok := ParseRetryAfter("12", now); !ok || d != 12*time.Second {
		t.Fatalf("ParseRetryAfter(12) = (%v, %v), want (12s, true)", d, ok)
	}
	if d, ok := ParseRetryAfter("0", now); !ok || d != 0 {
		t.Fatalf("ParseRetryAfter(0) = (%v, %v), want (0, true)", d, ok)
	}
	httpDate := now.Add(5 * time.Second).Format("Mon, 02 Jan 2006 15:04:05 GMT")
	if d, ok := ParseRetryAfter(httpDate, now); !ok || d != 5*time.Second {
		t.Fatalf("ParseRetryAfter(%q) = (%v, %v), want (5s, true)", httpDate, d, ok)
	}
	if _, ok := ParseRetryAfter("not-a-date", now); ok {
		t.Fatalf("expected invalid Retry-After to return ok=false")
	}

	if d := BackoffDelay(0, 100*time.Millisecond, 1*time.Second, "", now); d != 100*time.Millisecond {
		t.Fatalf("attempt 0 backoff = %v, want 100ms", d)
	}
	if d := BackoffDelay(1, 100*time.Millisecond, 1*time.Second, "", now); d != 200*time.Millisecond {
		t.Fatalf("attempt 1 backoff = %v, want 200ms", d)
	}
	if d := BackoffDelay(5, 100*time.Millisecond, 1*time.Second, "", now); d != 1*time.Second {
		t.Fatalf("attempt 5 backoff = %v, want clamped 1s", d)
	}
	if d := BackoffDelay(0, 100*time.Millisecond, 5*time.Second, "12", now); d != 5*time.Second {
		t.Fatalf("retry-after clamped = %v, want 5s", d)
	}
	if d := BackoffDelay(0, 100*time.Millisecond, 5*time.Second, "2", now); d != 2*time.Second {
		t.Fatalf("retry-after 2s = %v, want 2s", d)
	}
}

func TestHealthTrackerCircuitBreakerLifecycle(t *testing.T) {
	now := time.Date(2026, 12, 31, 4, 0, 0, 0, time.UTC)
	ht := NewHealthTracker(2, 10*time.Second)
	ht.now = func() time.Time { return now }

	const ref = "primary/model-a"
	if !ht.Allow(ref) {
		t.Fatal("fresh model should be allowed")
	}

	// Non-retryable error must not trip the circuit breaker.
	ht.RecordFailure(ref, "INVALID_REQUEST", 400, "bad param")
	ht.RecordFailure(ref, "INVALID_REQUEST", 400, "bad param")
	if !ht.Allow(ref) {
		t.Fatal("non-retryable failures must not open circuit")
	}

	// First retryable failure keeps circuit closed.
	ht.RecordFailure(ref, "RATE_LIMITED", 429, "limit")
	if !ht.Allow(ref) {
		t.Fatal("circuit should stay closed before reaching threshold")
	}

	// Second retryable failure opens circuit.
	ht.RecordFailure(ref, "TRANSPORT", 503, "unavailable")
	if ht.Allow(ref) {
		t.Fatal("circuit should be open at threshold")
	}
	snap := ht.Snapshot()
	if len(snap) != 1 || snap[0].State != "open" || snap[0].OpenUntil == nil {
		t.Fatalf("unexpected open snapshot: %+v", snap)
	}

	// After cooldown, circuit transitions to half-open and allows a probe.
	now = now.Add(11 * time.Second)
	if !ht.Allow(ref) {
		t.Fatal("circuit should allow probe after cooldown")
	}
	// Failed half-open probe immediately re-opens.
	ht.RecordFailure(ref, "TIMEOUT", 504, "timeout")
	if ht.Allow(ref) {
		t.Fatal("failed half-open probe should re-open circuit")
	}

	// Next cooldown + success closes the circuit.
	now = now.Add(11 * time.Second)
	if !ht.Allow(ref) {
		t.Fatal("circuit should allow second probe after cooldown")
	}
	ht.RecordSuccess(ref)
	snap = ht.Snapshot()
	if snap[0].State != "closed" || snap[0].ConsecutiveFailures != 0 || snap[0].TotalSuccesses != 1 {
		t.Fatalf("unexpected closed snapshot after recovery: %+v", snap)
	}
}

func TestRegistryFallbackChain(t *testing.T) {
	cfgPath := filepath.Join(t.TempDir(), "ruyi.json")
	cfg := `{
  "routing": {
    "maxRetries": 2,
    "initialBackoffMs": 50,
    "maxBackoffMs": 500,
    "circuitThreshold": 2,
    "circuitCooldownSec": 15,
    "fallbacks": {
      "primary/a": ["backup/b", "primary/a", "backup/c"],
      "primary": ["backup/c", "backup/d"]
    }
  }
}`
	if err := os.WriteFile(cfgPath, []byte(cfg), 0o600); err != nil {
		t.Fatal(err)
	}
	reg := NewRegistry(RegistryOptions{
		Env:          map[string]string{},
		AuthFilePath: "/nonexistent/auth.json",
		ConfigPaths:  []string{cfgPath},
	})
	got := reg.FallbackChain("primary/a")
	want := []string{"primary/a", "backup/b", "backup/c", "backup/d"}
	if !reflect.DeepEqual(got, want) {
		t.Fatalf("FallbackChain(primary/a) = %v, want %v", got, want)
	}
	gotOther := reg.FallbackChain("primary/x")
	wantOther := []string{"primary/x", "backup/c", "backup/d"}
	if !reflect.DeepEqual(gotOther, wantOther) {
		t.Fatalf("FallbackChain(primary/x) = %v, want %v", gotOther, wantOther)
	}
	r := reg.Routing()
	if r.MaxRetries != 2 || r.InitialBackoffMs != 50 || r.MaxBackoffMs != 500 || r.CircuitThreshold != 2 || r.CircuitCooldownSec != 15 {
		t.Fatalf("unexpected routing config: %+v", r)
	}
}
