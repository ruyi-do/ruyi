package framing

import (
	"errors"
	"testing"
)

func TestNdjsonRoundTripAndLimits(t *testing.T) {
	frame, err := EncodeFrame(map[string]any{"jsonrpc": "2.0", "id": 1}, 1024)
	if err != nil {
		t.Fatalf("EncodeFrame failed: %v", err)
	}
	dec := NewNdjsonDecoder(64)
	var seen int
	for i := 0; i < len(frame); i += 5 {
		end := i + 5
		if end > len(frame) {
			end = len(frame)
		}
		msgs, err := dec.Push(frame[i:end])
		if err != nil {
			t.Fatalf("Push failed: %v", err)
		}
		seen += len(msgs)
	}
	if seen != 1 {
		t.Fatalf("expected 1 message, got %d", seen)
	}
	if _, err := dec.Push([]byte("not-json\n")); !errors.Is(err, ErrFrameDecode) {
		t.Fatalf("expected ErrFrameDecode, got %v", err)
	}
	if _, err := dec.Push(make([]byte, 100)); !errors.Is(err, ErrFrameTooLarge) {
		t.Fatalf("expected ErrFrameTooLarge, got %v", err)
	}
}
