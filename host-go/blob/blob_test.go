package blob

import (
	"errors"
	"testing"
)

func TestBlobStorePutGetDedupQuotaDelete(t *testing.T) {
	dir := t.TempDir()
	s := New(dir)
	s.SessionQuotaBytes = 16

	rec1, err := s.Put([]byte("hello world"), "job-output")
	if err != nil {
		t.Fatalf("Put failed: %v", err)
	}
	if rec1.Deduplicated || rec1.Size != 11 || !s.Has(rec1.Hash) {
		t.Fatalf("unexpected rec1: %+v", rec1)
	}
	rec2, err := s.Put([]byte("hello world"), "job-output")
	if err != nil || !rec2.Deduplicated || rec2.Hash != rec1.Hash {
		t.Fatalf("expected deduplication, got %+v err=%v", rec2, err)
	}
	got, err := s.Get(rec1.Hash)
	if err != nil || string(got) != "hello world" {
		t.Fatalf("Get failed: %q err=%v", string(got), err)
	}
	if _, err := s.Put([]byte("01234567890123456789"), "job-output"); !errors.Is(err, ErrQuotaExceeded) {
		t.Fatalf("expected ErrQuotaExceeded, got %v", err)
	}
	if _, err := s.Get("../escape"); err == nil {
		t.Fatal("expected invalid hash error")
	}
	files, err := s.ListFiles()
	if err != nil || len(files) != 1 || files[0] != rec1.Hash {
		t.Fatalf("ListFiles failed: %v err=%v", files, err)
	}
	total, err := s.TotalBytes()
	if err != nil || total != 11 {
		t.Fatalf("TotalBytes failed: %d err=%v", total, err)
	}
	deleted, err := s.Delete(rec1.Hash)
	if err != nil || !deleted || s.Has(rec1.Hash) {
		t.Fatalf("Delete failed: deleted=%v err=%v", deleted, err)
	}
}
