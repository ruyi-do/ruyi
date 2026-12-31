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
	if deleted, err := s.Delete(rec1.Hash); err != nil || deleted {
		t.Fatalf("deleting missing blob should return false,nil; got deleted=%v err=%v", deleted, err)
	}
	if deleted, err := s.Delete("../bad"); err != nil || deleted {
		t.Fatalf("deleting invalid hash should return false,nil; got deleted=%v err=%v", deleted, err)
	}
	if s.Has("../bad") {
		t.Fatal("Has should return false for invalid hash")
	}
}

func TestBlobStoreCollectGarbage(t *testing.T) {
	dir := t.TempDir()
	s := New(dir)

	keep, err := s.Put([]byte("keep-me"), "out")
	if err != nil {
		t.Fatalf("Put keep failed: %v", err)
	}
	drop, err := s.Put([]byte("drop-me-now"), "out")
	if err != nil {
		t.Fatalf("Put drop failed: %v", err)
	}

	refs := map[string]bool{keep.Hash: true}
	dry, err := s.CollectGarbage(refs, true)
	if err != nil {
		t.Fatalf("dry-run GC failed: %v", err)
	}
	if dry.Scanned != 2 || dry.Kept != 1 || len(dry.Deleted) != 1 || dry.Deleted[0] != drop.Hash || dry.ReclaimedBytes != drop.Size || !dry.DryRun {
		t.Fatalf("unexpected dry-run report: %+v", dry)
	}
	if !s.Has(drop.Hash) {
		t.Fatal("dry-run GC must not delete files")
	}

	realReport, err := s.CollectGarbage(refs, false)
	if err != nil {
		t.Fatalf("real GC failed: %v", err)
	}
	if realReport.Scanned != 2 || realReport.Kept != 1 || len(realReport.Deleted) != 1 || realReport.Deleted[0] != drop.Hash || realReport.ReclaimedBytes != drop.Size || realReport.DryRun {
		t.Fatalf("unexpected real report: %+v", realReport)
	}
	if s.Has(drop.Hash) || !s.Has(keep.Hash) {
		t.Fatalf("GC left wrong blobs: keep=%v drop=%v", s.Has(keep.Hash), s.Has(drop.Hash))
	}

	missing := New(dir + "/does-not-exist")
	files, err := missing.ListFiles()
	if err != nil || len(files) != 0 {
		t.Fatalf("ListFiles on missing dir failed: files=%v err=%v", files, err)
	}
}

func TestBlobStoreReadRangeEdges(t *testing.T) {
	s := New(t.TempDir())
	rec, err := s.Put([]byte("0123456789"), "out")
	if err != nil {
		t.Fatalf("Put failed: %v", err)
	}
	if _, _, _, err := s.ReadRange("../bad", 0, 4); err == nil {
		t.Fatal("expected error for invalid hash")
	}
	chunk, total, truncated, err := s.ReadRange(rec.Hash, -5, 4)
	if err != nil || string(chunk) != "0123" || total != 10 || !truncated {
		t.Fatalf("negative offset range failed: chunk=%q total=%d trunc=%v err=%v", chunk, total, truncated, err)
	}
	chunk, total, truncated, err = s.ReadRange(rec.Hash, 6, 4)
	if err != nil || string(chunk) != "6789" || total != 10 || truncated {
		t.Fatalf("exact end range failed: chunk=%q total=%d trunc=%v err=%v", chunk, total, truncated, err)
	}
	chunk, total, truncated, err = s.ReadRange(rec.Hash, 10, 4)
	if err != nil || len(chunk) != 0 || total != 10 || truncated {
		t.Fatalf("at-EOF range failed: chunk=%q total=%d trunc=%v err=%v", chunk, total, truncated, err)
	}
	chunk, total, truncated, err = s.ReadRange(rec.Hash, 0, 0)
	if err != nil || string(chunk) != "0123456789" || total != 10 || truncated {
		t.Fatalf("default limit range failed: chunk=%q total=%d trunc=%v err=%v", chunk, total, truncated, err)
	}
}
