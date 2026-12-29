package capability

import (
	"errors"
	"sync"
	"sync/atomic"
	"testing"
)

func validToken(now int64) *Token {
	return &Token{
		CapID:        "cap_1",
		SessionID:    "ses_1",
		Turn:         1,
		Step:         1,
		EffectKind:   "FsWrite",
		Ops:          []string{"write"},
		Resources:    []string{"/ws/a.txt"},
		Write:        true,
		Preset:       "build",
		PolicyDigest: "dig_1",
		IssuedAt:     now,
		ExpiresAt:    now + 60_000,
	}
}

func TestVerifierRulesAndReplay(t *testing.T) {
	now := int64(1_700_000_000_000)
	v := NewVerifier()
	v.Now = func() int64 { return now }
	exp := Expectation{
		SessionID:    "ses_1",
		EffectKind:   "FsWrite",
		Op:           "write",
		Resource:     "/ws/a.txt",
		Write:        true,
		PolicyDigest: "dig_1",
	}

	tok := validToken(now)
	if err := v.VerifyAndConsume(exp, tok); err != nil {
		t.Fatalf("expected valid token, got %v", err)
	}
	if !v.IsConsumed("cap_1") {
		t.Fatal("expected token consumed")
	}
	var ce *CheckError
	if err := v.VerifyAndConsume(exp, tok); !errors.As(err, &ce) || ce.Code != ErrReplayed {
		t.Fatalf("expected ErrReplayed, got %v", err)
	}

	planTok := validToken(now)
	planTok.CapID = "cap_plan"
	planTok.Preset = "plan"
	if err := v.VerifyAndConsume(exp, planTok); !errors.As(err, &ce) || ce.Code != ErrDenied {
		t.Fatalf("expected plan write denied, got %v", err)
	}

	badDigest := validToken(now)
	badDigest.CapID = "cap_dig"
	badDigest.PolicyDigest = "other"
	if err := v.VerifyAndConsume(exp, badDigest); !errors.As(err, &ce) || ce.Code != ErrDenied {
		t.Fatalf("expected digest mismatch denied, got %v", err)
	}
}

func TestVerifierPrunesExpiredConsumedTokens(t *testing.T) {
	now := int64(1_700_000_000_000)
	v := NewVerifier()
	v.Now = func() int64 { return now }
	exp := Expectation{SessionID: "ses_1", EffectKind: "FsWrite", Op: "write", Resource: "/ws/a.txt", Write: true, PolicyDigest: "dig_1"}
	for i := 0; i < consumedPruneThreshold+1; i++ {
		tok := validToken(now)
		tok.CapID = "cap_" + string(rune('a'+i%26)) + "_" + string(rune('A'+i/26%26)) + "_" + string(rune('0'+i%10)) + "_" + string(rune('a'+i/260))
		if err := v.VerifyAndConsume(exp, tok); err != nil {
			t.Fatalf("token %d: %v", i, err)
		}
	}
	if len(v.used) != consumedPruneThreshold+1 {
		t.Fatalf("expected %d consumed entries, got %d", consumedPruneThreshold+1, len(v.used))
	}
	now += 120_000
	if v.IsConsumed("cap_a_A_0_a") {
		t.Fatal("expired token should not report consumed")
	}
	fresh := validToken(now)
	fresh.CapID = "cap_fresh"
	if err := v.VerifyAndConsume(exp, fresh); err != nil {
		t.Fatalf("fresh token failed: %v", err)
	}
	if len(v.used) != 1 || v.used["cap_fresh"] != fresh.ExpiresAt {
		t.Fatalf("expected expired tombstones pruned leaving 1 entry, got %d", len(v.used))
	}
	// Expired token replay is rejected by expiry check rather than accepted after pruning.
	if err := v.VerifyAndConsume(exp, validToken(now-120_000)); err == nil {
		t.Fatal("expired token must be rejected")
	}
}

func TestVerifierRejectsMalformedAndMismatchedTokens(t *testing.T) {
	now := int64(1_700_000_000_000)
	baseExp := Expectation{
		SessionID:    "ses_1",
		EffectKind:   "FsWrite",
		Op:           "write",
		Resource:     "/ws/a.txt",
		Write:        true,
		PolicyDigest: "dig_1",
	}
	cases := []struct {
		name   string
		mutate func() *Token
		want   ErrorCode
	}{
		{"nil token", func() *Token { return nil }, ErrDenied},
		{"missing capId", func() *Token { t := validToken(now); t.CapID = ""; return t }, ErrUnknown},
		{"empty ops", func() *Token { t := validToken(now); t.Ops = nil; return t }, ErrUnknown},
		{"empty resources", func() *Token { t := validToken(now); t.Resources = nil; return t }, ErrUnknown},
		{"turn zero", func() *Token { t := validToken(now); t.Turn = 0; return t }, ErrUnknown},
		{"step zero", func() *Token { t := validToken(now); t.Step = 0; return t }, ErrUnknown},
		{"expires before issued", func() *Token { t := validToken(now); t.ExpiresAt = t.IssuedAt; return t }, ErrUnknown},
		{"session mismatch", func() *Token { t := validToken(now); t.SessionID = "ses_other"; return t }, ErrDenied},
		{"effectKind mismatch", func() *Token { t := validToken(now); t.EffectKind = "ShellExec"; return t }, ErrDenied},
		{"op mismatch", func() *Token { t := validToken(now); t.Ops = []string{"read"}; return t }, ErrDenied},
		{"resource mismatch", func() *Token { t := validToken(now); t.Resources = []string{"/ws/b.txt"}; return t }, ErrDenied},
		{"read-only token for write", func() *Token { t := validToken(now); t.Write = false; return t }, ErrDenied},
		{"future issuedAt beyond skew", func() *Token { t := validToken(now); t.IssuedAt = now + 10_000; t.ExpiresAt = now + 70_000; return t }, ErrDenied},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			v := NewVerifier()
			v.Now = func() int64 { return now }
			var ce *CheckError
			if err := v.VerifyAndConsume(baseExp, tc.mutate()); !errors.As(err, &ce) || ce.Code != tc.want {
				t.Fatalf("expected %s, got %v", tc.want, err)
			}
		})
	}
}

func TestVerifierSingleUseUnderConcurrency(t *testing.T) {
	now := int64(1_700_000_000_000)
	v := NewVerifier()
	v.Now = func() int64 { return now }
	exp := Expectation{
		SessionID:    "ses_1",
		EffectKind:   "FsWrite",
		Op:           "write",
		Resource:     "/ws/a.txt",
		Write:        true,
		PolicyDigest: "dig_1",
	}
	tok := validToken(now)
	const workers = 32
	var winners, replayed atomic.Int32
	var wg sync.WaitGroup
	start := make(chan struct{})
	for i := 0; i < workers; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			<-start
			err := v.VerifyAndConsume(exp, tok)
			if err == nil {
				winners.Add(1)
				return
			}
			var ce *CheckError
			if errors.As(err, &ce) && ce.Code == ErrReplayed {
				replayed.Add(1)
			} else {
				t.Errorf("unexpected error: %v", err)
			}
		}()
	}
	close(start)
	wg.Wait()
	if winners.Load() != 1 || replayed.Load() != workers-1 {
		t.Fatalf("expected exactly 1 winner and %d replays, got winners=%d replayed=%d", workers-1, winners.Load(), replayed.Load())
	}
}
