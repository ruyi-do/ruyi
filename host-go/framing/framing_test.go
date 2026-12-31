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

func TestNdjsonEncodeLimitFinishAndReclaim(t *testing.T) {
	if _, err := EncodeFrame(map[string]any{"msg": "too-long-payload"}, 8); !errors.Is(err, ErrFrameTooLarge) {
		t.Fatalf("expected ErrFrameTooLarge from EncodeFrame, got %v", err)
	}
	dec := NewNdjsonDecoder(0)
	msgs, err := dec.Push([]byte("\n   \n{\"ok\":true}\n"))
	if err != nil || len(msgs) != 1 {
		t.Fatalf("expected 1 message skipping blanks, got %d err=%v", len(msgs), err)
	}
	if cap(dec.buf) != 0 {
		t.Fatalf("expected drained buffer to release backing array, cap=%d", cap(dec.buf))
	}
	if err := dec.Finish(); err != nil {
		t.Fatalf("expected clean Finish, got %v", err)
	}
	if _, err := dec.Push([]byte("{\"partial\":")); err != nil {
		t.Fatalf("unexpected Push error on partial frame: %v", err)
	}
	if err := dec.Finish(); !errors.Is(err, ErrFrameDecode) {
		t.Fatalf("expected ErrFrameDecode on trailing bytes, got %v", err)
	}
	dec2 := NewNdjsonDecoder(32)
	if _, err := dec2.Push(append(make([]byte, 40), '\n')); !errors.Is(err, ErrFrameTooLarge) {
		t.Fatalf("expected ErrFrameTooLarge on oversized line, got %v", err)
	}
	dec3 := NewNdjsonDecoder(16 * 1024)
	if _, err := dec3.Push(make([]byte, 8192)); err != nil {
		t.Fatalf("unexpected error buffering partial invalid frame: %v", err)
	}
	if _, err := dec3.Push([]byte("\n")); !errors.Is(err, ErrFrameDecode) {
		t.Fatalf("expected ErrFrameDecode on invalid buffered frame, got %v", err)
	}
	if cap(dec3.buf) != 0 {
		t.Fatalf("expected drained invalid buffer to release backing array, cap=%d", cap(dec3.buf))
	}
	// Multi-chunk invalid line followed by a valid line should return valid frame on next Push.
	dec4 := NewNdjsonDecoder(16 * 1024)
	if _, err := dec4.Push([]byte("bad")); err != nil {
		t.Fatal(err)
	}
	if _, err := dec4.Push([]byte("\n{\"n\":2}\n")); !errors.Is(err, ErrFrameDecode) {
		t.Fatalf("expected ErrFrameDecode, got %v", err)
	}
	msgs, err = dec4.Push(nil)
	if err != nil || len(msgs) != 1 || string(msgs[0]) != "{\"n\":2}" {
		t.Fatalf("expected recovery frame after invalid line, got msgs=%q err=%v", msgs, err)
	}
}

func BenchmarkNdjsonDecoder(b *testing.B) {
	frame, err := EncodeFrame(map[string]any{"jsonrpc": "2.0", "id": 1, "method": "log.append", "params": map[string]any{"ok": true}}, 0)
	if err != nil {
		b.Fatal(err)
	}
	var batch []byte
	for i := 0; i < 64; i++ {
		batch = append(batch, frame...)
	}
	dec := NewNdjsonDecoder(0)
	b.ReportAllocs()
	b.ResetTimer()
	for i := 0; i < b.N; i++ {
		msgs, err := dec.Push(batch)
		if err != nil || len(msgs) != 64 {
			b.Fatalf("unexpected decode: n=%d err=%v", len(msgs), err)
		}
	}
}
