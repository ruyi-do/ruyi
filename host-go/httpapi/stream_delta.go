package httpapi

import (
	"strings"
	"time"
)

type streamDelta struct {
	Type     string `json:"type"`
	EffectID string `json:"effectId,omitempty"`
	Text     string `json:"text"`
}

// streamDeltaCoalescer batches consecutive deltas of the same type and effect
// into a single frame, emitting at most once per flush window.
type streamDeltaCoalescer struct {
	pending    streamDelta
	buf        strings.Builder
	hasPending bool
	timer      *time.Timer
	timerArmed bool
	window     time.Duration
	emit       func(streamDelta)
}

func newStreamDeltaCoalescer(window time.Duration, emit func(streamDelta)) *streamDeltaCoalescer {
	timer := time.NewTimer(time.Hour)
	if !timer.Stop() {
		select {
		case <-timer.C:
		default:
		}
	}
	return &streamDeltaCoalescer{timer: timer, window: window, emit: emit}
}

func (c *streamDeltaCoalescer) close() {
	c.timer.Stop()
}

func (c *streamDeltaCoalescer) timerChannel() <-chan time.Time {
	return c.timer.C
}

func (c *streamDeltaCoalescer) stopTimer() {
	if !c.timerArmed {
		return
	}
	if !c.timer.Stop() {
		select {
		case <-c.timer.C:
		default:
		}
	}
	c.timerArmed = false
}

func (c *streamDeltaCoalescer) add(d streamDelta) {
	if c.hasPending && (c.pending.Type != d.Type || c.pending.EffectID != d.EffectID) {
		c.flush()
	}
	if !c.hasPending {
		c.pending = streamDelta{Type: d.Type, EffectID: d.EffectID}
		c.hasPending = true
		c.timer.Reset(c.window)
		c.timerArmed = true
	}
	c.buf.WriteString(d.Text)
}

func (c *streamDeltaCoalescer) timerFired() {
	c.timerArmed = false
	c.flush()
}

func (c *streamDeltaCoalescer) flush() {
	c.stopTimer()
	if !c.hasPending {
		return
	}
	c.pending.Text = c.buf.String()
	c.buf.Reset()
	c.hasPending = false
	c.emit(c.pending)
}
