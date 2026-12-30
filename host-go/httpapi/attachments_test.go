package httpapi

import (
	"bytes"
	"encoding/base64"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"ruyi.local/host/blob"
	"ruyi.local/host/ehabi"
	"ruyi.local/host/eventstore"
	"ruyi.local/host/extensions"
)

// newPromptTestServer wires a store + blob store + a fake kernel file so
// POST /sessions/{id}/prompt is admitted instead of returning 503.
func newPromptTestServer(t *testing.T, sid string) (*Server, *eventstore.Store, *blob.Store) {
	t.Helper()
	store := openTestStore(t)
	if _, err := store.OpenSession(sid, []string{t.TempDir()}, "real"); err != nil {
		t.Fatalf("open session: %v", err)
	}
	fakeKernel := filepath.Join(t.TempDir(), "fake-kernel.sh")
	if err := os.WriteFile(fakeKernel, []byte("#!/bin/sh\nread -r _ || true\n"), 0o755); err != nil {
		t.Fatalf("write fake kernel: %v", err)
	}
	sm := ehabi.NewSessionManager(store, nil, nil, fakeKernel, "")
	t.Cleanup(sm.StopAll)
	blobs := blob.New(t.TempDir())
	srv := New(Options{Store: store, Sessions: sm, Blobs: blobs, DefaultRoots: []string{"/tmp"}})
	return srv, store, blobs
}

// minimal valid PNG bytes (1x1 transparent).
var pngBytes = []byte{
	0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a,
	0x00, 0x00, 0x00, 0x0d, 0x49, 0x48, 0x44, 0x52,
	0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
	0x08, 0x06, 0x00, 0x00, 0x00, 0x1f, 0x15, 0xc4,
	0x89, 0x00, 0x00, 0x00, 0x0d, 0x49, 0x44, 0x41,
	0x54, 0x78, 0x9c, 0x63, 0x00, 0x01, 0x00, 0x00,
	0x05, 0x00, 0x01, 0x0d, 0x0a, 0x2d, 0xb4, 0x00,
	0x00, 0x00, 0x00, 0x49, 0x45, 0x4e, 0x44, 0xae,
	0x42, 0x60, 0x82}

func TestPromptAttachmentStoresBlobAndLightReference(t *testing.T) {
	srv, store, blobs := newPromptTestServer(t, "ses_att")
	body, _ := json.Marshal(map[string]any{
		"text": "describe this image",
		"attachments": []map[string]any{{
			"name": "shot.png", "mimeType": "image/png",
			"sizeBytes":  len(pngBytes),
			"dataBase64": base64.StdEncoding.EncodeToString(pngBytes),
		}},
	})
	w := httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions/ses_att/prompt", bytes.NewReader(body)))
	if w.Code != http.StatusAccepted {
		t.Fatalf("prompt with attachment should be accepted: code=%d body=%s", w.Code, w.Body.String())
	}
	// The blob store holds the uploaded bytes.
	hash := blob.SHA256Hex(pngBytes)
	if !blobs.Has(hash) {
		t.Fatalf("expected blob %s in BlobStore", hash)
	}
	got, err := blobs.Get(hash)
	if err != nil || !bytes.Equal(got, pngBytes) {
		t.Fatalf("blob bytes mismatch: err=%v len=%d", err, len(got))
	}
	// The admitted input carries only a light reference (no inline base64).
	inputs, err := store.ListInputs("ses_att", "admitted")
	if err != nil || len(inputs) != 1 {
		t.Fatalf("expected 1 admitted input: %v %d", err, len(inputs))
	}
	var content map[string]any
	if err := json.Unmarshal(inputs[0].Content, &content); err != nil {
		t.Fatalf("input content json: %v", err)
	}
	if strings.Contains(string(inputs[0].Content), base64.StdEncoding.EncodeToString(pngBytes)) {
		t.Fatalf("input content must not inline the base64 payload")
	}
	atts, _ := content["attachments"].([]any)
	if len(atts) != 1 {
		t.Fatalf("expected 1 attachment reference, got %#v", content["attachments"])
	}
	block, _ := atts[0].(map[string]any)
	if block["type"] != "image_url" || block["blobHash"] != hash || block["mimeType"] != "image/png" {
		t.Fatalf("unexpected attachment block: %#v", block)
	}

	// blob_ref is recorded for the admitted seq so GC keeps the blob.
	refs, err := store.ReferencedBlobHashes()
	if err != nil || !refs[hash] {
		t.Fatalf("expected blob_ref row for attachment, refs=%v err=%v", refs, err)
	}
}

func TestPromptAttachmentRejectsInvalidMimeAndOversize(t *testing.T) {
	srv, store, _ := newPromptTestServer(t, "ses_att_bad")
	for name, payload := range map[string]string{
		"bad_mime": `{"text":"hi","attachments":[{"name":"run.sh","mimeType":"application/x-sh","sizeBytes":4,"dataBase64":"YWJjZA=="}]}`,
		"oversize": `{"text":"hi","attachments":[{"name":"big.png","mimeType":"image/png","sizeBytes":20971520,"dataBase64":"AAAA"}]}`,
		"bad_b64":  `{"text":"hi","attachments":[{"name":"a.png","mimeType":"image/png","sizeBytes":4,"dataBase64":"not-base64!!"}]}`,
	} {
		t.Run(name, func(t *testing.T) {
			w := httptest.NewRecorder()
			srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions/ses_att_bad/prompt", bytes.NewBufferString(payload)))
			if w.Code != http.StatusBadRequest {
				t.Fatalf("expected 400 for %s, got %d body=%s", name, w.Code, w.Body.String())
			}
		})
	}
	inputs, _ := store.ListInputs("ses_att_bad", "")
	if len(inputs) != 0 {
		t.Fatalf("invalid attachment prompts must not be admitted, got %d", len(inputs))
	}
}

func TestPromptAttachmentRejectsBothInlineAndPathSources(t *testing.T) {
	dir := t.TempDir()
	filePath := filepath.Join(dir, "shot.png")
	if err := os.WriteFile(filePath, pngBytes, 0o644); err != nil {
		t.Fatal(err)
	}
	srv := &Server{}
	_, _, err := srv.resolveAttachmentBytes(extensions.AttachmentPayload{
		Name:       "shot.png",
		MimeType:   "image/png",
		SizeBytes:  int64(len(pngBytes)),
		DataBase64: base64.StdEncoding.EncodeToString(pngBytes),
		Path:       filePath,
	}, []string{dir})
	if err == nil || !strings.Contains(err.Error(), "exactly one") {
		t.Fatalf("expected exactly-one source error, got %v", err)
	}
}

func TestPromptAttachmentBlobRefCleanedOnSessionDelete(t *testing.T) {
	srv, store, blobs := newPromptTestServer(t, "ses_att_del")
	body, _ := json.Marshal(map[string]any{
		"text": "see image",
		"attachments": []map[string]any{{
			"name": "shot.png", "mimeType": "image/png",
			"sizeBytes":  len(pngBytes),
			"dataBase64": base64.StdEncoding.EncodeToString(pngBytes),
		}},
	})
	w := httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions/ses_att_del/prompt", bytes.NewReader(body)))
	if w.Code != http.StatusAccepted {
		t.Fatalf("prompt with attachment failed: %d %s", w.Code, w.Body.String())
	}
	hash := blob.SHA256Hex(pngBytes)
	refs, _ := store.ReferencedBlobHashes()
	if !refs[hash] {
		t.Fatalf("expected referenced blob before delete")
	}
	// Delete the session: blob_ref rows for it must go, and GC reclaims the blob.
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodDelete, "/sessions/ses_att_del", nil))
	if w.Code != http.StatusOK {
		t.Fatalf("delete session failed: %d %s", w.Code, w.Body.String())
	}
	refs, _ = store.ReferencedBlobHashes()
	if refs[hash] {
		t.Fatalf("blob_ref for deleted session must be cleaned, still referenced: %v", refs)
	}
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/blobs/gc", bytes.NewBufferString(`{"dryRun":false}`)))
	if w.Code != http.StatusOK || !strings.Contains(w.Body.String(), hash) {
		t.Fatalf("blob gc should reclaim deleted-session attachment: %d %s", w.Code, w.Body.String())
	}
	if blobs.Has(hash) {
		t.Fatalf("blob should be gone after GC")
	}
}
