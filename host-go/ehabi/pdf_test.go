package ehabi

import (
	"bytes"
	"compress/zlib"
	"context"
	"encoding/ascii85"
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
		{name: "unsupported_filter", data: buildPDF([]byte("gibberish"), "/Filter /LZWDecode", ""), wantCode: "PDF_UNSUPPORTED"},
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
