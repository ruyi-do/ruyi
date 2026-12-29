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
