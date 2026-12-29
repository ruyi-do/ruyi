// Package spec holds pure Go reference helpers for contract vectors
// (hard limits, wildcard matching, revert projection).
package spec

import (
	"math"
	"strings"
)

// Default and hard-limit table from spec §12.4.
const (
	SoftStepLimit              = 24
	HardStepLimit              = 64
	RepeatCallLimit            = 2
	RepeatFailureLimit         = 3
	NoProgressLimit            = 6
	MaxEhabiFrameBytes         = 16 * 1024 * 1024
	DefaultShellTimeoutMs      = 120_000
	MaxShellTimeoutMs          = 600_000
	MaxBackgroundJobsPerSession = 4
	MaxBackgroundOutputBytes   = 16 * 1024 * 1024
	SpillMaxLines              = 2000
	SpillMaxBytes              = 50 * 1024
	CompactionThresholdRatio   = 0.75
	SnapshotRetainSteps        = 20
	BlobGracePeriodMs          = 7 * 24 * 60 * 60 * 1000
	SessionBlobQuotaBytes      = 1024 * 1024 * 1024
	TotalBlobQuotaBytes        = 10 * 1024 * 1024 * 1024
	DefaultMaxConcurrentSessions = 4
	SSETransientBufferFrames   = 256
	DefaultMcpTimeoutMs        = 60_000
	InboxLongPollMaxMs         = 30_000
)

func ClampHardLimit(requested *float64, defaultValue, hardMax float64) float64 {
	candidate := defaultValue
	if requested != nil && !math.IsNaN(*requested) && !math.IsInf(*requested, 0) {
		candidate = *requested
	}
	return math.Max(1, math.Min(math.Floor(candidate), hardMax))
}

func IsShellWildcardAllowed(resource string) bool {
	return strings.TrimSpace(resource) != "*"
}

func IsWriteWildcardAllowed(resource string) bool {
	trimmed := strings.TrimSpace(resource)
	return trimmed != "*" && trimmed != "**" && !strings.Contains(trimmed, "**")
}

type RevertRange struct {
	TargetSeq    int
	CommittedSeq int
}

type RevertEventLike struct {
	Seq  int
	Type string
	Data map[string]any
}

func FoldRevertRanges(events []RevertEventLike) []RevertRange {
	staged := map[int]bool{}
	ranges := []RevertRange{}
	for _, event := range events {
		if event.Data == nil {
			continue
		}
		targetRaw, ok := event.Data["targetSeq"]
		if !ok {
			continue
		}
		targetFloat, ok := targetRaw.(float64)
		if !ok || targetFloat != math.Trunc(targetFloat) {
			continue
		}
		target := int(targetFloat)
		switch event.Type {
		case "revert/staged":
			staged[target] = true
		case "revert/committed":
			delete(staged, target)
			ranges = append(ranges, RevertRange{TargetSeq: target, CommittedSeq: event.Seq})
		case "revert/cancelled":
			delete(staged, target)
		}
	}
	return ranges
}

func IsHiddenByRevert(seq int, ranges []RevertRange) bool {
	for _, r := range ranges {
		if seq > r.TargetSeq && seq < r.CommittedSeq {
			return true
		}
	}
	return false
}

var conversationEventTypes = map[string]bool{
	"turn/start": true, "turn/end": true, "step/start": true, "step/end": true,
	"system/message": true, "user/message": true, "assistant/message": true,
	"assistant/attempt": true, "tool/call": true, "tool/result": true,
	"compaction/summary": true, "request/header": true, "request/context": true,
	"request/dispatch": true,
}

func IsConversationEventType(eventType string) bool {
	return conversationEventTypes[eventType]
}

func ProjectConversationEvents(events []RevertEventLike) []RevertEventLike {
	ranges := FoldRevertRanges(events)
	out := make([]RevertEventLike, 0, len(events))
	for _, event := range events {
		if IsConversationEventType(event.Type) && IsHiddenByRevert(event.Seq, ranges) {
			continue
		}
		out = append(out, event)
	}
	return out
}

func WildcardMatch(pattern, text string) bool {
	p := []rune(pattern)
	t := []rune(text)
	pi, ti := 0, 0
	star, starTi := -1, 0
	for ti < len(t) {
		if pi < len(p) && (p[pi] == '?' || p[pi] == t[ti]) {
			pi++
			ti++
		} else if pi < len(p) && p[pi] == '*' {
			star = pi
			starTi = ti
			pi++
		} else if star >= 0 {
			pi = star + 1
			starTi++
			ti = starTi
		} else {
			return false
		}
	}
	for pi < len(p) && p[pi] == '*' {
		pi++
	}
	return pi == len(p)
}

func PermissionRuleMatches(action, resource, patternAction, patternResource string) bool {
	return action == patternAction && WildcardMatch(patternResource, resource)
}
