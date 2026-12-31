package provider

import (
	"net/http"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"
)

const (
	DefaultCircuitThreshold   = 3
	DefaultCircuitCooldownSec = 30
	DefaultInitialBackoffMs   = 250
	DefaultMaxBackoffMs       = 15000
)

// RoutingConfig configures retry backoff, fallback model chains, and circuit
// breaker behavior for LLM calls.
type RoutingConfig struct {
	Fallbacks          map[string][]string `json:"fallbacks,omitempty"`
	MaxRetries         int                 `json:"maxRetries,omitempty"`
	InitialBackoffMs   int                 `json:"initialBackoffMs,omitempty"`
	MaxBackoffMs       int                 `json:"maxBackoffMs,omitempty"`
	CircuitThreshold   int                 `json:"circuitThreshold,omitempty"`
	CircuitCooldownSec int                 `json:"circuitCooldownSec,omitempty"`
}

func (c RoutingConfig) normalized() RoutingConfig {
	out := RoutingConfig{
		MaxRetries:         c.MaxRetries,
		InitialBackoffMs:   c.InitialBackoffMs,
		MaxBackoffMs:       c.MaxBackoffMs,
		CircuitThreshold:   c.CircuitThreshold,
		CircuitCooldownSec: c.CircuitCooldownSec,
	}
	if out.MaxRetries < 0 {
		out.MaxRetries = 0
	}
	if out.InitialBackoffMs <= 0 {
		out.InitialBackoffMs = DefaultInitialBackoffMs
	}
	if out.MaxBackoffMs <= 0 {
		out.MaxBackoffMs = DefaultMaxBackoffMs
	}
	if out.MaxBackoffMs < out.InitialBackoffMs {
		out.MaxBackoffMs = out.InitialBackoffMs
	}
	if out.CircuitThreshold <= 0 {
		out.CircuitThreshold = DefaultCircuitThreshold
	}
	if out.CircuitCooldownSec <= 0 {
		out.CircuitCooldownSec = DefaultCircuitCooldownSec
	}
	if len(c.Fallbacks) > 0 {
		out.Fallbacks = make(map[string][]string, len(c.Fallbacks))
		for k, list := range c.Fallbacks {
			key := strings.TrimSpace(k)
			if key == "" {
				continue
			}
			var cleaned []string
			for _, item := range list {
				if m := strings.TrimSpace(item); m != "" {
					cleaned = append(cleaned, m)
				}
			}
			if len(cleaned) > 0 {
				out.Fallbacks[key] = cleaned
			}
		}
	}
	return out
}

// ModelHealth is a snapshot of one provider/model pair's circuit state and stats.
type ModelHealth struct {
	ModelRef            string     `json:"modelRef"`
	ProviderID          string     `json:"providerId"`
	ModelID             string     `json:"modelId"`
	State               string     `json:"state"`
	ConsecutiveFailures int        `json:"consecutiveFailures"`
	TotalSuccesses      int        `json:"totalSuccesses"`
	TotalFailures       int        `json:"totalFailures"`
	LastErrorCode       string     `json:"lastErrorCode,omitempty"`
	LastError           string     `json:"lastError,omitempty"`
	LastStatusCode      int        `json:"lastStatusCode,omitempty"`
	LastSuccessAt       *time.Time `json:"lastSuccessAt,omitempty"`
	LastFailureAt       *time.Time `json:"lastFailureAt,omitempty"`
	OpenUntil           *time.Time `json:"openUntil,omitempty"`
}

// HealthTracker maintains per-model failure counters and a simple closed ->
// open -> half-open circuit breaker.
type HealthTracker struct {
	mu        sync.Mutex
	threshold int
	cooldown  time.Duration
	now       func() time.Time
	entries   map[string]*healthEntry
}

type healthEntry struct {
	modelRef            string
	consecutiveFailures int
	totalSuccesses      int
	totalFailures       int
	state               string
	lastErrorCode       string
	lastError           string
	lastStatusCode      int
	lastSuccessAt       time.Time
	lastFailureAt       time.Time
	openUntil           time.Time
}

func NewHealthTracker(threshold int, cooldown time.Duration) *HealthTracker {
	if threshold <= 0 {
		threshold = DefaultCircuitThreshold
	}
	if cooldown <= 0 {
		cooldown = time.Duration(DefaultCircuitCooldownSec) * time.Second
	}
	return &HealthTracker{
		threshold: threshold,
		cooldown:  cooldown,
		now:       time.Now,
		entries:   map[string]*healthEntry{},
	}
}

func (h *HealthTracker) Configure(threshold int, cooldown time.Duration) {
	if h == nil {
		return
	}
	h.mu.Lock()
	defer h.mu.Unlock()
	if threshold > 0 {
		h.threshold = threshold
	}
	if cooldown > 0 {
		h.cooldown = cooldown
	}
}

func (h *HealthTracker) entryLocked(modelRef string) *healthEntry {
	e, ok := h.entries[modelRef]
	if !ok {
		e = &healthEntry{
			modelRef: modelRef,
			state:    "closed",
		}
		h.entries[modelRef] = e
	}
	return e
}

// Allow reports whether a request to modelRef should be attempted now.
func (h *HealthTracker) Allow(modelRef string) bool {
	if h == nil {
		return true
	}
	h.mu.Lock()
	defer h.mu.Unlock()
	e, ok := h.entries[modelRef]
	if !ok {
		return true
	}
	if e.state == "open" {
		if h.now().Before(e.openUntil) {
			return false
		}
		e.state = "half-open"
		return true
	}
	return true
}

func (h *HealthTracker) RecordSuccess(modelRef string) {
	if h == nil {
		return
	}
	h.mu.Lock()
	defer h.mu.Unlock()
	e := h.entryLocked(modelRef)
	e.consecutiveFailures = 0
	e.totalSuccesses++
	e.state = "closed"
	e.openUntil = time.Time{}
	e.lastSuccessAt = h.now()
}

func (h *HealthTracker) RecordFailure(modelRef, code string, statusCode int, errMsg string) {
	if h == nil {
		return
	}
	h.mu.Lock()
	defer h.mu.Unlock()
	e := h.entryLocked(modelRef)
	e.totalFailures++
	e.lastErrorCode = code
	e.lastStatusCode = statusCode
	e.lastError = errMsg
	e.lastFailureAt = h.now()
	if !IsRetryableFailure(code, statusCode) {
		return
	}
	e.consecutiveFailures++
	if e.state == "half-open" || e.consecutiveFailures >= h.threshold {
		e.state = "open"
		e.openUntil = e.lastFailureAt.Add(h.cooldown)
	}
}

func (h *HealthTracker) Snapshot() []ModelHealth {
	if h == nil {
		return nil
	}
	h.mu.Lock()
	defer h.mu.Unlock()
	now := h.now()
	out := make([]ModelHealth, 0, len(h.entries))
	for _, e := range h.entries {
		parsed := ParseModelRef(e.modelRef, "deepseek")
		state := e.state
		if state == "open" && !now.Before(e.openUntil) {
			state = "half-open"
		}
		item := ModelHealth{
			ModelRef:            e.modelRef,
			ProviderID:          parsed.ProviderID,
			ModelID:             parsed.ModelID,
			State:               state,
			ConsecutiveFailures: e.consecutiveFailures,
			TotalSuccesses:      e.totalSuccesses,
			TotalFailures:       e.totalFailures,
			LastErrorCode:       e.lastErrorCode,
			LastError:           e.lastError,
			LastStatusCode:      e.lastStatusCode,
		}
		if !e.lastSuccessAt.IsZero() {
			t := e.lastSuccessAt
			item.LastSuccessAt = &t
		}
		if !e.lastFailureAt.IsZero() {
			t := e.lastFailureAt
			item.LastFailureAt = &t
		}
		if !e.openUntil.IsZero() && state == "open" {
			t := e.openUntil
			item.OpenUntil = &t
		}
		out = append(out, item)
	}
	sort.Slice(out, func(i, j int) bool { return out[i].ModelRef < out[j].ModelRef })
	return out
}

func (h *HealthTracker) Reset() {
	if h == nil {
		return
	}
	h.mu.Lock()
	defer h.mu.Unlock()
	h.entries = map[string]*healthEntry{}
}

// ParseRetryAfter parses an HTTP Retry-After header (seconds or HTTP-date).
func ParseRetryAfter(val string, now time.Time) (time.Duration, bool) {
	s := strings.TrimSpace(val)
	if s == "" {
		return 0, false
	}
	if secs, err := strconv.Atoi(s); err == nil {
		if secs <= 0 {
			return 0, true
		}
		return time.Duration(secs) * time.Second, true
	}
	if ts, err := http.ParseTime(s); err == nil {
		d := ts.Sub(now)
		if d < 0 {
			return 0, true
		}
		return d, true
	}
	return 0, false
}

// BackoffDelay computes the retry wait duration for the given zero-based attempt.
// If retryAfter is valid, it takes precedence (clamped to maxDelay).
func BackoffDelay(attempt int, initial, maxDelay time.Duration, retryAfter string, now time.Time) time.Duration {
	if maxDelay <= 0 {
		maxDelay = time.Duration(DefaultMaxBackoffMs) * time.Millisecond
	}
	if initial <= 0 {
		initial = time.Duration(DefaultInitialBackoffMs) * time.Millisecond
	}
	if d, ok := ParseRetryAfter(retryAfter, now); ok {
		if d > maxDelay {
			return maxDelay
		}
		return d
	}
	d := initial
	for i := 0; i < attempt; i++ {
		if d >= maxDelay/2 {
			return maxDelay
		}
		d *= 2
	}
	if d > maxDelay {
		return maxDelay
	}
	return d
}

// IsRetryableFailure reports whether a failure code/status is transient and
// safe to retry with backoff.
func IsRetryableFailure(code string, statusCode int) bool {
	switch code {
	case "RATE_LIMITED", "TIMEOUT", "TRANSPORT":
		return true
	}
	switch statusCode {
	case http.StatusTooManyRequests, http.StatusInternalServerError, http.StatusBadGateway, http.StatusServiceUnavailable, http.StatusGatewayTimeout:
		return true
	}
	return false
}

// IsFallbackableFailure reports whether a failure should advance to the next
// configured fallback model in the routing chain.
func IsFallbackableFailure(code string, statusCode int) bool {
	if IsRetryableFailure(code, statusCode) {
		return true
	}
	switch code {
	case "AUTH", "PROVIDER_UNAVAILABLE", "EMPTY_RESPONSE":
		return true
	}
	return false
}
