package ehabi

import (
	"context"
	"encoding/json"
	"testing"
	"time"

	"ruyi.local/host/eventstore"
)
func newExitPlanBrokerServer(t *testing.T, sid string, mode string) (*Server, *eventstore.Store) {
	t.Helper()
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = store.Close() })
	if _, err := store.OpenSession(sid, []string{t.TempDir()}, mode); err != nil {
		t.Fatal(err)
	}
	srv := NewServer(Options{Store: store, Mode: mode, WorkspaceRoots: []string{"/tmp"}})
	srv.sessionID = sid
	return srv, store
}

func foldPresetInStore(t *testing.T, store *eventstore.Store, sid string) string {
	t.Helper()
	evs, err := store.ReadAfter(sid, -1)
	if err != nil {
		t.Fatal(err)
	}
	preset := "build"
	for _, e := range evs {
		if e.Type != "policy/set" {
			continue
		}
		var d map[string]string
		_ = json.Unmarshal(e.Data, &d)
		if d["key"] == "preset" {
			preset = d["value"]
		}
	}
	return preset
}

func countPresetBuild(store *eventstore.Store, sid string) int {
	evs, err := store.ReadAfter(sid, -1)
	if err != nil {
		return 0
	}
	n := 0
	for _, e := range evs {
		if e.Type != "policy/set" {
			continue
		}
		var d map[string]string
		_ = json.Unmarshal(e.Data, &d)
		if d["key"] == "preset" && d["value"] == "build" {
			n++
		}
	}
	return n
}

func askExitPlanAsync(srv *Server, sid string) <-chan *rpcResponse {
	ch := make(chan *rpcResponse, 1)
	params := json.RawMessage(`{"toolName":"exit_plan","action":"plan.exit","resource":"plan","reason":"implement plan","callId":"c-exit"}`)
	go func() {
		ch <- srv.handlePermissionAsk(context.Background(), json.RawMessage(`"ask-1"`), params, sid)
	}()
	return ch
}

func waitExitPlanPending(t *testing.T, srv *Server) PendingApprovalInfo {
	t.Helper()
	deadline := time.Now().Add(2 * time.Second)
	for time.Now().Before(deadline) {
		items := srv.ListPendingApprovals()
		if len(items) > 0 {
			return items[0]
		}
		time.Sleep(5 * time.Millisecond)
	}
	t.Fatal("timed out waiting for pending approval")
	return PendingApprovalInfo{}
}

func TestExitPlanRespondApprovalTransitionsPresetAtomically(t *testing.T) {
	sid := "ses_ep_allow"
	srv, store := newExitPlanBrokerServer(t, sid, ModeReal)
	if _, err := store.Append(sid, []eventstore.EventInput{{Type: "policy/set", Data: map[string]string{"key": "preset", "value": "plan"}}}); err != nil {
		t.Fatal(err)
	}
	ch := askExitPlanAsync(srv, sid)
	p := waitExitPlanPending(t, srv)
	if p.ToolName != "exit_plan" || p.SuggestedRule != nil {
		t.Fatalf("unexpected exit_plan approval card: %+v", p)
	}
	if got := foldPresetInStore(t, store, sid); got != "plan" {
		t.Fatalf("preset changed before approval: %s", got)
	}
	res, err := srv.RespondApproval(p.ApprovalID, "allow", nil)
	if err != nil {
		t.Fatal(err)
	}
	if res.Outcome != "allowed-once" {
		t.Fatalf("outcome = %s, want allowed-once", res.Outcome)
	}
	chRes := <-ch
	if chRes.Error != nil {
		t.Fatalf("permission.ask error: %+v", chRes.Error)
	}
	got, ok := chRes.Result.(ApprovalResult)
	if !ok || got.PolicyDigest != res.PolicyDigest {
		t.Fatalf("kernel result digest mismatch: %+v vs %+v", chRes.Result, res)
	}
	if p := foldPresetInStore(t, store, sid); p != "build" {
		t.Fatalf("preset after approve = %s, want build", p)
	}
	freshDigest, _, _, _ := srv.foldedPolicy(sid)
	if res.PolicyDigest != freshDigest {
		t.Fatalf("returned PolicyDigest %s != folded %s", res.PolicyDigest, freshDigest)
	}
	if _, err := srv.RespondApproval(p.ApprovalID, "allow", nil); err == nil {
		t.Fatal("second RespondApproval should fail")
	}
	if n := countPresetBuild(store, sid); n != 1 {
		t.Fatalf("policy/set preset=build count = %d, want 1", n)
	}
}

func TestExitPlanRejectOrNonExitToolKeepsPlanPreset(t *testing.T) {
	sid := "ses_ep_reject"
	srv, store := newExitPlanBrokerServer(t, sid, ModeReal)
	if _, err := store.Append(sid, []eventstore.EventInput{{Type: "policy/set", Data: map[string]string{"key": "preset", "value": "plan"}}}); err != nil {
		t.Fatal(err)
	}
	ch := askExitPlanAsync(srv, sid)
	p := waitExitPlanPending(t, srv)
	if _, err := srv.RespondApproval(p.ApprovalID, "deny", nil); err != nil {
		t.Fatal(err)
	}
	_ = <-ch
	if got := foldPresetInStore(t, store, sid); got != "plan" {
		t.Fatalf("rejected exit_plan changed preset to %s", got)
	}
	if n := countPresetBuild(store, sid); n != 0 {
		t.Fatal("rejected exit_plan wrote policy/set build")
	}

	params := json.RawMessage(`{"toolName":"shell","action":"shell","resource":"ls","reason":"ls"}`)
	ch2 := make(chan *rpcResponse, 1)
	go func() {
		ch2 <- srv.handlePermissionAsk(context.Background(), json.RawMessage(`"ask-2"`), params, sid)
	}()
	deadline := time.Now().Add(2 * time.Second)
	for time.Now().Before(deadline) {
		if len(srv.ListPendingApprovals()) > 0 {
			break
		}
		time.Sleep(5 * time.Millisecond)
	}
	items := srv.ListPendingApprovals()
	if len(items) == 0 {
		t.Fatal("shell approval not pending")
	}
	if _, err := srv.RespondApproval(items[0].ApprovalID, "allow", nil); err != nil {
		t.Fatal(err)
	}
	_ = <-ch2
	if got := foldPresetInStore(t, store, sid); got != "plan" {
		t.Fatalf("shell approval changed plan preset to %s", got)
	}
}

func TestExitPlanDryRunTransitionsPolicy(t *testing.T) {
	sid := "ses_ep_dry"
	srv, store := newExitPlanBrokerServer(t, sid, ModeDryRun)
	if _, err := store.Append(sid, []eventstore.EventInput{{Type: "policy/set", Data: map[string]string{"key": "preset", "value": "plan"}}}); err != nil {
		t.Fatal(err)
	}
	params := json.RawMessage(`{"toolName":"exit_plan","action":"plan.exit","resource":"plan","reason":"implement"}`)
	resp := srv.handlePermissionAsk(context.Background(), json.RawMessage(`"ask-dry"`), params, sid)
	if resp.Error != nil {
		t.Fatalf("dry-run exit_plan error: %+v", resp.Error)
	}
	got, ok := resp.Result.(ApprovalResult)
	if !ok || got.Outcome != "allowed-once" {
		t.Fatalf("dry-run exit_plan result: %+v", resp.Result)
	}
	if p := foldPresetInStore(t, store, sid); p != "build" {
		t.Fatalf("dry-run approved exit_plan preset = %s, want build", p)
	}
	freshDigest, _, _, _ := srv.foldedPolicy(sid)
	if got.PolicyDigest != freshDigest {
		t.Fatalf("dry-run digest %s != folded %s", got.PolicyDigest, freshDigest)
	}
}