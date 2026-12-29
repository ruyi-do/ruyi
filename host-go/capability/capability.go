package capability

import (
	"fmt"
	"sync"
	"time"
)

// ErrorCode classifies host-side capability verification failures (§3.2).
type ErrorCode string

const (
	ErrDenied   ErrorCode = "CAPABILITY_DENIED"
	ErrUnknown  ErrorCode = "CAPABILITY_UNKNOWN"
	ErrReplayed ErrorCode = "CAPABILITY_REPLAYED"
)

type CheckError struct {
	Code    ErrorCode
	Message string
}

func (e *CheckError) Error() string {
	return fmt.Sprintf("%s: %s", e.Code, e.Message)
}

type Token struct {
	CapID        string   `json:"capId"`
	SessionID    string   `json:"sessionId"`
	Turn         int      `json:"turn"`
	Step         int      `json:"step"`
	EffectKind   string   `json:"effectKind"`
	Ops          []string `json:"ops"`
	Resources    []string `json:"resources"`
	Write        bool     `json:"write"`
	Preset       string   `json:"preset"`
	PolicyDigest string   `json:"policyDigest"`
	IssuedAt     int64    `json:"issuedAt"`
	ExpiresAt    int64    `json:"expiresAt"`
}

type Expectation struct {
	SessionID    string
	EffectKind   string
	Op           string
	Resource     string
	Write        bool
	PolicyDigest string
}

// consumedPruneThreshold bounds replay tombstones by pruning expired entries once reached.
const consumedPruneThreshold = 1024

// Verifier enforces single-use, session/effect/op/resource/digest-bound capability tokens.
type Verifier struct {
	mu          sync.Mutex
	used        map[string]int64 // capID -> token expiry (ms); retained only for replay detection
	Now         func() int64
	ClockSkewMs int64
}

func NewVerifier() *Verifier {
	return &Verifier{
		used:        map[string]int64{},
		Now:         func() int64 { return time.Now().UnixMilli() },
		ClockSkewMs: 5000,
	}
}

func contains(list []string, target string) bool {
	for _, s := range list {
		if s == target {
			return true
		}
	}
	return false
}

func (v *Verifier) VerifyAndConsume(exp Expectation, tok *Token) error {
	if tok == nil {
		return &CheckError{Code: ErrDenied, Message: "capability token is required"}
	}
	if tok.CapID == "" || tok.SessionID == "" || tok.EffectKind == "" || tok.Preset == "" || tok.PolicyDigest == "" {
		return &CheckError{Code: ErrUnknown, Message: "malformed capability token: missing required string field"}
	}
	if len(tok.Ops) == 0 || len(tok.Resources) == 0 {
		return &CheckError{Code: ErrUnknown, Message: "malformed capability token: ops and resources must be non-empty"}
	}
	if tok.Turn < 1 || tok.Step < 1 {
		return &CheckError{Code: ErrUnknown, Message: "malformed capability token: turn and step must be >= 1"}
	}
	if tok.ExpiresAt <= tok.IssuedAt {
		return &CheckError{Code: ErrUnknown, Message: "malformed capability token: expiresAt must be after issuedAt"}
	}
	if tok.SessionID != exp.SessionID {
		return &CheckError{Code: ErrDenied, Message: "capability token belongs to another session"}
	}
	if tok.EffectKind != exp.EffectKind {
		return &CheckError{Code: ErrDenied, Message: "capability token effectKind mismatch"}
	}
	if !contains(tok.Ops, exp.Op) {
		return &CheckError{Code: ErrDenied, Message: fmt.Sprintf("capability token does not allow op %s", exp.Op)}
	}
	if !contains(tok.Resources, exp.Resource) {
		return &CheckError{Code: ErrDenied, Message: "capability token does not match requested resource"}
	}
	if exp.Write && !tok.Write {
		return &CheckError{Code: ErrDenied, Message: "capability token is read-only"}
	}
	if tok.Preset == "plan" && exp.Write {
		return &CheckError{Code: ErrDenied, Message: "plan preset forbids write effects"}
	}
	if exp.PolicyDigest != "" && tok.PolicyDigest != exp.PolicyDigest {
		return &CheckError{Code: ErrDenied, Message: "capability token policyDigest mismatch"}
	}
	now := v.Now()
	if now+v.ClockSkewMs < tok.IssuedAt {
		return &CheckError{Code: ErrDenied, Message: "capability token is issued in the future"}
	}
	if now >= tok.ExpiresAt {
		return &CheckError{Code: ErrDenied, Message: "capability token has expired"}
	}
	v.mu.Lock()
	defer v.mu.Unlock()
	if len(v.used) >= consumedPruneThreshold {
		for id, exp := range v.used {
			if now >= exp {
				delete(v.used, id)
			}
		}
	}
	if _, ok := v.used[tok.CapID]; ok {
		return &CheckError{Code: ErrReplayed, Message: "capability token was already consumed"}
	}
	v.used[tok.CapID] = tok.ExpiresAt
	return nil
}

func (v *Verifier) IsConsumed(capID string) bool {
	v.mu.Lock()
	defer v.mu.Unlock()
	exp, ok := v.used[capID]
	return ok && v.Now() < exp
}
