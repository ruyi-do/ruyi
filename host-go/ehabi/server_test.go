package ehabi

import (
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"ruyi.local/host/capability"
	"ruyi.local/host/eventstore"
)

func TestEhabiServerCoreMethodsAndCapabilityChecks(t *testing.T) {
	ws := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("eventstore open failed: %v", err)
	}
	defer store.Close()

	srv := NewServer(Options{Store: store, WorkspaceRoots: []string{root}})
	ctx := context.Background()

	// Initialize handshake
	initResp := srv.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":1,"method":"ehabi.initialize","params":{"protocolVersion":"1","kernelVersion":"0.0.25","sessionId":"ses_ehabi","capabilities":["ndjson"]}}`))
	if initResp == nil || initResp.Error != nil {
		t.Fatalf("initialize failed: %+v", initResp)
	}
	initMap := initResp.Result.(map[string]any)
	digest := initMap["policyDigest"].(string)
	if digest == "" {
		t.Fatal("expected non-empty policyDigest")
	}

	// log.append returns contiguous seqs
	logResp := srv.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":2,"method":"log.append","params":{"sessionId":"ses_ehabi","events":[{"type":"turn/start","data":{"turn":1}}]}}`))
	if logResp == nil || logResp.Error != nil {
		t.Fatalf("log.append failed: %+v", logResp)
	}

	// fs.write with valid one-time token succeeds, replay fails
	now := time.Now().UnixMilli()
	target := filepath.Join(root, "hello.txt")
	tokBytes, _ := json.Marshal(&capability.Token{
		CapID: "cap_w1", SessionID: "ses_ehabi", Turn: 1, Step: 1,
		EffectKind: "FsWrite", Ops: []string{"write"}, Resources: []string{target},
		Write: true, Preset: "build", PolicyDigest: digest, IssuedAt: now, ExpiresAt: now + 60000,
	})
	writeReq, _ := json.Marshal(map[string]any{
		"jsonrpc": "2.0", "id": 3, "method": "fs.write",
		"params": map[string]any{"path": target, "content": "from go ehabi", "token": json.RawMessage(tokBytes)},
	})
	wResp := srv.Handle(ctx, writeReq)
	if wResp == nil || wResp.Result.(map[string]any)["ok"] != true {
		t.Fatalf("fs.write failed: %+v", wResp)
	}
	got, _ := os.ReadFile(target)
	if string(got) != "from go ehabi" {
		t.Fatalf("unexpected written file: %q", string(got))
	}
	// Replay rejected
	wReplay := srv.Handle(ctx, writeReq)
	if wReplay.Result.(map[string]any)["ok"] != false {
		t.Fatalf("expected replayed token rejected, got %+v", wReplay)
	}
}

func TestRunRealBloodKernelEhabiSelftest(t *testing.T) {
	kernelBin := filepath.Join("..", "..", ".probe-out", "ruyi_kernel")
	if _, err := os.Stat(kernelBin); err != nil {
		t.Skipf("ruyi_kernel not built at %s; skipping live Blood kernel test", kernelBin)
	}
	ws := t.TempDir()
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("eventstore open failed: %v", err)
	}
	defer store.Close()

	srv := NewServer(Options{Store: store, WorkspaceRoots: []string{ws}})
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	res, err := RunKernel(ctx, kernelBin, []string{"ehabi-selftest", "ses_go_blood"}, srv)
	if err != nil {
		t.Fatalf("RunKernel error: %v (stderr=%s)", err, res.Stderr)
	}
	if res.ExitCode != 0 || !strings.Contains(res.Stderr, "ehabi-selftest ok") {
		t.Fatalf("unexpected kernel selftest result: exit=%d stderr=%q", res.ExitCode, res.Stderr)
	}
	evs, err := store.ReadAfter("ses_go_blood", -1)
	if err != nil || len(evs) != 2 || evs[0].Type != "turn/start" || evs[1].Type != "turn/end" {
		t.Fatalf("expected turn/start + turn/end persisted by Go host, got %+v err=%v", evs, err)
	}
}
