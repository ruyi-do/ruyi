package ehabi

import (
	"context"
	"encoding/json"
	"testing"

	"ruyi.local/host/eventstore"
)

func TestEhabiLogReadPropagatesSurfaceMetadataAndControlClaim(t *testing.T) {
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("eventstore open failed: %v", err)
	}
	defer store.Close()
	if _, err := store.OpenSession("ses_logread", []string{"/tmp"}, "real"); err != nil {
		t.Fatalf("OpenSession failed: %v", err)
	}
	srv := NewServer(Options{Store: store, WorkspaceRoots: []string{t.TempDir()}})
	ctx := context.Background()
	if resp := srv.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":1,"method":"ehabi.initialize","params":{"protocolVersion":"1","sessionId":"ses_logread"}}`)); resp == nil || resp.Error != nil {
		t.Fatalf("initialize failed: %+v", resp)
	}
	appendReq, _ := json.Marshal(map[string]any{
		"jsonrpc": "2.0", "id": 2, "method": "log.append",
		"params": map[string]any{"events": []map[string]any{
			{"type": "system/message", "data": map[string]any{"message": map[string]any{"role": "system"}}, "surfaceOp": "append"},
			{"type": "user/message", "data": map[string]any{"content": []any{}, "source": map[string]string{"kind": "user"}}, "surfaceOp": map[string]any{"op": "replace", "startSeq": 0, "endSeq": 0}, "sourceEventSeqs": []int{0}},
		}},
	})
	if resp := srv.Handle(ctx, appendReq); resp == nil || resp.Error != nil {
		t.Fatalf("log.append failed: %+v", resp)
	}
	readResp := srv.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":3,"method":"log.read","params":{}}`))
	if readResp == nil || readResp.Error != nil {
		t.Fatalf("log.read failed: %+v", readResp)
	}
	events, _ := readResp.Result.(map[string]any)["events"].([]eventstore.Event)
	if len(events) != 2 {
		t.Fatalf("expected 2 events from log.read, got %+v", readResp.Result)
	}
	if string(events[0].SurfaceOp) != `"append"` {
		t.Fatalf("expected surfaceOp append round-trip, got %q", string(events[0].SurfaceOp))
	}
	var replaceOp map[string]any
	if err := json.Unmarshal(events[1].SurfaceOp, &replaceOp); err != nil || replaceOp["op"] != "replace" || replaceOp["startSeq"] != float64(0) || replaceOp["endSeq"] != float64(0) {
		t.Fatalf("expected replace surfaceOp round-trip, got %q", string(events[1].SurfaceOp))
	}
	if string(events[1].SourceEventSeqs) != `[0]` {
		t.Fatalf("expected sourceEventSeqs round-trip, got %q", string(events[1].SourceEventSeqs))
	}

	if _, _, err := store.AdmitInput("ses_logread", "queue", "control", "", map[string]string{"control": "compact"}); err != nil {
		t.Fatalf("AdmitInput control failed: %v", err)
	}
	claimResp := srv.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":4,"method":"inbox.claim","params":{"boundary":"idle","waitMs":0}}`))
	claimMap := claimResp.Result.(map[string]any)["input"].(map[string]any)
	if claimMap["kind"] != "control" || claimMap["control"] != "compact" {
		t.Fatalf("expected control claim payload, got %+v", claimMap)
	}
}
