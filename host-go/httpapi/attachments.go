package httpapi

import (
	"encoding/base64"
	"errors"
	"fmt"
	"net/http"
	"os"
	"strings"

	"ruyi.local/host/blob"
	"ruyi.local/host/extensions"
)

// maxAttachmentRequestBytes bounds the prompt request body when it carries
// inline base64 attachments. MaxTotalAttachmentBytes caps the decoded total for
// a single prompt so a caller cannot fan out an unbounded number of blobs.
const (
	maxAttachmentRequestBytes = 48 << 20
	MaxTotalAttachmentBytes   = 30 * 1024 * 1024
)

// attachmentBlock is the light reference stored in the user/message content
// array. Binary content never lives in the event log: it is content-addressed
// in the BlobStore and referenced by blobHash.
type attachmentBlock struct {
	Type      string `json:"type"`
	BlobHash  string `json:"blobHash,omitempty"`
	MimeType  string `json:"mimeType"`
	Name      string `json:"name,omitempty"`
	SizeBytes int64  `json:"sizeBytes,omitempty"`
}

// resolveAttachmentBytes reads the attachment content (inline base64 or a
// workspace-confined path) and validates it against the attachment policy.
// MIME allowlist, size limits, filename hygiene and path confinement all go
// through extensions.ValidateAttachment.
func (s *Server) resolveAttachmentBytes(p extensions.AttachmentPayload, roots []string) ([]byte, extensions.Attachment, error) {
	meta := extensions.Attachment{
		Name:      p.Name,
		MimeType:  p.MimeType,
		SizeBytes: p.SizeBytes,
		Path:      p.Path,
	}
	if err := extensions.ValidateAttachment(meta, roots); err != nil {
		return nil, meta, err
	}
	hasInline := strings.TrimSpace(p.DataBase64) != ""
	hasPath := strings.TrimSpace(p.Path) != ""
	if hasInline == hasPath {
		return nil, meta, fmt.Errorf("%w: attachment %q must carry exactly one of dataBase64 or path", extensions.ErrInvalidAttachment, p.Name)
	}
	if hasPath {
		info, err := os.Stat(p.Path)
		if err != nil {
			return nil, meta, fmt.Errorf("%w: attachment %q path is not readable: %v", extensions.ErrInvalidAttachment, p.Name, err)
		}
		if info.IsDir() {
			return nil, meta, fmt.Errorf("%w: attachment %q path is a directory", extensions.ErrInvalidAttachment, p.Name)
		}
		if info.Size() > extensions.MaxAttachmentBytes {
			return nil, meta, fmt.Errorf("%w: attachment %q exceeds limit %d bytes", extensions.ErrInvalidAttachment, p.Name, extensions.MaxAttachmentBytes)
		}
		data, err := os.ReadFile(p.Path)
		if err != nil {
			return nil, meta, fmt.Errorf("%w: attachment %q path is not readable: %v", extensions.ErrInvalidAttachment, p.Name, err)
		}
		meta.SizeBytes = int64(len(data))
		return data, meta, nil
	}
	// Decode strictly: reject URLs or whitespace that could hide malformed data.
	trimmed := strings.TrimSpace(p.DataBase64)
	if strings.ContainsAny(trimmed, " \t\r\n") {
		return nil, meta, fmt.Errorf("%w: attachment %q dataBase64 must not contain whitespace", extensions.ErrInvalidAttachment, p.Name)
	}
	data, err := base64.StdEncoding.DecodeString(trimmed)
	if err != nil {
		return nil, meta, fmt.Errorf("%w: attachment %q dataBase64 is not valid base64: %v", extensions.ErrInvalidAttachment, p.Name, err)
	}
	if p.SizeBytes > 0 && int64(len(data)) != p.SizeBytes {
		return nil, meta, fmt.Errorf("%w: attachment %q sizeBytes %d does not match decoded size %d", extensions.ErrInvalidAttachment, p.Name, p.SizeBytes, len(data))
	}
	if int64(len(data)) > extensions.MaxAttachmentBytes {
		return nil, meta, fmt.Errorf("%w: attachment %q exceeds limit %d bytes", extensions.ErrInvalidAttachment, p.Name, extensions.MaxAttachmentBytes)
	}
	meta.SizeBytes = int64(len(data))
	return data, meta, nil
}

// prepareAttachments validates and stores each uploaded attachment in the
// BlobStore, returning the lightweight content blocks to persist in the
// user/message event. It fails closed (400) on any invalid attachment.
func (s *Server) prepareAttachments(payloads []extensions.AttachmentPayload, roots []string) ([]any, int, error) {
	if len(payloads) == 0 {
		return nil, http.StatusOK, nil
	}
	if s.blobs == nil {
		return nil, http.StatusServiceUnavailable, fmt.Errorf("%w: blob store is not configured", extensions.ErrInvalidAttachment)
	}
	blocks := make([]any, 0, len(payloads))
	var total int64
	for _, p := range payloads {
		data, meta, err := s.resolveAttachmentBytes(p, roots)
		if err != nil {
			return nil, http.StatusBadRequest, err
		}
		total += int64(len(data))
		if total > MaxTotalAttachmentBytes {
			return nil, http.StatusBadRequest, fmt.Errorf("%w: total attachment bytes exceed limit %d", extensions.ErrInvalidAttachment, MaxTotalAttachmentBytes)
		}
		rec, err := s.blobs.Put(data, "attachment")
		if err != nil {
			if errors.Is(err, blob.ErrQuotaExceeded) {
				return nil, http.StatusBadRequest, fmt.Errorf("%w: %v", extensions.ErrInvalidAttachment, err)
			}
			return nil, http.StatusInternalServerError, err
		}
		mime := extensions.NormalizeMime(meta.MimeType)
		block := attachmentBlock{
			BlobHash:  rec.Hash,
			MimeType:  mime,
			Name:      meta.Name,
			SizeBytes: int64(len(data)),
		}
		if extensions.IsImageMime(mime) {
			block.Type = "image_url"
		} else {
			block.Type = "file"
		}
		blocks = append(blocks, block)
	}
	return blocks, http.StatusOK, nil
}
