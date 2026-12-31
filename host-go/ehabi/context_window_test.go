package ehabi

import (
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"testing"

	"ruyi.local/host/eventstore"
	"ruyi.local/host/provider"
)

func TestServerContextWindowTracksActiveRoute(t *testing.T) {
	cfgPath := filepath.Join(t.TempDir(), "ruyi.json")
	cfgJSON, _ := json.Marshal(map[string]any{
		"providers": map[string]any{
			"acme": map[string]any{
				"name":         "Acme",
				"baseUrl":      "https://example.com/v1",
				"authOptional": true,
				"models": map[string]any{
					"big":   map[string]any{"contextLimit": 777000},
					"small": map[string]any{"contextLimit": 32000},
				},
			},
		},
	})
	if err := os.WriteFile(cfgPath, cfgJSON, 0o600); err != nil {
		t.Fatal(err)
	}
	reg := provider.NewRegistry(provider.RegistryOptions{
		AuthFilePath: "/nonexistent/auth.json",
		ConfigPaths:  []string{cfgPath},
		DefaultModel: "acme/big",
	})
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()
	root := t.TempDir()
	if _, err := store.OpenSession("ses_window", []string{root}, ModeReal); err != nil {
		t.Fatal(err)
	}
	srv := NewServer(Options{
		Store:          store,
		Providers:      reg,
		WorkspaceRoots: []string{root},
		InitialModel:   "acme/big",
	})
	ctx := context.Background()
	initResp := srv.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":1,"method":"ehabi.initialize","params":{"protocolVersion":"1","sessionId":"ses_window"}}`))
	if initResp == nil || initResp.Error != nil {
		t.Fatalf("initialize failed: %+v", initResp)
	}
	initRes := initResp.Result.(map[string]any)
	if got := initRes["contextWindow"]; got != 777000 {
		t.Fatalf("initialize contextWindow = %#v, want 777000", got)
	}

	if _, err := store.Append("ses_window", []eventstore.EventInput{{
		Type: "policy/set",
		Data: map[string]string{"key": "route", "value": "acme/small"},
	}}); err != nil {
		t.Fatal(err)
	}
	policyResp := srv.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":2,"method":"policy.get","params":{}}`))
	if policyResp == nil || policyResp.Error != nil {
		t.Fatalf("policy.get failed: %+v", policyResp)
	}
	policyRes := policyResp.Result.(map[string]any)
	if policyRes["route"] != "acme/small" {
		t.Fatalf("policy route = %#v, want acme/small", policyRes["route"])
	}
	if got := policyRes["contextWindow"]; got != 32000 {
		t.Fatalf("policy contextWindow = %#v, want 32000", got)
	}
}

func TestServerExplicitContextWindowOverrideWins(t *testing.T) {
	cfgPath := filepath.Join(t.TempDir(), "ruyi.json")
	cfgJSON, _ := json.Marshal(map[string]any{
		"providers": map[string]any{
			"acme": map[string]any{
				"name":         "Acme",
				"baseUrl":      "https://example.com/v1",
				"authOptional": true,
				"models":       map[string]any{"big": map[string]any{"contextLimit": 777000}},
			},
		},
	})
	if err := os.WriteFile(cfgPath, cfgJSON, 0o600); err != nil {
		t.Fatal(err)
	}
	reg := provider.NewRegistry(provider.RegistryOptions{
		AuthFilePath: "/nonexistent/auth.json",
		ConfigPaths:  []string{cfgPath},
		DefaultModel: "acme/big",
	})
	srv := NewServer(Options{
		Providers:      reg,
		WorkspaceRoots: []string{t.TempDir()},
		ContextWindow:  64000,
		InitialModel:   "acme/big",
	})
	initResp := srv.Handle(context.Background(), []byte(`{"jsonrpc":"2.0","id":1,"method":"ehabi.initialize","params":{"protocolVersion":"1","sessionId":"ses_override"}}`))
	if initResp == nil || initResp.Error != nil {
		t.Fatalf("initialize failed: %+v", initResp)
	}
	if got := initResp.Result.(map[string]any)["contextWindow"]; got != 64000 {
		t.Fatalf("override contextWindow = %#v, want 64000", got)
	}
}
