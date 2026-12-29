package ehabi

import (
	"fmt"
	"strings"

	"ruyi.local/host/blob"
)

const (
	SpillMaxLines     = 2000
	SpillMaxBytes     = 50 * 1024
	SpillPreviewLines = 120
	SpillPreviewBytes = 8 * 1024
	BlobHandlePrefix  = "blob://"
)

type SpillResult struct {
	Content    string
	Spilled    bool
	BlobHash   string
	TotalBytes int
	TotalLines int
}

// MaybeSpill stores oversized text (>SpillMaxBytes or >SpillMaxLines) into blobs
// and returns a bounded preview carrying a deterministic blob://<sha256> handle.
func MaybeSpill(blobs *blob.Store, content, kind string) SpillResult {
	totalBytes := len(content)
	totalLines := strings.Count(content, "\n") + 1
	if content == "" {
		totalLines = 0
	}
	if blobs == nil || (totalBytes <= SpillMaxBytes && totalLines <= SpillMaxLines) {
		return SpillResult{
			Content:    content,
			Spilled:    false,
			TotalBytes: totalBytes,
			TotalLines: totalLines,
		}
	}
	rec, err := blobs.Put([]byte(content), kind)
	if err != nil {
		return SpillResult{
			Content:    content,
			Spilled:    false,
			TotalBytes: totalBytes,
			TotalLines: totalLines,
		}
	}
	preview := buildSpillPreview(content)
	handle := BlobHandlePrefix + rec.Hash
	text := fmt.Sprintf(
		"%s\n\n[spilled to %s (total %d bytes, %d lines). Read further ranges with read(path=%q, offset=<byteOffset>, limit=<bytes>).]",
		preview, handle, totalBytes, totalLines, handle,
	)
	return SpillResult{
		Content:    text,
		Spilled:    true,
		BlobHash:   rec.Hash,
		TotalBytes: totalBytes,
		TotalLines: totalLines,
	}
}

func buildSpillPreview(content string) string {
	lines := strings.Split(content, "\n")
	if len(lines) > SpillPreviewLines {
		lines = lines[:SpillPreviewLines]
	}
	joined := strings.Join(lines, "\n")
	if len(joined) > SpillPreviewBytes {
		joined = joined[:SpillPreviewBytes]
	}
	return joined
}
