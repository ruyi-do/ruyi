package provider

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestBuiltinProvidersOnlyDeepSeekAndMagpie(t *testing.T) {
	r := NewRegistry(RegistryOptions{
		Env:          map[string]string{},
		AuthFilePath: filepath.Join(t.TempDir(), "auth.json"),
	})
	ps := r.ListProviders()
	if len(ps) != 2 {
		t.Fatalf("expected exactly 2 builtin providers, got %d: %+v", len(ps), ps)
	}
	if ps[0].ID != "deepseek" || ps[1].ID != "magpie" {
		t.Fatalf("unexpected builtin providers: %+v", ps)
	}
	if ps[1].BaseURL != "http://127.0.0.1:3425/v1" {
		t.Fatalf("unexpected magpie default baseURL: %q", ps[1].BaseURL)
	}
	if !ps[1].AuthOptional {
		t.Fatal("expected magpie AuthOptional=true")
	}

	// MAGPIE_BASE_URL without /v1 should be normalized automatically.
	rNorm := NewRegistry(RegistryOptions{
		Env:          map[string]string{"MAGPIE_BASE_URL": "http://127.0.0.1:4000/"},
		AuthFilePath: filepath.Join(t.TempDir(), "auth.json"),
	})
	if def, ok := rNorm.GetProvider("magpie"); !ok || def.BaseURL != "http://127.0.0.1:4000/v1" {
		t.Fatalf("expected normalized magpie baseURL http://127.0.0.1:4000/v1, got %+v ok=%v", def, ok)
	}
}

func TestBuiltinDeepSeekModelsDeclareVision(t *testing.T) {
	r := NewRegistry(RegistryOptions{
		Env:          map[string]string{},
		AuthFilePath: filepath.Join(t.TempDir(), "auth.json"),
	})
	def, ok := r.GetProvider("deepseek")
	if !ok {
		t.Fatal("deepseek provider missing")
	}
	for _, id := range []string{"deepseek-flash", "deepseek-chat", "deepseek-v4-pro"} {
		m, ok := def.Models[id]
		if !ok {
			t.Fatalf("builtin deepseek model %q missing", id)
		}
		if !m.Vision {
			t.Fatalf("builtin deepseek model %q must declare vision support", id)
		}
	}
}

func TestDiscoverOpenAIModelsForMagpie(t *testing.T) {
	var gotAuth string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/v1/models" {
			http.NotFound(w, r)
			return
		}
		gotAuth = r.Header.Get("Authorization")
		w.Header().Set("Content-Type", "application/json")
		_, _ = w.Write([]byte(`{
			"object": "list",
			"data": [
				{"id": "claude-sonnet-4", "owned_by": "anthropic", "context_window": 200000, "reasoning": true},
				{"id": "gpt-4.1", "owned_by": "openai", "context_window": 1047576}
			]
		}`))
	}))
	defer srv.Close()

	authPath := filepath.Join(t.TempDir(), "auth.json")
	_ = os.WriteFile(authPath, []byte(`{"magpie":{"key":"sk-magpie-test"}}`), 0o600)

	r := NewRegistry(RegistryOptions{
		Env:          map[string]string{"MAGPIE_BASE_URL": srv.URL + "/v1"},
		AuthFilePath: authPath,
	})
	count, err := r.DiscoverOpenAIModels(context.Background(), "magpie")
	if err != nil {
		t.Fatalf("DiscoverOpenAIModels failed: %v", err)
	}
	if count != 2 {
		t.Fatalf("expected 2 discovered models, got %d", count)
	}
	if gotAuth != "Bearer sk-magpie-test" {
		t.Fatalf("expected Bearer auth header, got %q", gotAuth)
	}
	models := r.ListModels("magpie")
	if len(models) != 2 {
		t.Fatalf("expected 2 listed magpie models, got %+v", models)
	}
	if models[0].ID != "magpie/claude-sonnet-4" || models[0].ContextLimit != 200000 || !models[0].Reasoning {
		t.Fatalf("unexpected first magpie model: %+v", models[0])
	}
	if models[1].ID != "magpie/gpt-4.1" || models[1].ContextLimit != 1047576 {
		t.Fatalf("unexpected second magpie model: %+v", models[1])
	}
}

func TestRegistryConfigAndNoSecretLeak(t *testing.T) {
	dir := t.TempDir()
	authPath := filepath.Join(dir, "auth.json")
	cfgPath := filepath.Join(dir, "ruyi.json")
	_ = os.WriteFile(authPath, []byte(`{"magpie":{"key":"sk-auth-secret"}}`), 0o600)
	_ = os.WriteFile(cfgPath, []byte(`{
		"model": "custom/coder",
		"providers": {
			"custom": {
				"name": "Custom GW",
				"baseUrl": "https://gw.example.com/v1/",
				"env": ["GW_KEY"],
				"headers": {"x-team": "{env:TEAM}"},
				"models": {"coder": {"contextLimit": 64000, "reasoning": true, "toolCall": true}}
			}
		}
	}`), 0o600)

	r := NewRegistry(RegistryOptions{
		Env:          map[string]string{"DEEPSEEK_API_KEY": "sk-env-secret", "GW_KEY": "sk-gw-secret", "TEAM": "core"},
		AuthFilePath: authPath,
		ConfigPaths:  []string{cfgPath},
	})
	if r.DefaultModel() != "custom/coder" {
		t.Fatalf("unexpected default model: %s", r.DefaultModel())
	}
	b, _ := json.Marshal(r.ListProviders())
	if strings.Contains(string(b), "sk-env-secret") || strings.Contains(string(b), "sk-auth-secret") || strings.Contains(string(b), "sk-gw-secret") {
		t.Fatal("secret leaked in ListProviders")
	}
	if key, src, ok := r.ResolveAuth("magpie"); !ok || src != "auth-file" || key != "sk-auth-secret" {
		t.Fatalf("expected magpie configured from auth.json, got ok=%v src=%s key=%q", ok, src, key)
	}
	rNoAuth := NewRegistry(RegistryOptions{
		Env:          map[string]string{},
		AuthFilePath: filepath.Join(dir, "empty-auth.json"),
	})
	if _, src, ok := rNoAuth.ResolveAuth("magpie"); !ok || src != "optional" {
		t.Fatalf("expected magpie optional when no key set, got src=%s ok=%v", src, ok)
	}
	if got := r.ResolveHeaders("custom")["x-team"]; got != "core" {
		t.Fatalf("expected header interpolation 'core', got %q", got)
	}
	if models := r.ListModels("custom"); len(models) != 1 || models[0].ID != "custom/coder" {
		t.Fatalf("unexpected custom models: %+v", models)
	}
	parsed := ParseModelRef("magpie/anthropic/claude-sonnet-4", "deepseek")
	if parsed.ProviderID != "magpie" || parsed.ModelID != "anthropic/claude-sonnet-4" {
		t.Fatalf("unexpected parsed ref: %+v", parsed)
	}

	// ReloadAuth should pick up newly written keys from auth.json.
	if _, _, ok := rNoAuth.ResolveAuth("deepseek"); ok {
		t.Fatal("expected deepseek unconfigured before reload")
	}
	_ = os.WriteFile(filepath.Join(dir, "empty-auth.json"), []byte(`{"deepseek":{"key":"sk-ds-reloaded"}}`), 0o600)
	rNoAuth.ReloadAuth()
	key, src, ok := rNoAuth.ResolveAuth("deepseek")
	if !ok || src != "auth-file" || key != "sk-ds-reloaded" {
		t.Fatalf("expected deepseek reloaded from auth-file, got ok=%v src=%s key=%q", ok, src, key)
	}

	def, found := r.GetProvider("custom")
	if !found || def.Name != "Custom GW" {
		t.Fatalf("GetProvider(custom) failed: %+v found=%v", def, found)
	}
	if _, found := r.GetProvider("nonexistent"); found {
		t.Fatal("GetProvider(nonexistent) must return false")
	}
	noSlash := ParseModelRef("deepseek-flash", "deepseek")
	if noSlash.ProviderID != "deepseek" || noSlash.ModelID != "deepseek-flash" {
		t.Fatalf("unexpected ParseModelRef without slash: %+v", noSlash)
	}
	// String-valued auth.json entry and config apiKey placeholder fallback.
	authStrPath := filepath.Join(dir, "auth-str.json")
	cfgKeyPath := filepath.Join(dir, "ruyi-key.json")
	_ = os.WriteFile(authStrPath, []byte(`{"deepseek":"sk-ds-str"}`), 0o600)
	_ = os.WriteFile(cfgKeyPath, []byte(`{"providers":{"magpie":{"apiKey":"{env:CFG_MP}"}}}`), 0o600)
	r2 := NewRegistry(RegistryOptions{
		Env:          map[string]string{"CFG_MP": "sk-mp-cfg"},
		AuthFilePath: authStrPath,
		ConfigPaths:  []string{cfgKeyPath},
	})
	if k, s, ok := r2.ResolveAuth("deepseek"); !ok || s != "auth-file" || k != "sk-ds-str" {
		t.Fatalf("unexpected deepseek auth: ok=%v src=%s key=%q", ok, s, k)
	}
	if k, s, ok := r2.ResolveAuth("magpie"); !ok || s != "config" || k != "sk-mp-cfg" {
		t.Fatalf("unexpected magpie config auth: ok=%v src=%s key=%q", ok, s, k)
	}
}

func TestDiscoverOpenAIModelsRejectsNonHTTPScheme(t *testing.T) {
	r := NewRegistry(RegistryOptions{
		Env:          map[string]string{"MAGPIE_BASE_URL": "file:///etc"},
		AuthFilePath: filepath.Join(t.TempDir(), "auth.json"),
	})
	if _, err := r.DiscoverOpenAIModels(context.Background(), "magpie"); err == nil || !strings.Contains(err.Error(), "invalid baseUrl scheme") {
		t.Fatalf("expected invalid scheme error, got %v", err)
	}
}

func TestResolveEnvPlaceholderFastPathAndMulti(t *testing.T) {
	lookup := func(k string) string {
		if k == "A" {
			return "alpha"
		}
		if k == "B" {
			return "beta"
		}
		return ""
	}
	if got := ResolveEnvPlaceholder("plain-value", lookup); got != "plain-value" {
		t.Fatalf("unexpected fast-path result: %q", got)
	}
	if got := ResolveEnvPlaceholder("{env:A}-{env:B}-{env:MISSING}", lookup); got != "alpha-beta-" {
		t.Fatalf("unexpected multi interpolation result: %q", got)
	}
}
