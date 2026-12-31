package blob

import (
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"regexp"
	"sort"
)

const (
	DefaultGracePeriodMs     int64 = 7 * 24 * 60 * 60 * 1000
	DefaultSessionQuotaBytes int64 = 1024 * 1024 * 1024
	DefaultTotalQuotaBytes   int64 = 10 * 1024 * 1024 * 1024
)

var sha256HexRe = regexp.MustCompile(`^[a-f0-9]{64}$`)

// ErrQuotaExceeded is returned when a blob exceeds the configured session quota.
var ErrQuotaExceeded = errors.New("BLOB_QUOTA_EXCEEDED")

// Record describes a stored content-addressed blob.
type Record struct {
	Hash         string `json:"hash"`
	Size         int64  `json:"size"`
	Kind         string `json:"kind"`
	Path         string `json:"path"`
	Deduplicated bool   `json:"deduplicated"`
}

// Store is a local content-addressed blob store (<rootDir>/<sha256>).
type Store struct {
	RootDir           string
	SessionQuotaBytes int64
	TotalQuotaBytes   int64
}

// New creates a Store rooted at rootDir.
func New(rootDir string) *Store {
	return &Store{
		RootDir:           rootDir,
		SessionQuotaBytes: DefaultSessionQuotaBytes,
		TotalQuotaBytes:   DefaultTotalQuotaBytes,
	}
}

func IsValidHash(hash string) bool {
	return sha256HexRe.MatchString(hash)
}

func SHA256Hex(data []byte) string {
	sum := sha256.Sum256(data)
	return hex.EncodeToString(sum[:])
}

func (s *Store) PathFor(hash string) string {
	return filepath.Join(s.RootDir, hash)
}

func (s *Store) Has(hash string) bool {
	if !IsValidHash(hash) {
		return false
	}
	_, err := os.Stat(s.PathFor(hash))
	return err == nil
}

// Put writes data atomically by SHA-256 hash, enforcing SessionQuotaBytes for new blobs.
func (s *Store) Put(data []byte, kind string) (Record, error) {
	if kind == "" {
		kind = "blob"
	}
	hash := SHA256Hex(data)
	target := s.PathFor(hash)
	_, statErr := os.Stat(target)
	alreadyExists := statErr == nil
	if !alreadyExists && s.SessionQuotaBytes > 0 && int64(len(data)) > s.SessionQuotaBytes {
		return Record{}, fmt.Errorf("%w: blob size %d exceeds session quota %d", ErrQuotaExceeded, len(data), s.SessionQuotaBytes)
	}
	if err := os.MkdirAll(s.RootDir, 0o700); err != nil {
		return Record{}, err
	}
	if !alreadyExists {
		var rnd [8]byte
		if _, err := rand.Read(rnd[:]); err != nil {
			return Record{}, err
		}
		tmp := fmt.Sprintf("%s.tmp-%s", target, hex.EncodeToString(rnd[:]))
		if err := os.WriteFile(tmp, data, 0o600); err != nil {
			_ = os.Remove(tmp)
			return Record{}, err
		}
		if err := os.Rename(tmp, target); err != nil {
			_ = os.Remove(tmp)
			return Record{}, err
		}
	}
	return Record{
		Hash:         hash,
		Size:         int64(len(data)),
		Kind:         kind,
		Path:         target,
		Deduplicated: alreadyExists,
	}, nil
}

func (s *Store) Get(hash string) ([]byte, error) {
	if !IsValidHash(hash) {
		return nil, fmt.Errorf("invalid blob hash: %s", hash)
	}
	return os.ReadFile(s.PathFor(hash))
}

// ReadRange reads up to limit bytes starting at offset from a stored blob without
// loading the entire file into memory.
func (s *Store) ReadRange(hash string, offset, limit int64) (content []byte, total int64, truncated bool, err error) {
	if !IsValidHash(hash) {
		return nil, 0, false, fmt.Errorf("invalid blob hash: %s", hash)
	}
	if offset < 0 {
		offset = 0
	}
	const maxRangeLimit int64 = 2 * 1024 * 1024
	if limit <= 0 || limit > maxRangeLimit {
		limit = maxRangeLimit
	}
	f, err := os.Open(s.PathFor(hash))
	if err != nil {
		return nil, 0, false, err
	}
	defer f.Close()
	info, err := f.Stat()
	if err != nil {
		return nil, 0, false, err
	}
	total = info.Size()
	if offset >= total {
		return []byte{}, total, false, nil
	}
	toRead := total - offset
	if toRead > limit {
		toRead = limit
		truncated = true
	}
	if _, err := f.Seek(offset, io.SeekStart); err != nil {
		return nil, 0, false, err
	}
	buf := make([]byte, toRead)
	n, err := io.ReadFull(f, buf)
	if err != nil && !errors.Is(err, io.EOF) && !errors.Is(err, io.ErrUnexpectedEOF) {
		return nil, 0, false, err
	}
	return buf[:n], total, truncated, nil
}

func (s *Store) Delete(hash string) (bool, error) {
	if !IsValidHash(hash) {
		return false, nil
	}
	err := os.Remove(s.PathFor(hash))
	if os.IsNotExist(err) {
		return false, nil
	}
	if err != nil {
		return false, err
	}
	return true, nil
}

func (s *Store) ListFiles() ([]string, error) {
	entries, err := os.ReadDir(s.RootDir)
	if os.IsNotExist(err) {
		return []string{}, nil
	}
	if err != nil {
		return nil, err
	}
	var out []string
	for _, entry := range entries {
		if !entry.IsDir() && IsValidHash(entry.Name()) {
			out = append(out, entry.Name())
		}
	}
	sort.Strings(out)
	return out, nil
}

func (s *Store) TotalBytes() (int64, error) {
	files, err := s.ListFiles()
	if err != nil {
		return 0, err
	}
	var total int64
	for _, hash := range files {
		info, err := os.Stat(s.PathFor(hash))
		if err == nil {
			total += info.Size()
		}
	}
	return total, nil
}

type GCReport struct {
	Scanned      int      `json:"scanned"`
	Kept         int      `json:"kept"`
	Deleted      []string `json:"deleted"`
	ReclaimedBytes int64  `json:"reclaimedBytes"`
	DryRun       bool     `json:"dryRun"`
}

// CollectGarbage removes (or previews removing) blobs absent from referenced.
func (s *Store) CollectGarbage(referenced map[string]bool, dryRun bool) (GCReport, error) {
	report := GCReport{Deleted: []string{}, DryRun: dryRun}
	files, err := s.ListFiles()
	if err != nil {
		return report, err
	}
	report.Scanned = len(files)
	for _, hash := range files {
		if referenced[hash] {
			report.Kept++
			continue
		}
		var size int64
		if info, sErr := os.Stat(s.PathFor(hash)); sErr == nil {
			size = info.Size()
		}
		if dryRun {
			report.ReclaimedBytes += size
			report.Deleted = append(report.Deleted, hash)
			continue
		}
		deleted, err := s.Delete(hash)
		if err != nil {
			return report, fmt.Errorf("delete blob %s: %w", hash, err)
		}
		if deleted {
			report.ReclaimedBytes += size
			report.Deleted = append(report.Deleted, hash)
		}
	}
	return report, nil
}
