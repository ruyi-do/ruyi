package ehabi

import (
	"strings"
	"testing"

	"ruyi.local/host/adapter"
	"ruyi.local/host/blob"
	"ruyi.local/host/provider"
)

func TestResolveAttachmentBlocksVisionDataURL(t *testing.T) {
	blobs := blob.New(t.TempDir())
	data := []byte("\x89PNG-bytes")
	rec, err := blobs.Put(data, "attachment")
	if err != nil {
		t.Fatalf("blob put: %v", err)
	}
	s := &Server{blobs: blobs}
	msgs := []adapter.Message{{
		Role: "user",
		Content: []any{
			map[string]any{"type": "text", "text": "what is this?"},
			map[string]any{"type": "image_url", "blobHash": rec.Hash, "mimeType": "image/png", "name": "shot.png"},
		},
	}}
	out := s.resolveAttachmentBlocks(msgs, true)
	parts, ok := out[0].Content.([]any)
	if !ok || len(parts) != 2 {
		t.Fatalf("expected 2 parts, got %#v", out[0].Content)
	}
	img, _ := parts[1].(map[string]any)
	wire, _ := img["image_url"].(map[string]any)
	url, _ := wire["url"].(string)
	if !strings.HasPrefix(url, "data:image/png;base64,") {
		t.Fatalf("expected data URL, got %#v", parts[1])
	}
}

func TestResolveAttachmentBlocksNonVisionDegrades(t *testing.T) {
	blobs := blob.New(t.TempDir())
	rec, _ := blobs.Put([]byte("jpegbytes"), "attachment")
	s := &Server{blobs: blobs}
	msgs := []adapter.Message{{
		Role: "user",
		Content: []any{
			map[string]any{"type": "text", "text": "what is this?"},
			map[string]any{"type": "image_url", "blobHash": rec.Hash, "mimeType": "image/jpeg", "name": "shot.jpg"},
		},
	}}
	out := s.resolveAttachmentBlocks(msgs, false)
	parts, _ := out[0].Content.([]any)
	if len(parts) != 2 {
		t.Fatalf("expected 2 parts, got %#v", out[0].Content)
	}
	img, _ := parts[1].(map[string]any)
	if img["type"] != "text" || !strings.Contains(img["text"].(string), "does not support image input") {
		t.Fatalf("expected degraded text notice, got %#v", parts[1])
	}
}

func TestResolveAttachmentBlocksPassesThroughWireImageURL(t *testing.T) {
	s := &Server{}
	msgs := []adapter.Message{{
		Role: "user",
		Content: []any{
			map[string]any{"type": "image_url", "image_url": map[string]any{"url": "data:image/png;base64,abc"}},
		},
	}}
	out := s.resolveAttachmentBlocks(msgs, true)
	parts, _ := out[0].Content.([]any)
	img, _ := parts[0].(map[string]any)
	if _, ok := img["image_url"]; !ok {
		t.Fatalf("wire-shaped image_url must pass through: %#v", parts[0])
	}
}

func TestModelVisionFlag(t *testing.T) {
	def := provider.ProviderDefinition{Models: map[string]provider.ModelDefinition{"m": {ID: "m", Vision: true}} }
	if !modelVision(def, "m") {
		t.Fatal("expected vision model to report true")
	}
	if modelVision(def, "other") {
		t.Fatal("unknown model must report false")
	}
}