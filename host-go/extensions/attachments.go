package extensions

import (
	"errors"
	"fmt"
	"path/filepath"
	"strings"
)

const MaxAttachmentBytes int64 = 10 * 1024 * 1024

var ErrInvalidAttachment = errors.New("INVALID_ATTACHMENT")

type Attachment struct {
	Name      string `json:"name"`
	MimeType  string `json:"mimeType"`
	SizeBytes int64  `json:"sizeBytes"`
	Path      string `json:"path,omitempty"`
}

// AttachmentPayload is the wire shape accepted by POST /sessions/{id}/prompt
// for an inline attachment. Exactly one of DataBase64 (inline bytes) or Path
// (a workspace-confined file) carries the content; SizeBytes must match the
// decoded byte length.
type AttachmentPayload struct {
	Name       string `json:"name"`
	MimeType   string `json:"mimeType"`
	SizeBytes  int64  `json:"sizeBytes"`
	Path       string `json:"path,omitempty"`
	DataBase64 string `json:"dataBase64,omitempty"`
}

// NormalizeMime lowercases a MIME type and drops any parameters (charset=...).
func NormalizeMime(raw string) string {
	return strings.ToLower(strings.TrimSpace(strings.Split(raw, ";")[0]))
}

// IsImageMime reports whether a normalized MIME type is an image the model can
// receive as an image_url content block.
func IsImageMime(mime string) bool {
	switch NormalizeMime(mime) {
	case "image/png", "image/jpeg", "image/webp":
		return true
	default:
		return false
	}
}

var allowedExactMimeTypes = map[string]bool{
	"application/json": true,
	"application/pdf":  true,
	"image/png":        true,
	"image/jpeg":       true,
	"image/webp":       true,
}

var sensitiveSegments = map[string]bool{
	".git": true, ".ssh": true, ".aws": true, ".gnupg": true, ".kube": true,
}

// ValidateAttachment checks size, MIME allowlist, filename hygiene, and optional path confinement.
func ValidateAttachment(a Attachment, allowedRoots []string) error {
	name := strings.TrimSpace(a.Name)
	if name == "" || strings.ContainsRune(name, '\x00') || strings.ContainsAny(name, `/\`) || name == "." || name == ".." {
		return fmt.Errorf("%w: invalid attachment filename %q", ErrInvalidAttachment, a.Name)
	}
	if a.SizeBytes < 0 || a.SizeBytes > MaxAttachmentBytes {
		return fmt.Errorf("%w: size %d exceeds limit %d bytes", ErrInvalidAttachment, a.SizeBytes, MaxAttachmentBytes)
	}
	mime := strings.ToLower(strings.TrimSpace(strings.Split(a.MimeType, ";")[0]))
	if !strings.HasPrefix(mime, "text/") && !allowedExactMimeTypes[mime] {
		return fmt.Errorf("%w: unsupported mimeType %q", ErrInvalidAttachment, a.MimeType)
	}
	if strings.TrimSpace(a.Path) != "" {
		rawPath := a.Path
		if strings.ContainsRune(rawPath, '\x00') {
			return fmt.Errorf("%w: attachment path contains NUL byte", ErrInvalidAttachment)
		}
		cleaned := filepath.Clean(rawPath)
		for _, seg := range strings.Split(filepath.ToSlash(cleaned), "/") {
			if seg == ".." || sensitiveSegments[seg] {
				return fmt.Errorf("%w: forbidden path segment %q", ErrInvalidAttachment, seg)
			}
		}
		if len(allowedRoots) > 0 {
			if !filepath.IsAbs(cleaned) {
				return fmt.Errorf("%w: attachment path must be absolute", ErrInvalidAttachment)
			}
			inRoot := false
			for _, root := range allowedRoots {
				cleanRoot := filepath.Clean(root)
				rel, err := filepath.Rel(cleanRoot, cleaned)
				if err == nil && rel != ".." && !strings.HasPrefix(rel, ".."+string(filepath.Separator)) && !filepath.IsAbs(rel) {
					inRoot = true
					break
				}
			}
			if !inRoot {
				return fmt.Errorf("%w: attachment path outside allowed workspace roots", ErrInvalidAttachment)
			}
		}
	}
	return nil
}
