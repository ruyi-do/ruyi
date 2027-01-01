package ehabi

import (
	"bytes"
	"compress/lzw"
	"compress/zlib"
	"context"
	"encoding/ascii85"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
	"unicode/utf16"

	"ruyi.local/host/capability"
	"ruyi.local/host/eventstore"
	"ruyi.local/host/workspace"
)

func zlibPDF(t *testing.T, data []byte) []byte {
	t.Helper()
	var buf bytes.Buffer
	w := zlib.NewWriter(&buf)
	if _, err := w.Write(data); err != nil {
		t.Fatal(err)
	}
	if err := w.Close(); err != nil {
		t.Fatal(err)
	}
	return buf.Bytes()
}

func ascii85PDF(t *testing.T, data []byte) []byte {
	t.Helper()
	buf := make([]byte, ascii85.MaxEncodedLen(len(data)))
	n := ascii85.Encode(buf, data)
	return append(buf[:n], '~', '>')
}

// lzwPDF encodes data with the PDF/TIFF LZW flavor used by the decoder tests.
func lzwPDF(t *testing.T, data []byte, earlyChange bool) []byte {
	t.Helper()
	early := 0
	if earlyChange {
		early = 1
	}
	var out []byte
	bitBuf := 0
	bitCount := 0
	width := 9
	writeCode := func(code int) {
		bitBuf = (bitBuf << width) | code
		bitCount += width
		for bitCount >= 8 {
			out = append(out, byte(bitBuf>>(bitCount-8)))
			bitCount -= 8
		}
	}
	table := map[string]int{}
	nextCode := 258
	writeCode(256)
	codeOf := func(seq []byte) int {
		if len(seq) == 1 {
			return int(seq[0])
		}
		return table[string(seq)]
	}
	if len(data) > 0 {
		w := []byte{data[0]}
		for i := 1; i < len(data); i++ {
			cand := make([]byte, 0, len(w)+1)
			cand = append(cand, w...)
			cand = append(cand, data[i])
			if _, ok := table[string(cand)]; ok || len(cand) == 1 {
				w = cand
				continue
			}
			writeCode(codeOf(w))
			if nextCode < 4096 {
				table[string(cand)] = nextCode
				nextCode++
				// The encoder is one dictionary entry ahead of the decoder,
				// so it widens one code later than the decoder's threshold.
				if width < 12 && nextCode+early > (1<<width) {
					width++
				}
			} else {
				writeCode(256)
				table = map[string]int{}
				nextCode = 258
				width = 9
			}
			w = []byte{data[i]}
		}
		writeCode(codeOf(w))
	}
	writeCode(257)
	if bitCount > 0 {
		out = append(out, byte(bitBuf<<(8-bitCount)))
	}
	return out
}

func utf16BEHexPDF(s string) string {
	var b strings.Builder
	b.WriteString("FEFF")
	for _, u := range utf16.Encode([]rune(s)) {
		fmt.Fprintf(&b, "%04X", u)
	}
	return b.String()
}

// buildPDF builds a minimal valid-shape PDF whose page content stream is the
// supplied bytes. filter is inserted verbatim in the stream dictionary, and
// trailerExtra is appended to the trailer dictionary.
func buildPDF(stream []byte, filter, trailerExtra string) []byte {
	var b bytes.Buffer
	b.WriteString("%PDF-1.4\n")
	b.WriteString("1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n")
	b.WriteString("2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n")
	b.WriteString("3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R >>\nendobj\n")
	fmt.Fprintf(&b, "4 0 obj\n<< /Length %d", len(stream))
	if filter != "" {
		b.WriteByte(' ')
		b.WriteString(filter)
	}
	b.WriteString(" >>\nstream\n")
	b.Write(stream)
	b.WriteString("\nendstream\nendobj\n")
	b.WriteString("trailer\n<< /Root 1 0 R /Size 5")
	if trailerExtra != "" {
		b.WriteByte(' ')
		b.WriteString(trailerExtra)
	}
	b.WriteString(" >>\n%%EOF\n")
	return b.Bytes()
}

func pdfErrorCode(err error) string {
	var pe *PDFError
	if errors.As(err, &pe) {
		return pe.Code
	}
	return ""
}

func TestExtractPDFTextUncompressed(t *testing.T) {
	pdf := buildPDF([]byte("BT /F1 12 Tf 72 720 Td (Hello PDF) Tj ET"), "", "")
	got, err := ExtractPDFText(pdf)
	if err != nil {
		t.Fatalf("ExtractPDFText: %v", err)
	}
	if got != "Hello PDF" {
		t.Fatalf("text = %q, want %q", got, "Hello PDF")
	}
}

func TestExtractPDFTextTJArrayAndLines(t *testing.T) {
	stream := "BT /F1 12 Tf 72 720 Td [(Hello) -250 (World)] TJ 0 -14 Td [(Second) -250 (line)] TJ ET"
	got, err := ExtractPDFText(buildPDF([]byte(stream), "", ""))
	if err != nil {
		t.Fatalf("ExtractPDFText: %v", err)
	}
	if got != "Hello World\nSecond line" {
		t.Fatalf("text = %q, want %q", got, "Hello World\nSecond line")
	}
}

func TestExtractPDFTextFlateAndFilterChains(t *testing.T) {
	plain := []byte("BT (Compressed PDF text) Tj ET")
	cases := []struct {
		name   string
		stream []byte
		filter string
		want   string
	}{
		{
			name:   "flate",
			stream: zlibPDF(t, plain),
			filter: "/Filter /FlateDecode",
			want:   "Compressed PDF text",
		},
		{
			name:   "ascii85_flate",
			stream: ascii85PDF(t, zlibPDF(t, plain)),
			filter: "/Filter [/ASCII85Decode /FlateDecode]",
			want:   "Compressed PDF text",
		},
		{
			name:   "hex_flate",
			stream: append([]byte(hex.EncodeToString(zlibPDF(t, plain))), '>'),
			filter: "/Filter [/ASCIIHexDecode /FlateDecode]",
			want:   "Compressed PDF text",
		},
		{
			name:   "lzw",
			stream: lzwPDF(t, plain, true),
			filter: "/Filter /LZWDecode",
			want:   "Compressed PDF text",
		},
		{
			name:   "ascii85_lzw",
			stream: ascii85PDF(t, lzwPDF(t, plain, true)),
			filter: "/Filter [/ASCII85Decode /LZWDecode]",
			want:   "Compressed PDF text",
		},
		{
			name:   "lzw_early_change_0",
			stream: lzwPDF(t, plain, false),
			filter: "/Filter /LZWDecode /DecodeParms << /EarlyChange 0 >>",
			want:   "Compressed PDF text",
		},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			got, err := ExtractPDFText(buildPDF(tc.stream, tc.filter, ""))
			if err != nil {
				t.Fatalf("ExtractPDFText: %v", err)
			}
			if got != tc.want {
				t.Fatalf("text = %q, want %q", got, tc.want)
			}
		})
	}
}

func TestExtractPDFTextLZWGrowsCodeWidth(t *testing.T) {
	text := strings.Repeat("abcdefghijklmnopqrstuvwxyz0123456789 ", 40)
	stream := lzwPDF(t, []byte("BT ("+text+") Tj ET"), true)
	got, err := ExtractPDFText(buildPDF(stream, "/Filter /LZWDecode", ""))
	if err != nil {
		t.Fatalf("ExtractPDFText LZW: %v", err)
	}
	if want := strings.TrimSpace(text); got != want {
		t.Fatalf("LZW text length = %d, want %d", len(got), len(want))
	}
}

func lzwTestBytes(n int) []byte {
	data := make([]byte, n)
	x := uint32(1)
	for i := range data {
		x ^= x << 13
		x ^= x >> 17
		x ^= x << 5
		data[i] = byte(x)
	}
	return data
}

func TestDecodePDFLZWMatchesIndependentEncoders(t *testing.T) {
	// Produced by Pillow 12.2.0 TIFF LZW (EarlyChange=1) for a 420-byte
	// grayscale row; it crosses the 9-to-10-bit code width boundary.
	const (
		pillowRaw = "AGHCI4XnRbAQcd4zlPV53T2R8W2KNFHuC5g8IJcc4EUut1zMcRlFrRlx9xCpwhv0TNGPIdtw+" +
			"UKiB5E9JZF5+ofUOY7TaPtt34071IHhcotYKrwyL5/QQJFi83HjUYcxI5Bc7XrHCN6sA7e7KFWCT+l2wn" +
			"KHffN3zAHaqyA6hz83r6gRWpBZ4mr2fsJ54mfsTedg8wfDf/tw9X/8cfZKAk7zeeZn4GXqfvh+/H7AIK6vM" +
			"DGysjbBh8ECz4zFGcaMzgDGfM4DwJ3aF82fWRNx9n8AWJ1GCDa8ph3mb/hxCkOIQDgwqKFW/pCpPizWgP0J" +
			"1qOoPQLEiPxgHEiFxRLjfIlZLS5c7V4PwJHvYBBAsKBQ9E2eqzgZbeCSxCofxHGrOAXwnKgsD/idsssc8V6w" +
			"rkT+F8CWb8gRO8Fv5k4zFF6DqHwCKFKMascRbsughdt9AiJG95Sx0g4vz2+PzG4cPV7/oEHjEjLWdpO8XQkqV" +
			"/Ofs9dYPRJ3zKllNu4KIt5njJxJLhd/J89ijJV+xyB5L9lzqYd50vMIIfpPo4e8Utglch8s"
		pillowStrip = "gAAMLCEaFc5FWAQOLeGaUep5bo9SLxNqKGhRdwLTA8ECXDjgIouW5cZhxDJFVoZOL3CCpYQbehMaKPELb" +
			"OD5ISiA6RHolSJ5fSHag5RzTND7NrfRo7aiBcJyRZYFS8GQvT7QICRMTzOLjKKHGIjSBcdp6Y4IbysAa3XYoK" +
			"qCJ7pOzCOSHPrzO7MALaVYgHSHH43V6oCJaSBZcRqex+YR5cRndhNc5geYHYZ/fZwep/fhxexKAROeZ5cxncB" +
			"ldR+fB+fh+YAgVyvGAxWSyGzBQ7BATPRjFDLGRjOADGPjOAbATraC7NT5ZCeeP4ALCdIwIGy8UwdcxvfBxBRDR" +
			"BAHAwVChKz+SCpHwsayAfoJayjVA9ATERD8MAcJCFYoScY+ESLIWhcsgvAeYBIneMAICAWBQCgegmk8VYcAyNp" +
			"wEkYgVA+Yg4woAp4E4VAWAefBOlkZYOHiLxYFcIh/AuYBLDeZAIh2YI3nMJwZgoLxBlQPgBBQKRGDUY4IjcZZ" +
			"QEKbY+gEEQjHuShYmkBwXmeN5HmYNwOB6Lx/lAIJxgkGRrDsSZeC6BIVCueZPlma4sB6CS8lSMobHcBQRG8M5" +
			"GE4JIXAuP4TmeMRGEqPxjhAPIXmyOZUkOPJpHmBAQn0J5RkOXgpGwEo5A+FiAg="
	)
	raw, err := base64.StdEncoding.DecodeString(pillowRaw)
	if err != nil {
		t.Fatal(err)
	}
	strip, err := base64.StdEncoding.DecodeString(pillowStrip)
	if err != nil {
		t.Fatal(err)
	}
	got, err := decodePDFLZW(strip, true)
	if err != nil {
		t.Fatalf("decode pillow fixture: %v", err)
	}
	if !bytes.Equal(got, raw) {
		t.Fatalf("decoded %d bytes, want %d", len(got), len(raw))
	}

	big := lzwTestBytes(30000)
	var std bytes.Buffer
	zw := lzw.NewWriter(&std, lzw.MSB, 8)
	if _, err := zw.Write(big); err != nil {
		t.Fatal(err)
	}
	if err := zw.Close(); err != nil {
		t.Fatal(err)
	}
	got, err = decodePDFLZW(std.Bytes(), false)
	if err != nil {
		t.Fatalf("decode compress/lzw stream: %v", err)
	}
	if !bytes.Equal(got, big) {
		t.Fatalf("decoded %d bytes, want %d", len(got), len(big))
	}

	for _, early := range []bool{true, false} {
		encoded := lzwPDF(t, big, early)
		got, err = decodePDFLZW(encoded, early)
		if err != nil {
			t.Fatalf("early=%v: %v", early, err)
		}
		if !bytes.Equal(got, big) {
			t.Fatalf("early=%v: decoded %d bytes, want %d", early, len(got), len(big))
		}
	}
}

func TestExtractPDFTextHexUTF16AndLiteralEscapes(t *testing.T) {
	hexContent := "BT <" + utf16BEHexPDF("Hello 你好") + "> Tj ET"
	got, err := ExtractPDFText(buildPDF([]byte(hexContent), "", ""))
	if err != nil {
		t.Fatalf("ExtractPDFText UTF-16: %v", err)
	}
	if got != "Hello 你好" {
		t.Fatalf("UTF-16 text = %q, want %q", got, "Hello 你好")
	}

	escapeContent := "BT (a \\(b\\) c \\\\ d \\101) Tj ET"
	got, err = ExtractPDFText(buildPDF([]byte(escapeContent), "", ""))
	if err != nil {
		t.Fatalf("ExtractPDFText escapes: %v", err)
	}
	if got != "a (b) c \\ d A" {
		t.Fatalf("escaped text = %q, want %q", got, "a (b) c \\ d A")
	}

	latin1Content := "BT (caf\\351) Tj ET"
	got, err = ExtractPDFText(buildPDF([]byte(latin1Content), "", ""))
	if err != nil {
		t.Fatalf("ExtractPDFText PDFDoc: %v", err)
	}
	if got != "café" {
		t.Fatalf("PDFDoc text = %q, want %q", got, "café")
	}
}

func TestExtractPDFTextQuoteOperators(t *testing.T) {
	stream := "BT (First) Tj (Second) ' 1 1 (Third) \" ET"
	got, err := ExtractPDFText(buildPDF([]byte(stream), "", ""))
	if err != nil {
		t.Fatalf("ExtractPDFText: %v", err)
	}
	if got != "First\nSecond\nThird" {
		t.Fatalf("text = %q, want %q", got, "First\nSecond\nThird")
	}
}

func TestExtractPDFTextErrors(t *testing.T) {
	cases := []struct {
		name     string
		data     []byte
		wantCode string
	}{
		{name: "empty", data: nil, wantCode: "PDF_INVALID"},
		{name: "not_pdf", data: []byte("not a pdf"), wantCode: "PDF_INVALID"},
		{name: "no_objects", data: []byte("%PDF-1.4\nnot really"), wantCode: "PDF_INVALID"},
		{name: "encrypted", data: buildPDF([]byte("BT (secret) Tj ET"), "", "/Encrypt 9 0 R"), wantCode: "PDF_UNSUPPORTED"},
		{name: "unsupported_filter", data: buildPDF([]byte("gibberish"), "/Filter /DCTDecode", ""), wantCode: "PDF_UNSUPPORTED"},
		{name: "corrupt_lzw", data: buildPDF([]byte{0xff, 0xff, 0xff, 0xff}, "/Filter /LZWDecode", ""), wantCode: "PDF_INVALID"},
		{name: "too_large", data: make([]byte, MaxPDFFileBytes+1), wantCode: "PDF_TOO_LARGE"},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			_, err := ExtractPDFText(tc.data)
			if err == nil {
				t.Fatalf("expected error %s, got nil", tc.wantCode)
			}
			if code := pdfErrorCode(err); code != tc.wantCode {
				t.Fatalf("error code = %q, want %q (err=%v)", code, tc.wantCode, err)
			}
			if !strings.Contains(err.Error(), tc.wantCode) {
				t.Fatalf("error text %q should carry code %q", err.Error(), tc.wantCode)
			}
		})
	}
}

func TestExtractPDFTextNoTextReturnsEmpty(t *testing.T) {
	pdf := buildPDF([]byte("0 0 m 100 100 l S"), "", "")
	got, err := ExtractPDFText(pdf)
	if err != nil {
		t.Fatalf("ExtractPDFText: %v", err)
	}
	if got != "" {
		t.Fatalf("text = %q, want empty", got)
	}
}

func TestExtractPDFTextTruncatesAtCap(t *testing.T) {
	big := strings.Repeat("A", MaxPDFTextBytes+5000)
	stream := "BT (" + big + ") Tj ET"
	text, truncated, err := extractPDFText(buildPDF([]byte(stream), "", ""))
	if err != nil {
		t.Fatalf("extractPDFText: %v", err)
	}
	if !truncated {
		t.Fatal("expected truncated=true")
	}
	if len(text) > MaxPDFTextBytes-len(pdfTruncatedMarker) {
		t.Fatalf("truncated text len = %d, want <= %d", len(text), MaxPDFTextBytes-len(pdfTruncatedMarker))
	}
	if len(text) == 0 {
		t.Fatal("expected some extracted text before truncation")
	}
}

type pdfTestHarness struct {
	srv    *Server
	ctx    context.Context
	root   string
	digest string
	store  *eventstore.Store
}

func newPDFTestHarness(t *testing.T, mode string, fixtures *FixtureStore) *pdfTestHarness {
	t.Helper()
	rootDir := t.TempDir()
	root, err := filepath.EvalSymlinks(rootDir)
	if err != nil {
		t.Fatal(err)
	}
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { store.Close() })
	srv := NewServer(Options{Store: store, WorkspaceRoots: []string{root}, Mode: mode, Fixtures: fixtures})
	ctx := context.Background()
	initRaw, _ := json.Marshal(map[string]any{
		"jsonrpc": "2.0", "id": 1, "method": "ehabi.initialize",
		"params": map[string]any{"protocolVersion": "1", "sessionId": "ses_pdf"},
	})
	resp := srv.Handle(ctx, initRaw)
	if resp == nil || resp.Error != nil {
		t.Fatalf("initialize failed: %+v", resp)
	}
	result, ok := resp.Result.(map[string]any)
	if !ok {
		t.Fatalf("unexpected initialize result: %+v", resp.Result)
	}
	digest, _ := result["policyDigest"].(string)
	if digest == "" {
		t.Fatalf("initialize returned empty digest: %+v", result)
	}
	return &pdfTestHarness{srv: srv, ctx: ctx, root: root, digest: digest, store: store}
}

func (h *pdfTestHarness) token(capID, resource string) *capability.Token {
	now := time.Now().UnixMilli()
	return &capability.Token{
		CapID: capID, SessionID: "ses_pdf", Turn: 1, Step: 1,
		EffectKind: "FsRead", Ops: []string{"read"}, Resources: []string{resource},
		Write: false, Preset: "build", PolicyDigest: h.digest, IssuedAt: now, ExpiresAt: now + 60000,
	}
}

func (h *pdfTestHarness) read(t *testing.T, id int, relPath, callID string) map[string]any {
	t.Helper()
	params := map[string]any{
		"path":  relPath,
		"token": h.token(fmt.Sprintf("cap_pdf_%d", id), filepath.Join(h.root, relPath)),
	}
	if callID != "" {
		params["callId"] = callID
	}
	raw, err := json.Marshal(params)
	if err != nil {
		t.Fatal(err)
	}
	req, err := json.Marshal(map[string]any{"jsonrpc": "2.0", "id": id, "method": "fs.read", "params": json.RawMessage(raw)})
	if err != nil {
		t.Fatal(err)
	}
	resp := h.srv.Handle(h.ctx, req)
	if resp == nil || resp.Error != nil {
		t.Fatalf("unexpected rpc error: %+v", resp)
	}
	m, ok := resp.Result.(map[string]any)
	if !ok {
		t.Fatalf("unexpected result: %+v", resp.Result)
	}
	return m
}

func TestHandleFsReadPDFExtractsTextAndHash(t *testing.T) {
	h := newPDFTestHarness(t, ModeReal, NewFixtureStore())
	pdf := buildPDF([]byte("BT (Hello PDF) Tj ET"), "", "")
	target := filepath.Join(h.root, "Doc.PDF")
	if err := os.WriteFile(target, pdf, 0o644); err != nil {
		t.Fatal(err)
	}
	res := h.read(t, 2, "Doc.PDF", "call_pdf_read")
	if res["ok"] != true {
		t.Fatalf("PDF read failed: %+v", res)
	}
	if res["pdf"] != true || res["truncated"] != false {
		t.Fatalf("pdf/truncated flags mismatch: %+v", res)
	}
	if res["content"] != "Hello PDF" {
		t.Fatalf("content = %q, want %q", res["content"], "Hello PDF")
	}
	wantHash := workspace.SHA256Bytes(pdf)
	if res["contentHash"] != wantHash || res["size"] != len(pdf) {
		t.Fatalf("size/hash mismatch: %+v want hash %s size %d", res, wantHash, len(pdf))
	}
	if res["path"] != target {
		t.Fatalf("path = %v, want %s", res["path"], target)
	}
	obsHash, found, err := h.store.LatestFsObservedHash("ses_pdf", target)
	if err != nil || !found || obsHash != wantHash {
		t.Fatalf("fs/observed = (%q, %v, %v), want %q", obsHash, found, err, wantHash)
	}
}

func TestHandleFsReadPDFTruncatedAndErrors(t *testing.T) {
	h := newPDFTestHarness(t, ModeReal, NewFixtureStore())
	bigText := strings.Repeat("B", MaxPDFTextBytes+1000)
	bigPDF := buildPDF([]byte("BT ("+bigText+") Tj ET"), "", "")
	if err := os.WriteFile(filepath.Join(h.root, "bigtext.pdf"), bigPDF, 0o644); err != nil {
		t.Fatal(err)
	}
	res := h.read(t, 2, "bigtext.pdf", "call_big_pdf")
	if res["ok"] != true || res["truncated"] != true {
		t.Fatalf("expected truncated PDF read, got %+v", res)
	}
	content, _ := res["content"].(string)
	if len(content) > MaxPDFTextBytes {
		t.Fatalf("content len = %d, want <= %d", len(content), MaxPDFTextBytes)
	}
	if !strings.HasSuffix(content, pdfTruncatedMarker) {
		t.Fatalf("truncated content missing marker: %q", content[len(content)-40:])
	}

	if err := os.WriteFile(filepath.Join(h.root, "broken.pdf"), []byte("not a pdf"), 0o644); err != nil {
		t.Fatal(err)
	}
	if res := h.read(t, 3, "broken.pdf", ""); res["ok"] != false || res["error"].(map[string]string)["code"] != "PDF_INVALID" {
		t.Fatalf("expected PDF_INVALID, got %+v", res)
	}

	enc := buildPDF([]byte("BT (secret) Tj ET"), "", "/Encrypt 9 0 R")
	if err := os.WriteFile(filepath.Join(h.root, "encrypted.pdf"), enc, 0o644); err != nil {
		t.Fatal(err)
	}
	if res := h.read(t, 4, "encrypted.pdf", ""); res["ok"] != false || res["error"].(map[string]string)["code"] != "PDF_UNSUPPORTED" {
		t.Fatalf("expected PDF_UNSUPPORTED, got %+v", res)
	}

	big := make([]byte, MaxPDFFileBytes+1)
	if err := os.WriteFile(filepath.Join(h.root, "huge.pdf"), big, 0o644); err != nil {
		t.Fatal(err)
	}
	if res := h.read(t, 5, "huge.pdf", ""); res["ok"] != false || res["error"].(map[string]string)["code"] != "PDF_TOO_LARGE" {
		t.Fatalf("expected PDF_TOO_LARGE, got %+v", res)
	}
}

func TestHandleFsReadNonPDFUnaffected(t *testing.T) {
	h := newPDFTestHarness(t, ModeReal, NewFixtureStore())
	if err := os.WriteFile(filepath.Join(h.root, "plain.txt"), []byte("plain text"), 0o644); err != nil {
		t.Fatal(err)
	}
	res := h.read(t, 2, "plain.txt", "")
	if res["ok"] != true || res["content"] != "plain text" || res["size"] != len("plain text") {
		t.Fatalf("non-PDF read changed: %+v", res)
	}
	if _, hasPDF := res["pdf"]; hasPDF {
		t.Fatalf("non-PDF read unexpectedly has pdf flag: %+v", res)
	}
}

func TestHandleFsReadPDFDryRunSimulated(t *testing.T) {
	h := newPDFTestHarness(t, ModeDryRun, NewFixtureStore())
	pdf := buildPDF([]byte("BT (Dry PDF) Tj ET"), "", "")
	if err := os.WriteFile(filepath.Join(h.root, "dry.pdf"), pdf, 0o644); err != nil {
		t.Fatal(err)
	}
	res := h.read(t, 2, "dry.pdf", "call_dry_pdf")
	if res["ok"] != true || res["simulated"] != true || res["pdf"] != true || res["content"] != "Dry PDF" {
		t.Fatalf("unexpected dry-run PDF read: %+v", res)
	}
	if res["contentHash"] != workspace.SHA256Bytes(pdf) {
		t.Fatalf("dry-run PDF hash mismatch: %+v", res)
	}
}
