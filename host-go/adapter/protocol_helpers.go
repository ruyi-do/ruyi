package adapter

import "strings"

// messageImageURL extracts the URL from an OpenAI-style image_url content
// block, accepting both the {"url": ...} object and a bare string form.
func messageImageURL(block map[string]any) string {
	switch v := block["image_url"].(type) {
	case map[string]any:
		if url, ok := v["url"].(string); ok {
			return url
		}
	case string:
		return v
	}
	if url, ok := block["url"].(string); ok {
		return url
	}
	return ""
}

// parseImageDataURL splits an inline base64 data URL into its media type and
// base64 payload. Non-base64 or remote URLs return ok=false.
func parseImageDataURL(raw string) (mediaType, data string, ok bool) {
	trimmed := strings.TrimSpace(raw)
	if !strings.HasPrefix(trimmed, "data:") {
		return "", "", false
	}
	rest := strings.TrimPrefix(trimmed, "data:")
	comma := strings.IndexByte(rest, ',')
	if comma <= 0 {
		return "", "", false
	}
	header := rest[:comma]
	if !strings.HasSuffix(strings.ToLower(header), ";base64") {
		return "", "", false
	}
	mediaType = header[:len(header)-len(";base64")]
	if mediaType == "" {
		mediaType = "image/png"
	}
	return mediaType, rest[comma+1:], true
}
