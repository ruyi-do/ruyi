package capability

import (
	"errors"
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
