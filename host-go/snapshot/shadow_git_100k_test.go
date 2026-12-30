package snapshot

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"testing"
	"time"
)

// TestShadowGitSnapshot100kFiles measures the §7.2 pre-step shadow-git snapshot
// at the 100,000-file upper bound. It is opt-in because creating 100k files is
// heavy:
//
//	RUYI_BENCH_100K=1 go test ./snapshot -run TestShadowGitSnapshot100kFiles -v -count=1 -timeout 30m
func TestShadowGitSnapshot100kFiles(t *testing.T) {
	if os.Getenv("RUYI_BENCH_100K") != "1" {
		t.Skip("set RUYI_BENCH_100K=1 to run the 100k-file shadow-git snapshot benchmark")
	}
	files := 100000
	if v := os.Getenv("RUYI_BENCH_FILES"); v != "" {
		if n, err := strconv.Atoi(v); err == nil && n > 0 {
			files = n
		}
	}
	ws := t.TempDir()
	store := t.TempDir()
	root, err := filepath.EvalSymlinks(ws)
	if err != nil {
		t.Fatal(err)
	}
	tCreate := time.Now()
	for i := 0; i < files; i++ {
		dir := filepath.Join(root, fmt.Sprintf("d%03d", i/1000))
		if i%1000 == 0 {
			if err := os.MkdirAll(dir, 0o755); err != nil {
				t.Fatal(err)
			}
		}
		if err := os.WriteFile(filepath.Join(dir, fmt.Sprintf("f%06d.txt", i)), []byte(fmt.Sprintf("c%d", i)), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	createMs := float64(time.Since(tCreate).Milliseconds())

	sg := New(store)
	if v := os.Getenv("RUYI_BENCH_GIT_TIMEOUT_SEC"); v != "" {
		if sec, err := strconv.Atoi(v); err == nil && sec > 0 {
			sg.GitTimeout = time.Duration(sec) * time.Second
		}
	}
	t0 := time.Now()
	t.Logf("setup %d files in %.0fms", files, createMs)
	oid, err := sg.CreateSnapshot("ses_bench100k", root, "pre-100k")
	if err != nil {
		t.Fatalf("cold CreateSnapshot: %v", err)
	}
	cold := time.Since(t0)

	// Warm incremental runs: change one file before each pre-step snapshot.
	iters := 20
	if v := os.Getenv("RUYI_BENCH_ITERS"); v != "" {
		if n, err := strconv.Atoi(v); err == nil && n > 0 {
			iters = n
		}
	}
	warm := make([]time.Duration, 0, iters)
	for i := 0; i < iters; i++ {
		p := filepath.Join(root, fmt.Sprintf("d000/f%06d.txt", i))
		if err := os.WriteFile(p, []byte(fmt.Sprintf("warmed-%d", i)), 0o644); err != nil {
			t.Fatal(err)
		}
		start := time.Now()
		if _, err := sg.CreateSnapshot("ses_bench100k", root, "pre"); err != nil {
			t.Fatalf("warm CreateSnapshot %d: %v", i, err)
		}
		warm = append(warm, time.Since(start))
	}
	sort.Slice(warm, func(i, j int) bool { return warm[i] < warm[j] })
	ms := func(d time.Duration) float64 { return float64(d.Microseconds()) / 1000 }
	p50 := ms(warm[(len(warm)-1)/2])
	p95 := ms(warm[len(warm)*95/100])

	// Controlled-write fast path: CreateSnapshotPaths on 1 changed file (no full-tree scan).
	warmPaths := make([]time.Duration, 0, iters)
	for i := 0; i < iters; i++ {
		rel := fmt.Sprintf("d000/f%06d.txt", i)
		p := filepath.Join(root, rel)
		if err := os.WriteFile(p, []byte(fmt.Sprintf("path-warmed-%d", i)), 0o644); err != nil {
			t.Fatal(err)
		}
		start := time.Now()
		if _, err := sg.CreateSnapshotPaths("ses_bench100k", root, "post", []string{rel}); err != nil {
			t.Fatalf("warm CreateSnapshotPaths %d: %v", i, err)
		}
		warmPaths = append(warmPaths, time.Since(start))
	}
	sort.Slice(warmPaths, func(i, j int) bool { return warmPaths[i] < warmPaths[j] })
	pathsP50 := ms(warmPaths[(len(warmPaths)-1)/2])
	pathsP95 := ms(warmPaths[len(warmPaths)*95/100])

	out := map[string]any{
		"files":          files,
		"setupMs":        createMs,
		"coldMs":         ms(cold),
		"warmIterations": iters,
		"warmP50Ms":      p50,
		"warmP95Ms":      p95,
		"warmMaxMs":      ms(warm[len(warm)-1]),
		"pathsP50Ms":     pathsP50,
		"pathsP95Ms":     pathsP95,
		"pathsMaxMs":     ms(warmPaths[len(warmPaths)-1]),
		"oid":            oid,
	}
	raw, _ := json.Marshal(out)
	fmt.Println("SHADOW_GIT_100K " + string(raw))
	t.Log("SHADOW_GIT_100K " + string(raw))
}
