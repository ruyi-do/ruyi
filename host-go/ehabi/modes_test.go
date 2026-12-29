package ehabi

import "testing"

func TestModesWildcardSimulationAndFixtureStore(t *testing.T) {
	if NormalizeMode("dry-run") != ModeDryRun || NormalizeMode("replay") != ModeReplay || NormalizeMode("weird") != ModeReal {
		t.Fatal("unexpected NormalizeMode behavior")
	}
	if !wildcardMatch("git status *", "git status") || !wildcardMatch("git status *", "git status -s") {
		t.Fatal("expected shell prefix wildcard match")
	}
	if wildcardMatch("git status *", "git push") {
		t.Fatal("unexpected shell prefix wildcard match")
	}
	if !wildcardMatch("/ws/src/*", "/ws/src/a.go") || !wildcardMatch("exact", "exact") {
		t.Fatal("expected glob/exact match")
	}
	rules := []PolicyRule{{Action: "shell", Resource: "ls *"}}
	if got := simulatedPolicyDecision("shell", "ls -la", rules, "never"); got != "would_allow" {
		t.Fatalf("expected would_allow, got %s", got)
	}
	if got := simulatedPolicyDecision("shell", "rm -rf /", rules, "never"); got != "would_deny" {
		t.Fatalf("expected would_deny, got %s", got)
	}
	if got := simulatedPolicyDecision("shell", "pwd", nil, "ask"); got != "would_ask" {
		t.Fatalf("expected would_ask, got %s", got)
	}

	var nilStore *FixtureStore
	nilStore.RecordEffect("k", map[string]any{"ok": true})
	if _, ok := nilStore.GetEffect("k"); ok {
		t.Fatal("nil FixtureStore must miss")
	}
	fs := NewFixtureStore()
	fs.RecordEffect("k1", map[string]any{"ok": true})
	if rec, ok := fs.GetEffect("k1"); !ok || rec.(map[string]any)["ok"] != true {
		t.Fatalf("unexpected fixture lookup: rec=%v ok=%v", rec, ok)
	}
	if _, ok := fs.GetEffect("missing"); ok {
		t.Fatal("missing fixture key must return false")
	}
}
