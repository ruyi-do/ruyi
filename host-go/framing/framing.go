package framing

import (
	"bytes"
	"encoding/json"
	"errors"
)

const DefaultMaxFrameBytes = 16 * 1024 * 1024

var (
	ErrFrameTooLarge = errors.New("FRAME_TOO_LARGE")
	ErrFrameDecode   = errors.New("FRAME_DECODE_ERROR")
)

// EncodeFrame serializes v as a single NDJSON line terminated by '\n'.
func EncodeFrame(v any, maxBytes int) ([]byte, error) {
	if maxBytes <= 0 {
		maxBytes = DefaultMaxFrameBytes
	}
	data, err := json.Marshal(v)
	if err != nil {
		return nil, err
	}
	if len(data) > maxBytes {
		return nil, ErrFrameTooLarge
	}
	return append(data, '\n'), nil
}

// NdjsonDecoder incrementally parses newline-delimited JSON frames with a byte cap.
type NdjsonDecoder struct {
	buf      []byte
	maxBytes int
}

func NewNdjsonDecoder(maxBytes int) *NdjsonDecoder {
	if maxBytes <= 0 {
		maxBytes = DefaultMaxFrameBytes
	}
	return &NdjsonDecoder{maxBytes: maxBytes}
}

func (d *NdjsonDecoder) Push(chunk []byte) ([]json.RawMessage, error) {
	var data []byte
	if len(d.buf) == 0 {
		data = chunk
	} else {
		d.buf = append(d.buf, chunk...)
		data = d.buf
	}
	var out []json.RawMessage
	for {
		idx := bytes.IndexByte(data, '\n')
		if idx < 0 {
			if len(data) > d.maxBytes {
				d.buf = nil
				return out, ErrFrameTooLarge
			}
			break
		}
		if idx > d.maxBytes {
			d.buf = nil
			return out, ErrFrameTooLarge
		}
		line := bytes.TrimSpace(data[:idx])
		data = data[idx+1:]
		if len(line) == 0 {
			continue
		}
		if !json.Valid(line) {
			if len(data) == 0 {
				d.buf = nil
			} else if len(d.buf) > 0 {
				rem := make([]byte, len(data))
				copy(rem, data)
				d.buf = rem
			} else {
				d.buf = append([]byte(nil), data...)
			}
			return out, ErrFrameDecode
		}
		cp := make([]byte, len(line))
		copy(cp, line)
		out = append(out, json.RawMessage(cp))
	}
	if len(data) == 0 {
		d.buf = nil
	} else if len(d.buf) == 0 {
		d.buf = append([]byte(nil), data...)
	} else {
		d.buf = data
		if cap(d.buf) > 4096 && len(d.buf)*4 < cap(d.buf) {
			rem := make([]byte, len(d.buf))
			copy(rem, d.buf)
			d.buf = rem
		}
	}
	return out, nil
}

// Finish verifies no incomplete trailing frame bytes remain after the last Push.
func (d *NdjsonDecoder) Finish() error {
	if len(bytes.TrimSpace(d.buf)) > 0 {
		return ErrFrameDecode
	}
	return nil
}
