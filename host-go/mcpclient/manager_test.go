package mcpclient

import (
	"fmt"
	"os"
	"path/filepath"
	"sync"
	"testing"
)

func TestConcurrentUpsertServerAtNoLostUpdates(t *testing.T) {
	cfgPath := filepath.Join(t.TempDir(), "mcp.json")
	const workers = 16
	var wg sync.WaitGroup
	errs := make(chan error, workers)
	for i := 0; i < workers; i++ {
		wg.Add(1)
		go func(id int) {
			defer wg.Done()
			name := fmt.Sprintf("srv-%02d", id)
			if err := UpsertServerAt(cfgPath, name, map[string]any{"command": "echo", "disabled": true}); err != nil {
				errs <- err
			}
		}(i)
	}
	wg.Wait()
	close(errs)
	for err := range errs {
		t.Fatalf("UpsertServerAt failed: %v", err)
	}
	cfgs, err := readServerConfigs(cfgPath)
	if err != nil {
		t.Fatalf("readServerConfigs failed: %v", err)
	}
	if len(cfgs) != workers {
		t.Fatalf("expected %d servers, got %d (lost update!)", workers, len(cfgs))
	}
	info, err := os.Stat(cfgPath)
	if err != nil {
		t.Fatalf("stat config failed: %v", err)
	}
	if info.Mode().Perm() != 0o600 {
		t.Fatalf("expected 0600 permissions, got %o", info.Mode().Perm())
	}
}
