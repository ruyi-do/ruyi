package provider

import (
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestRegistryConfigAndNoSecretLeak(t *testing.T) {
	dir := t.TempDir()
	authPath := filepath.Join(dir, "auth.json")
	cfgPath := filepath.Join(dir, "ruyi.json")
	_ = os.WriteFile(authPath, []byte(`{"moonshot":{"key":"sk-auth-secret"}}`), 0o600)
	_ = os.WriteFile(cfgPath, []byte(`{
		"model": "custom/coder",
		"providers": {
			"siliconflow": {"enabled": false},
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
	if _, _, ok := r.ResolveAuth("moonshot"); !ok {
		t.Fatal("expected moonshot configured from auth.json")
	}
	if _, src, ok := r.ResolveAuth("ollama"); !ok || src != "optional" {
		t.Fatalf("expected ollama optional, got src=%s ok=%v", src, ok)
	}
	if got := r.ResolveHeaders("custom")["x-team"]; got != "core" {
		t.Fatalf("expected header interpolation 'core', got %q", got)
	}
	if models := r.ListModels("custom"); len(models) != 1 || models[0].ID != "custom/coder" {
		t.Fatalf("unexpected custom models: %+v", models)
	}
	parsed := ParseModelRef("openrouter/anthropic/claude-sonnet-4", "deepseek")
	if parsed.ProviderID != "openrouter" || parsed.ModelID != "anthropic/claude-sonnet-4" {
		t.Fatalf("unexpected parsed ref: %+v", parsed)
	}

	// ReloadAuth should pick up newly written keys from auth.json.
	if _, _, ok := r.ResolveAuth("zhipu"); ok {
		t.Fatal("expected zhipu unconfigured before reload")
	}
	_ = os.WriteFile(authPath, []byte(`{"moonshot":{"key":"sk-auth-secret"},"zhipu":{"key":"sk-zhipu-reloaded"}}`), 0o600)
	r.ReloadAuth()
	key, src, ok := r.ResolveAuth("zhipu")
	if !ok || src != "auth-file" || key != "sk-zhipu-reloaded" {
		t.Fatalf("expected zhipu reloaded from auth-file, got ok=%v src=%s key=%q", ok, src, key)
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
	_ = os.WriteFile(authStrPath, []byte(`{"dashscope":"sk-dash-str"}`), 0o600)
	_ = os.WriteFile(cfgKeyPath, []byte(`{"providers":{"openai":{"apiKey":"{env:CFG_OAI}"}}}`), 0o600)
	r2 := NewRegistry(RegistryOptions{
		Env:          map[string]string{"CFG_OAI": "sk-oai-cfg"},
		AuthFilePath: authStrPath,
		ConfigPaths:  []string{cfgKeyPath},
	})
	if k, s, ok := r2.ResolveAuth("dashscope"); !ok || s != "auth-file" || k != "sk-dash-str" {
		t.Fatalf("unexpected dashscope auth: ok=%v src=%s key=%q", ok, s, k)
	}
	if k, s, ok := r2.ResolveAuth("openai"); !ok || s != "config" || k != "sk-oai-cfg" {
		t.Fatalf("unexpected openai config auth: ok=%v src=%s key=%q", ok, s, k)
	}
}
