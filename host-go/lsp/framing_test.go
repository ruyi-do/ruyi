package lsp

import (
	"errors"
	"strings"
	"testing"
)

func TestFrameDecoderByteSplitAndHeaderSpoofing(t *testing.T) {
	f1, err := EncodeFrame(map[string]any{"jsonrpc": "2.0", "id": 1, "result": map[string]string{"text": "你好世界"}})
	if err != nil {
		t.Fatalf("EncodeFrame failed: %v", err)
	}
	f2, _ := EncodeFrame(map[string]any{"jsonrpc": "2.0", "id": 2, "result": true})
	combined := append(f1, f2...)
	dec := &FrameDecoder{}
	var seen []string
	for i := 0; i < len(combined); i += 3 {
		end := i + 3
		if end > len(combined) {
			end = len(combined)
		}
		msgs, err := dec.Push(combined[i:end])
		if err != nil {
			t.Fatalf("Push failed: %v", err)
		}
		for _, m := range msgs {
			seen = append(seen, string(m))
		}
	}
	if len(seen) != 2 || !strings.Contains(seen[0], "你好世界") {
		t.Fatalf("unexpected frames: %v", seen)
	}
	bad := &FrameDecoder{}
	if _, err := bad.Push([]byte("X-Content-Length: 2\r\n\r\n{}")); !errors.Is(err, ErrMissingContentLength) {
		t.Fatalf("expected ErrMissingContentLength on spoofed header, got %v", err)
	}
}

func TestFrameDecoderErrorPathsAndReclaim(t *testing.T) {
	cases := []struct {
		name string
		data []byte
		want error
	}{
		{"header too large", make([]byte, MaxHeaderBytes+1), ErrHeaderTooLarge},
		{"length exceeds max", []byte("Content-Length: 999999999\r\n\r\n"), ErrInvalidContentLength},
		{"invalid json", []byte("Content-Length: 5\r\n\r\n{bad!"), ErrInvalidJSON},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			dec := &FrameDecoder{}
			if _, err := dec.Push(tc.data); !errors.Is(err, tc.want) {
				t.Fatalf("expected %v, got %v", tc.want, err)
			}
			if cap(dec.buf) != 0 {
				t.Fatalf("expected buffer reset on error, cap=%d", cap(dec.buf))
			}
		})
	}
	dec := &FrameDecoder{}
	frame, err := EncodeFrame(map[string]any{"ok": true})
	if err != nil {
		t.Fatalf("EncodeFrame failed: %v", err)
	}
	if msgs, err := dec.Push(frame); err != nil || len(msgs) != 1 {
		t.Fatalf("Push failed: %d err=%v", len(msgs), err)
	}
	if cap(dec.buf) != 0 {
		t.Fatalf("expected drained buffer to release backing array, cap=%d", cap(dec.buf))
	}
}

func TestFrameDecoderEdgeCases(t *testing.T) {
	dec := &FrameDecoder{}
	// Zero-length body fails JSON validation cleanly.
	if _, err := dec.Push([]byte("Content-Length: 0\r\n\r\n")); !errors.Is(err, ErrInvalidJSON) {
		t.Fatalf("expected ErrInvalidJSON on empty body, got %v", err)
	}
	// Negative length rejected.
	if _, err := dec.Push([]byte("Content-Length: -4\r\n\r\n")); !errors.Is(err, ErrMissingContentLength) {
		t.Fatalf("expected ErrMissingContentLength on negative length, got %v", err)
	}
}

func BenchmarkFrameDecoder(b *testing.B) {
	frame, err := EncodeFrame(map[string]any{"jsonrpc": "2.0", "id": 1, "result": map[string]string{"contents": "fn main()"}})
	if err != nil {
		b.Fatal(err)
	}
	var batch []byte
	for i := 0; i < 32; i++ {
		batch = append(batch, frame...)
	}
	b.ReportAllocs()
	b.ResetTimer()
	dec := &FrameDecoder{}
	for i := 0; i < b.N; i++ {
		msgs, err := dec.Push(batch)
		if err != nil || len(msgs) != 32 {
			b.Fatalf("unexpected decode: n=%d err=%v", len(msgs), err)
		}
	}
}
