package lsp

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"regexp"
	"strconv"
)

const (
	MaxHeaderBytes = 64 * 1024
	MaxFrameBytes  = 16 * 1024 * 1024
)

// Line-anchored Content-Length matcher prevents X-Content-Length spoofing.
var contentLengthRe = regexp.MustCompile(`(?im)^content-length:\s*(\d+)\s*$`)

var (
	ErrMissingContentLength = errors.New("LSP frame missing Content-Length header")
	ErrInvalidContentLength = errors.New("LSP invalid Content-Length")
	ErrHeaderTooLarge       = errors.New("LSP header exceeds 64 KiB")
	ErrInvalidJSON          = errors.New("LSP frame contains invalid JSON")
)

func EncodeFrame(payload any) ([]byte, error) {
	body, err := json.Marshal(payload)
	if err != nil {
		return nil, err
	}
	header := fmt.Sprintf("Content-Length: %d\r\n\r\n", len(body))
	out := make([]byte, 0, len(header)+len(body))
	out = append(out, header...)
	out = append(out, body...)
	return out, nil
}

type FrameDecoder struct {
	buf []byte
}

func (d *FrameDecoder) Push(chunk []byte) ([]json.RawMessage, error) {
	d.buf = append(d.buf, chunk...)
	var out []json.RawMessage
	for {
		headerEnd := bytes.Index(d.buf, []byte("\r\n\r\n"))
		if headerEnd < 0 {
			if len(d.buf) > MaxHeaderBytes {
				d.buf = nil
				return out, ErrHeaderTooLarge
			}
			break
		}
		headerText := string(d.buf[:headerEnd])
		m := contentLengthRe.FindStringSubmatch(headerText)
		if len(m) < 2 {
			d.buf = nil
			return out, ErrMissingContentLength
		}
		length, err := strconv.Atoi(m[1])
		if err != nil || length < 0 || length > MaxFrameBytes {
			d.buf = nil
			return out, ErrInvalidContentLength
		}
		bodyStart := headerEnd + 4
		frameEnd := bodyStart + length
		if len(d.buf) < frameEnd {
			break
		}
		body := d.buf[bodyStart:frameEnd]
		if !json.Valid(body) {
			d.buf = nil
			return out, ErrInvalidJSON
		}
		cp := make([]byte, len(body))
		copy(cp, body)
		out = append(out, json.RawMessage(cp))
		d.buf = d.buf[frameEnd:]
	}
	if len(d.buf) == 0 {
		d.buf = nil
	} else if cap(d.buf) > 4096 && len(d.buf)*4 < cap(d.buf) {
		rem := make([]byte, len(d.buf))
		copy(rem, d.buf)
		d.buf = rem
	}
	return out, nil
}
