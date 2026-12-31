package httpapi

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"

	"ruyi.local/host/provider"
)

func TestCustomProviderCRUDAndHealthAPI(t *testing.T) {
	dir := t.TempDir()
	cfgPath := filepath.Join(dir, "ruyi.json")
	initial := map[string]any{
		"model": "deepseek/deepseek-flash",
		"routing": map[string]any{
			"maxRetries": 2,
			"fallbacks":  map[string][]string{"deepseek/deepseek-flash": {"acme/chat-1"}},
		},
		"customUnrelatedKey": "keep-me",
	}
	rawInit, _ := json.Marshal(initial)
	if err := os.WriteFile(cfgPath, rawInit, 0o600); err != nil {
		t.Fatal(err)
	}
	reg := provider.NewRegistry(provider.RegistryOptions{
		Env:          map[string]string{},
		AuthFilePath: filepath.Join(dir, "auth.json"),
		ConfigPaths:  []string{cfgPath},
	})
	srv := httptest.NewServer(New(Options{Providers: reg}))
	defer srv.Close()

	// Create custom provider.
	putBody, _ := json.Marshal(map[string]any{
		"name":           "Acme LLM",
		"baseUrl":        "https://api.acme.example/v1/",
		"apiKey":         "sk-acme-secret",
		"protocol":       "openai",
		"thinkingFormat": "reasoning-effort",
		"models": map[string]any{
			"chat-1": map[string]any{"name": "Acme Chat 1", "contextLimit": 64000, "outputLimit": 4096, "reasoning": true, "toolCall": true},
		},
	})
	req, _ := http.NewRequest(http.MethodPut, srv.URL+"/providers/acme", bytes.NewReader(putBody))
	req.Header.Set("Content-Type", "application/json")
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("PUT /providers/acme status = %d", resp.StatusCode)
	}
	var putRes struct {
		Provider provider.ProviderSummary `json:"provider"`
		Models   []provider.ModelSummary  `json:"models"`
	}
	if err := json.NewDecoder(resp.Body).Decode(&putRes); err != nil {
		t.Fatal(err)
	}
	if putRes.Provider.ID != "acme" || putRes.Provider.Source != "custom" || !putRes.Provider.Configured || putRes.Provider.ModelCount != 1 {
		t.Fatalf("unexpected provider summary: %+v", putRes.Provider)
	}
	if putRes.Provider.BaseURL != "https://api.acme.example/v1" {
		t.Fatalf("baseUrl not trimmed: %q", putRes.Provider.BaseURL)
	}
	if len(putRes.Models) != 1 || putRes.Models[0].ID != "acme/chat-1" {
		t.Fatalf("unexpected models: %+v", putRes.Models)
	}

	// Update without apiKey or models preserves stored apiKey and models.
	updateNoModelsBody, _ := json.Marshal(map[string]any{
		"name":    "Acme Kept",
		"baseUrl": "https://api.acme.example/v1",
	})
	reqKeep, _ := http.NewRequest(http.MethodPut, srv.URL+"/providers/acme", bytes.NewReader(updateNoModelsBody))
	keepResp, err := http.DefaultClient.Do(reqKeep)
	if err != nil {
		t.Fatal(err)
	}
	defer keepResp.Body.Close()
	if keepResp.StatusCode != http.StatusOK {
		t.Fatalf("update without models status = %d", keepResp.StatusCode)
	}
	if models := reg.ListModels("acme"); len(models) != 1 || models[0].ID != "acme/chat-1" {
		t.Fatalf("expected existing models preserved on update, got %+v", models)
	}

	// Update without apiKey preserves stored apiKey.
	updateBody, _ := json.Marshal(map[string]any{
		"name":    "Acme Renamed",
		"baseUrl": "https://api.acme.example/v1",
		"models": map[string]any{
			"chat-1": map[string]any{"name": "Acme Chat 1"},
			"chat-2": map[string]any{"name": "Acme Chat 2"},
		},
	})
	req2, _ := http.NewRequest(http.MethodPut, srv.URL+"/providers/acme", bytes.NewReader(updateBody))
	resp2, err := http.DefaultClient.Do(req2)
	if err != nil {
		t.Fatal(err)
	}
	defer resp2.Body.Close()
	if resp2.StatusCode != http.StatusOK {
		t.Fatalf("update status = %d", resp2.StatusCode)
	}
	if key, _, ok := reg.ResolveAuth("acme"); !ok || key != "sk-acme-secret" {
		t.Fatalf("expected apiKey preserved on update, got (%q, %v)", key, ok)
	}

	// Unrelated key in ruyi.json is preserved.
	diskRaw, err := os.ReadFile(cfgPath)
	if err != nil {
		t.Fatal(err)
	}
	var disk map[string]any
	if err := json.Unmarshal(diskRaw, &disk); err != nil {
		t.Fatal(err)
	}
	if disk["customUnrelatedKey"] != "keep-me" {
		t.Fatalf("unrelated key lost: %+v", disk)
	}

	// GET /providers/health returns routing and health snapshot.
	reg.Health().RecordFailure("deepseek/deepseek-flash", "RATE_LIMITED", 429, "limit")
	hResp, err := http.Get(srv.URL + "/providers/health")
	if err != nil {
		t.Fatal(err)
	}
	defer hResp.Body.Close()
	if hResp.StatusCode != http.StatusOK {
		t.Fatalf("GET /providers/health status = %d", hResp.StatusCode)
	}
	var healthDoc struct {
		Routing provider.RoutingConfig `json:"routing"`
		Health  []provider.ModelHealth `json:"health"`
	}
	if err := json.NewDecoder(hResp.Body).Decode(&healthDoc); err != nil {
		t.Fatal(err)
	}
	if healthDoc.Routing.MaxRetries != 2 || len(healthDoc.Health) != 1 || healthDoc.Health[0].TotalFailures != 1 {
		t.Fatalf("unexpected health response: %+v", healthDoc)
	}

	// Deleting a builtin provider is rejected.
	delBuiltin, _ := http.NewRequest(http.MethodDelete, srv.URL+"/providers/deepseek", nil)
	bResp, err := http.DefaultClient.Do(delBuiltin)
	if err != nil {
		t.Fatal(err)
	}
	defer bResp.Body.Close()
	if bResp.StatusCode != http.StatusBadRequest {
		t.Fatalf("DELETE builtin status = %d, want 400", bResp.StatusCode)
	}

	// Delete custom provider removes it from memory and disk.
	delCustom, _ := http.NewRequest(http.MethodDelete, srv.URL+"/providers/acme", nil)
	cResp, err := http.DefaultClient.Do(delCustom)
	if err != nil {
		t.Fatal(err)
	}
	defer cResp.Body.Close()
	if cResp.StatusCode != http.StatusOK {
		t.Fatalf("DELETE custom status = %d, want 200", cResp.StatusCode)
	}
	if _, ok := reg.GetProvider("acme"); ok {
		t.Fatal("acme should be deleted from registry")
	}

	// Invalid provider ID / URL rejected.
	badReq, _ := http.NewRequest(http.MethodPut, srv.URL+"/providers/INVALID!", bytes.NewReader([]byte(`{"baseUrl":"ftp://bad"}`)))
	badResp, err := http.DefaultClient.Do(badReq)
	if err != nil {
		t.Fatal(err)
	}
	defer badResp.Body.Close()
	if badResp.StatusCode != http.StatusBadRequest {
		t.Fatalf("invalid provider status = %d, want 400", badResp.StatusCode)
	}
}

func TestCustomProviderPutAutoDiscoversAnthropicModels(t *testing.T) {
	var gotKey string
	upstream := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/v1/models" {
			http.NotFound(w, r)
			return
		}
		gotKey = r.Header.Get("x-api-key")
		w.Header().Set("Content-Type", "application/json")
		_, _ = w.Write([]byte(`{
			"data": [
				{"id": "claude-a", "display_name": "Claude A"},
				{"id": "claude-b", "display_name": "Claude B"}
			],
			"has_more": false
		}`))
	}))
	defer upstream.Close()

	dir := t.TempDir()
	reg := provider.NewRegistry(provider.RegistryOptions{
		Env:          map[string]string{},
		AuthFilePath: filepath.Join(dir, "auth.json"),
		ConfigPaths:  []string{filepath.Join(dir, "ruyi.json")},
	})
	srv := httptest.NewServer(New(Options{Providers: reg}))
	defer srv.Close()

	body, _ := json.Marshal(map[string]any{
		"name":           "Anthropic Gateway",
		"baseUrl":        upstream.URL,
		"apiKey":         "sk-anth-http",
		"protocol":       "anthropic",
		"thinkingFormat": "anthropic-budget",
	})
	req, _ := http.NewRequest(http.MethodPut, srv.URL+"/providers/anth-gw", bytes.NewReader(body))
	req.Header.Set("Content-Type", "application/json")
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("PUT status = %d", resp.StatusCode)
	}
	var payload struct {
		Provider provider.ProviderSummary `json:"provider"`
		Models   []provider.ModelSummary  `json:"models"`
	}
	if err := json.NewDecoder(resp.Body).Decode(&payload); err != nil {
		t.Fatal(err)
	}
	if payload.Provider.ModelCount != 2 || len(payload.Models) != 2 {
		t.Fatalf("unexpected discovery result: %+v", payload)
	}
	if gotKey != "sk-anth-http" {
		t.Fatalf("x-api-key = %q, want saved apiKey", gotKey)
	}
	if payload.Models[0].ID != "anth-gw/claude-a" || payload.Models[1].ID != "anth-gw/claude-b" {
		t.Fatalf("unexpected discovered models: %+v", payload.Models)
	}

	reloaded := provider.NewRegistry(provider.RegistryOptions{
		Env:          map[string]string{},
		AuthFilePath: filepath.Join(dir, "auth.json"),
		ConfigPaths:  []string{filepath.Join(dir, "ruyi.json")},
	})
	models := reloaded.ListModels("anth-gw")
	if len(models) != 2 || models[0].ID != "anth-gw/claude-a" || models[1].ID != "anth-gw/claude-b" {
		t.Fatalf("discovered models did not survive reload: %+v", models)
	}
}
