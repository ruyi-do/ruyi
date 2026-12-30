package ehabi

import (
	"encoding/base64"
	"fmt"

	"ruyi.local/host/adapter"
	"ruyi.local/host/provider"
)

// resolveAttachmentBlocks rewrites attachment content blocks in the messages
// into wire-ready OpenAI content parts before an llm.call is dispatched.
//
// A block produced by the host prompt admission carries only a light reference
// (blobHash + mimeType); the binary bytes live in the BlobStore. For a
// vision-capable model an image_url block becomes a data: URL content part;
// for a model without vision the block is replaced by a short text degradation
// notice so the request is not rejected by the provider and the model still
// understands an attachment was present. File attachments always degrade to a
// text pointer (the model can read the blob through the read tool if needed).
func (s *Server) resolveAttachmentBlocks(messages []adapter.Message, vision bool) []adapter.Message {
	for i := range messages {
		blocks, ok := messages[i].Content.([]any)
		if !ok {
			continue
		}
		changed := false
		out := make([]any, 0, len(blocks))
		for _, raw := range blocks {
			m, ok := raw.(map[string]any)
			if !ok {
				out = append(out, raw)
				continue
			}
			typ, _ := m["type"].(string)
			if typ != "image_url" && typ != "file" {
				out = append(out, raw)
				continue
			}
			// Already a wire-shaped OpenAI block (image_url has a nested object): keep it.
			if _, hasWire := m["image_url"]; hasWire {
				out = append(out, raw)
				continue
			}
			hash, _ := m["blobHash"].(string)
			if hash == "" {
				out = append(out, raw)
				continue
			}
			mime, _ := m["mimeType"].(string)
			name, _ := m["name"].(string)
			changed = true
			if typ == "image_url" && vision {
				dataB64, err := s.attachmentDataURL(hash, mime)
				if err != nil {
					out = append(out, map[string]any{
						"type": "text",
						"text": fmt.Sprintf("[attachment %q could not be loaded: %v]", name, err),
					})
					continue
				}
				out = append(out, map[string]any{
					"type":      "image_url",
					"image_url": map[string]any{"url": dataB64},
				})
				continue
			}
			out = append(out, map[string]any{
				"type": "text",
				"text": degradeAttachmentNotice(typ, name, mime, vision),
			})
		}
		if changed {
			messages[i].Content = out
		}
	}
	return messages
}

// attachmentDataURL loads blob bytes and encodes them as an OpenAI image data URL.
func (s *Server) attachmentDataURL(hash, mime string) (string, error) {
	if s.blobs == nil {
		return "", fmt.Errorf("blob store is not configured")
	}
	data, err := s.blobs.Get(hash)
	if err != nil {
		return "", err
	}
	if mime == "" {
		mime = "image/png"
	}
	return "data:" + mime + ";base64," + base64.StdEncoding.EncodeToString(data), nil
}

func degradeAttachmentNotice(typ, name, mime string, vision bool) string {
	if typ == "image_url" && !vision {
		return fmt.Sprintf("[image attachment %q (%s) omitted: the selected model does not support image input]", name, mime)
	}
	return fmt.Sprintf("[attachment %q (%s) stored as blob; use the read tool with its blob handle to inspect it]", name, mime)
}

// modelVision reports whether the selected provider model declares vision support.
func modelVision(def provider.ProviderDefinition, modelID string) bool {
	if m, ok := def.Models[modelID]; ok {
		return m.Vision
	}
	return false
}
