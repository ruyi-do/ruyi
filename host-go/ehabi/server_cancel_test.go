package ehabi

import (
	"context"
	"encoding/json"
	"testing"
)

func TestServerAndSessionManagerCancelAndStreams(t *testing.T) {
	srv := NewServer(Options{})
	if n := srv.CancelActive(); n != 0 {
		t.Fatalf("expected 0 cancelled on empty server, got %d", n)
	}
	ctx1, cleanup1 := srv.trackActive(context.Background(), json.RawMessage(`1`), "eff_1")
	defer cleanup1()
	if n := srv.CancelActive(); n == 0 {
		t.Fatal("expected tracked entry cancelled")
	}
	if ctx1.Err() == nil {
		t.Fatal("expected tracked context cancelled")
	}

	mgr := NewSessionManager(nil, nil, nil, "", "")
	if mgr.IsLive("ses_x") || mgr.GetServer("ses_x") != nil || mgr.CancelActive("ses_x") != 0 {
		t.Fatal("empty SessionManager must report non-live and 0 cancelled")
	}
	var got []string
	unsub := mgr.SubscribeStream(func(sid, eff, kind, text string) {
		got = append(got, sid+":"+eff+":"+kind+":"+text)
	})
	mgr.EmitStream("ses_1", "eff_1", "text-delta", "hi")
	unsub()
	mgr.EmitStream("ses_1", "eff_1", "text-delta", "ignored")
	if len(got) != 1 || got[0] != "ses_1:eff_1:text-delta:hi" {
		t.Fatalf("unexpected stream events: %v", got)
	}

	_, cancel := context.WithCancel(context.Background())
	s2 := NewServer(Options{})
	ctx2, cl2 := s2.trackActive(context.Background(), json.RawMessage(`2`), "eff_2")
	defer cl2()
	mgr.mu.Lock()
	mgr.sessions["ses_live"] = &liveEntry{cancel: cancel, server: s2}
	mgr.mu.Unlock()

	if !mgr.IsLive("ses_live") || mgr.GetServer("ses_live") != s2 {
		t.Fatal("expected live session visible")
	}
	if n := mgr.CancelActive("ses_live"); n == 0 || ctx2.Err() == nil {
		t.Fatalf("expected SessionManager.CancelActive to cancel active ctx, n=%d err=%v", n, ctx2.Err())
	}
	mgr.StopSession("ses_live")
	if mgr.IsLive("ses_live") {
		t.Fatal("expected session removed after StopSession")
	}
}
