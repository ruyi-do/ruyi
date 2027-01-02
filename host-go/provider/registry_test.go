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

func TestBuiltinProvidersIncludeDeepSeekMagpieAndAnthropic(t *testing.T) {
	r := NewRegistry(RegistryOptions{
		Env:          map[string]string{},
		AuthFilePath: filepath.Join(t.TempDir(), "auth.json"),
	})
	ps := r.ListProviders()
	if len(ps) != 3 {
		t.Fatalf("expected exactly 3 builtin providers, got %d: %+v", len(ps), ps)
	}
	if ps[0].ID != "anthropic" || ps[1].ID != "deepseek" || ps[2].ID != "magpie" {
		t.Fatalf("unexpected builtin providers: %+v", ps)
	}
	if ps[2].BaseURL != "http://127.0.0.1:3425/v1" {
		t.Fatalf("unexpected magpie default baseURL: %q", ps[2].BaseURL)
	}
	if !ps[2].AuthOptional {
		t.Fatal("expected magpie AuthOptional=true")
	}
	if ps[1].Protocol != "" || ps[2].Protocol != "" {
		t.Fatalf("deepseek and magpie must stay on the OpenAI-compatible protocol, got %+v", ps)
	}
	anthropic := ps[0]
	if anthropic.Protocol != "anthropic" {
		t.Fatalf("expected builtin anthropic protocol=anthropic, got %q", anthropic.Protocol)
	}
	if anthropic.BaseURL != "https://api.anthropic.com" {
		t.Fatalf("unexpected anthropic baseURL: %q", anthropic.BaseURL)
	}
	if anthropic.AuthOptional {
		t.Fatal("builtin anthropic must require an API key")
	}
	if len(anthropic.Env) != 1 || anthropic.Env[0] != "ANTHROPIC_API_KEY" {
		t.Fatalf("unexpected anthropic env: %+v", anthropic.Env)
	}
	if anthropic.ModelCount == 0 {
		t.Fatal("builtin anthropic must ship model definitions")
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

func TestBuiltinAnthropicModelsAreDeclared(t *testing.T) {
	r := NewRegistry(RegistryOptions{
		Env:          map[string]string{},
		AuthFilePath: filepath.Join(t.TempDir(), "auth.json"),
	})
	def, ok := r.GetProvider("anthropic")
	if !ok {
		t.Fatal("anthropic provider missing")
	}
	for _, id := range []string{"claude-sonnet-5-6", "claude-opus-5-6"} {
		m, ok := def.Models[id]
		if !ok {
			t.Fatalf("builtin anthropic model %q missing", id)
		}
		if m.ContextLimit <= 0 || m.OutputLimit <= 0 {
			t.Fatalf("builtin anthropic model %q must declare context/output limits: %+v", id, m)
		}
		if !m.Vision || !m.ToolCall || !m.Reasoning {
			t.Fatalf("builtin anthropic model %q must declare vision, toolCall and reasoning: %+v", id, m)
		}
	}
	if _, _, configured := r.ResolveAuth("anthropic"); configured {
		t.Fatal("anthropic must not be configured without ANTHROPIC_API_KEY")
	}
}

func TestCustomProviderConfigMergesProtocol(t *testing.T) {
	dir := t.TempDir()
	cfgPath := filepath.Join(dir, "ruyi.json")
	_ = os.WriteFile(cfgPath, []byte(`{
		"providers": {
			"gateway": {
				"name": "Anthropic Gateway",
				"baseUrl": "https://gw.example.com",
				"protocol": "anthropic",
				"env": ["GW_ANTHROPIC_KEY"],
				"models": {"claude-custom": {"contextLimit": 200000, "vision": true, "toolCall": true, "reasoning": true}}
			}
		}
	}`), 0o600)
	r := NewRegistry(RegistryOptions{
		Env:          map[string]string{},
		AuthFilePath: filepath.Join(dir, "auth.json"),
		ConfigPaths:  []string{cfgPath},
	})
	def, ok := r.GetProvider("gateway")
	if !ok || def.Protocol != "anthropic" {
		t.Fatalf("expected custom provider protocol=anthropic, got %+v ok=%v", def, ok)
	}
	if def.BaseURL != "https://gw.example.com" {
		t.Fatalf("unexpected custom provider baseURL: %q", def.BaseURL)
	}
	found := false
	for _, ps := range r.ListProviders() {
		if ps.ID == "gateway" {
			found = true
			if ps.Protocol != "anthropic" {
				t.Fatalf("expected gateway summary protocol=anthropic, got %q", ps.Protocol)
			}
		}
	}
	if !found {
		t.Fatal("gateway provider missing from ListProviders")
	}
	// A custom provider without protocol must keep the default OpenAI-compatible protocol.
	if plain, ok := r.GetProvider("deepseek"); !ok || plain.Protocol != "" {
		t.Fatalf("deepseek protocol must remain empty, got %+v ok=%v", plain, ok)
	}
}

func TestCustomProviderConfigPassesThroughResponsesAndGeminiProtocols(t *testing.T) {
	dir := t.TempDir()
	cfgPath := filepath.Join(dir, "ruyi.json")
	_ = os.WriteFile(cfgPath, []byte(`{
		"providers": {
			"openai-responses": {
				"name": "OpenAI Responses",
				"baseUrl": "https://api.openai.com/v1/",
				"protocol": "responses",
				"env": ["OPENAI_API_KEY"],
				"models": {"custom-responses-model": {"contextLimit": 400000, "outputLimit": 128000, "vision": true, "toolCall": true, "reasoning": true}}
			},
			"google-gemini": {
				"name": "Google Gemini",
				"baseUrl": "https://generativelanguage.googleapis.com",
				"protocol": "gemini",
				"env": ["GEMINI_API_KEY"],
				"models": {"custom-gemini-model": {"contextLimit": 1048576, "outputLimit": 65536, "vision": true, "toolCall": true, "reasoning": true}}
			},
			"future-protocol": {
				"baseUrl": "https://example.com",
				"protocol": "future-protocol",
				"models": {"custom-model": {}}
			}
		}
	}`), 0o600)
	r := NewRegistry(RegistryOptions{
		Env:          map[string]string{"OPENAI_API_KEY": "sk-openai", "GEMINI_API_KEY": "gem-key"},
		AuthFilePath: filepath.Join(dir, "auth.json"),
		ConfigPaths:  []string{cfgPath},
	})
	cases := []struct {
		id       string
		protocol string
		baseURL  string
		model    string
		key      string
	}{
		{"openai-responses", "responses", "https://api.openai.com/v1", "custom-responses-model", "sk-openai"},
		{"google-gemini", "gemini", "https://generativelanguage.googleapis.com", "custom-gemini-model", "gem-key"},
		{"future-protocol", "future-protocol", "https://example.com", "custom-model", ""},
	}
	summaries := map[string]ProviderSummary{}
	for _, ps := range r.ListProviders() {
		summaries[ps.ID] = ps
	}
	for _, tc := range cases {
		def, ok := r.GetProvider(tc.id)
		if !ok {
			t.Fatalf("custom provider %q missing", tc.id)
		}
		if def.Protocol != tc.protocol {
			t.Fatalf("provider %q protocol=%q, want unchanged %q", tc.id, def.Protocol, tc.protocol)
		}
		if def.BaseURL != tc.baseURL {
			t.Fatalf("provider %q baseURL=%q, want %q", tc.id, def.BaseURL, tc.baseURL)
		}
		if _, ok := def.Models[tc.model]; !ok {
			t.Fatalf("provider %q missing declared model %q", tc.id, tc.model)
		}
		ps, ok := summaries[tc.id]
		if !ok || ps.Protocol != tc.protocol {
			t.Fatalf("provider %q summary protocol=%q (present=%v), want %q", tc.id, ps.Protocol, ok, tc.protocol)
		}
		if tc.key != "" {
			key, source, configured := r.ResolveAuth(tc.id)
			if !configured || key != tc.key || source != "env" {
				t.Fatalf("provider %q auth=(%q,%q,%v), want env key", tc.id, key, source, configured)
			}
		}
	}
}

func TestConfigPatchOverridesProtocolOnBuiltin(t *testing.T) {
	dir := t.TempDir()
	cfgPath := filepath.Join(dir, "ruyi.json")
	_ = os.WriteFile(cfgPath, []byte(`{"providers":{"anthropic":{"baseUrl":"http://127.0.0.1:9999","protocol":"anthropic"}}}`), 0o600)
	r := NewRegistry(RegistryOptions{
		Env:          map[string]string{},
		AuthFilePath: filepath.Join(dir, "auth.json"),
		ConfigPaths:  []string{cfgPath},
	})
	def, ok := r.GetProvider("anthropic")
	if !ok || def.Protocol != "anthropic" || def.BaseURL != "http://127.0.0.1:9999" {
		t.Fatalf("unexpected patched anthropic provider: %+v ok=%v", def, ok)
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

func TestDiscoverAnthropicModels(t *testing.T) {
	requests := 0
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/v1/models" {
			http.NotFound(w, r)
			return
		}
		requests++
		if got := r.Header.Get("x-api-key"); got != "sk-anth-test" {
			t.Errorf("x-api-key = %q, want test key", got)
		}
		if got := r.Header.Get("anthropic-version"); got != "2023-06-01" {
			t.Errorf("anthropic-version = %q, want 2023-06-01", got)
		}
		if got := r.Header.Get("Authorization"); got != "" {
			t.Errorf("unexpected Authorization header: %q", got)
		}
		w.Header().Set("Content-Type", "application/json")
		switch requests {
		case 1:
			if got := r.URL.Query().Get("after_id"); got != "" {
				t.Errorf("first page after_id = %q, want empty", got)
			}
			_, _ = w.Write([]byte(`{
				"data": [
					{"id": "claude-a", "display_name": "Claude A"},
					{"id": "claude-b"}
				],
				"has_more": true,
				"last_id": "claude-b"
			}`))
		case 2:
			if got := r.URL.Query().Get("after_id"); got != "claude-b" {
				t.Errorf("second page after_id = %q, want claude-b", got)
			}
			_, _ = w.Write([]byte(`{
				"data": [{
					"id": "claude-c",
					"display_name": "Claude C",
					"context_window": 200000,
					"max_output_tokens": 8192,
					"reasoning": true,
					"tool_call": false,
					"vision": true
				}],
				"has_more": false
			}`))
		default:
			t.Errorf("unexpected extra models request #%d", requests)
		}
	}))
	defer srv.Close()

	dir := t.TempDir()
	cfgPath := filepath.Join(dir, "ruyi.json")
	_ = os.WriteFile(cfgPath, []byte(`{
		"providers": {
			"anth-gw": {
				"baseUrl": "`+srv.URL+`",
				"protocol": "anthropic",
				"env": ["ANTHROPIC_API_KEY"]
			}
		}
	}`), 0o600)
	r := NewRegistry(RegistryOptions{
		Env:          map[string]string{"ANTHROPIC_API_KEY": "sk-anth-test"},
		AuthFilePath: filepath.Join(dir, "auth.json"),
		ConfigPaths:  []string{cfgPath},
	})
	count, err := r.DiscoverModels(context.Background(), "anth-gw")
	if err != nil {
		t.Fatalf("DiscoverModels failed: %v", err)
	}
	if count != 3 || requests != 2 {
		t.Fatalf("count=%d requests=%d, want 3 and 2", count, requests)
	}
	byID := map[string]ModelSummary{}
	for _, model := range r.ListModels("anth-gw") {
		byID[model.ModelID] = model
	}
	if got := byID["claude-a"]; got.Name != "Claude A" || got.ContextLimit != 128000 || got.OutputLimit != 16384 || !got.ToolCall {
		t.Fatalf("unexpected claude-a: %+v", got)
	}
	if got := byID["claude-b"]; got.Name != "claude-b" {
		t.Fatalf("unexpected claude-b: %+v", got)
	}
	if got := byID["claude-c"]; got.Name != "Claude C" || got.ContextLimit != 200000 || got.OutputLimit != 8192 || !got.Reasoning || got.ToolCall || !got.Vision {
		t.Fatalf("unexpected claude-c: %+v", got)
	}
}

func TestDiscoverGeminiModels(t *testing.T) {
	requests := 0
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/v1beta/models" {
			http.NotFound(w, r)
			return
		}
		requests++
		if got := r.Header.Get("x-goog-api-key"); got != "gem-key-test" {
			t.Errorf("x-goog-api-key = %q, want test key", got)
		}
		if got := r.URL.Query().Get("key"); got != "" {
			t.Errorf("api key must not be sent in query string: %q", got)
		}
		w.Header().Set("Content-Type", "application/json")
		switch requests {
		case 1:
			if got := r.URL.Query().Get("pageToken"); got != "" {
				t.Errorf("first page pageToken = %q, want empty", got)
			}
			_, _ = w.Write([]byte(`{
				"models": [
					{
						"name": "models/gemini-pro",
						"displayName": "Gemini Pro",
						"inputTokenLimit": 1048576,
						"outputTokenLimit": 65536,
						"supportedGenerationMethods": ["generateContent", "countTokens"]
					},
					{
						"name": "models/text-embedding-004",
						"displayName": "Text Embedding",
						"supportedGenerationMethods": ["embedContent"]
					}
				],
				"nextPageToken": "page-2"
			}`))
		case 2:
			if got := r.URL.Query().Get("pageToken"); got != "page-2" {
				t.Errorf("second page pageToken = %q, want page-2", got)
			}
			_, _ = w.Write([]byte(`{
				"models": [{
					"name": "models/gemini-flash",
					"displayName": "Gemini Flash",
					"inputTokenLimit": 200000,
					"outputTokenLimit": 8192,
					"supportedGenerationMethods": ["generateContent"],
					"reasoning": true,
					"tool_call": false,
					"vision": true
				}]
			}`))
		default:
			t.Errorf("unexpected extra models request #%d", requests)
		}
	}))
	defer srv.Close()

	dir := t.TempDir()
	cfgPath := filepath.Join(dir, "ruyi.json")
	_ = os.WriteFile(cfgPath, []byte(`{
		"providers": {
			"gem-gw": {
				"baseUrl": "`+srv.URL+`",
				"protocol": "gemini",
				"env": ["GEMINI_API_KEY"]
			}
		}
	}`), 0o600)
	r := NewRegistry(RegistryOptions{
		Env:          map[string]string{"GEMINI_API_KEY": "gem-key-test"},
		AuthFilePath: filepath.Join(dir, "auth.json"),
		ConfigPaths:  []string{cfgPath},
	})
	count, err := r.DiscoverModels(context.Background(), "gem-gw")
	if err != nil {
		t.Fatalf("DiscoverModels failed: %v", err)
	}
	if count != 2 || requests != 2 {
		t.Fatalf("count=%d requests=%d, want 2 and 2", count, requests)
	}
	byID := map[string]ModelSummary{}
	for _, model := range r.ListModels("gem-gw") {
		byID[model.ModelID] = model
	}
	if _, ok := byID["text-embedding-004"]; ok {
		t.Fatal("embedding-only model must be filtered out")
	}
	if got := byID["gemini-pro"]; got.Name != "Gemini Pro" || got.ContextLimit != 1048576 || got.OutputLimit != 65536 {
		t.Fatalf("unexpected gemini-pro: %+v", got)
	}
	if got := byID["gemini-flash"]; got.Name != "Gemini Flash" || got.ContextLimit != 200000 || got.OutputLimit != 8192 || !got.Reasoning || got.ToolCall || !got.Vision {
		t.Fatalf("unexpected gemini-flash: %+v", got)
	}
}

func TestDiscoverModelsFallsBackToV1Models(t *testing.T) {
	var paths []string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		paths = append(paths, r.URL.Path)
		if r.URL.Path == "/models" {
			http.NotFound(w, r)
			return
		}
		if r.URL.Path != "/v1/models" {
			http.NotFound(w, r)
			return
		}
		if got := r.Header.Get("Authorization"); got != "Bearer sk-compat" {
			t.Errorf("Authorization = %q, want Bearer key", got)
		}
		w.Header().Set("Content-Type", "application/json")
		_, _ = w.Write([]byte(`{"data":[{"id":"gpt-test","name":"GPT Test","context_window":258000}]}`))
	}))
	defer srv.Close()

	dir := t.TempDir()
	cfgPath := filepath.Join(dir, "ruyi.json")
	_ = os.WriteFile(cfgPath, []byte(`{
		"providers": {
			"responses-gw": {
				"baseUrl": "`+srv.URL+`",
				"protocol": "responses",
				"env": ["COMPAT_API_KEY"]
			}
		}
	}`), 0o600)
	r := NewRegistry(RegistryOptions{
		Env:          map[string]string{"COMPAT_API_KEY": "sk-compat"},
		AuthFilePath: filepath.Join(dir, "auth.json"),
		ConfigPaths:  []string{cfgPath},
	})
	count, err := r.DiscoverModels(context.Background(), "responses-gw")
	if err != nil {
		t.Fatalf("DiscoverModels failed: %v", err)
	}
	if count != 1 {
		t.Fatalf("count = %d, want 1", count)
	}
	if len(paths) != 2 || paths[0] != "/models" || paths[1] != "/v1/models" {
		t.Fatalf("request paths = %v, want [/models /v1/models]", paths)
	}
	models := r.ListModels("responses-gw")
	if len(models) != 1 || models[0].ID != "responses-gw/gpt-test" || models[0].Name != "GPT Test" || models[0].ContextLimit != 258000 {
		t.Fatalf("unexpected discovered model: %+v", models)
	}
}

func TestRegistryContextLimitResolvesModelRefs(t *testing.T) {
	cfgPath := filepath.Join(t.TempDir(), "ruyi.json")
	_ = os.WriteFile(cfgPath, []byte(`{
		"model": "acme/nested/big",
		"providers": {
			"acme": {
				"name": "Acme",
				"baseUrl": "https://example.com/v1",
				"models": {
					"nested/big": {"contextLimit": 777000},
					"small": {"contextLimit": 32000}
				}
			}
		}
	}`), 0o600)
	r := NewRegistry(RegistryOptions{
		Env:          map[string]string{},
		AuthFilePath: filepath.Join(t.TempDir(), "auth.json"),
		ConfigPaths:  []string{cfgPath},
	})
	if got := r.ContextLimit("acme/nested/big"); got != 777000 {
		t.Fatalf("ContextLimit(acme/nested/big) = %d, want 777000", got)
	}
	if got := r.ContextLimit(""); got != 777000 {
		t.Fatalf("ContextLimit(default) = %d, want 777000", got)
	}
	if got := r.ContextLimit("acme/small"); got != 32000 {
		t.Fatalf("ContextLimit(acme/small) = %d, want 32000", got)
	}
	if got := r.ContextLimit("acme/missing"); got != 0 {
		t.Fatalf("ContextLimit(unknown model) = %d, want 0", got)
	}
	if got := r.ContextLimit("missing/model"); got != 0 {
		t.Fatalf("ContextLimit(unknown provider) = %d, want 0", got)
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

func TestDiscoverOpenAIModelsParsesPricing(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/v1/models" {
			http.NotFound(w, r)
			return
		}
		_, _ = w.Write([]byte(`{"data":[
			{"id":"paid-str","pricing":{"prompt":"0.00000015","completion":"0.0000006","input_cache_read":"0.000000003"}},
			{"id":"paid-num","pricing":{"prompt":0.0000003,"completion":0.0000012}},
			{"id":"free-zero","pricing":{"prompt":"0","completion":"0"}},
			{"id":"no-pricing"}
		]}`))
	}))
	defer srv.Close()

	r := NewRegistry(RegistryOptions{
		Env:          map[string]string{"MAGPIE_BASE_URL": srv.URL},
		AuthFilePath: filepath.Join(t.TempDir(), "auth.json"),
	})
	n, err := r.DiscoverOpenAIModels(context.Background(), "magpie")
	if err != nil {
		t.Fatalf("DiscoverOpenAIModels failed: %v", err)
	}
	if n != 4 {
		t.Fatalf("expected 4 models, got %d", n)
	}
	def, _ := r.GetProvider("magpie")
	paidStr := def.Models["paid-str"].Pricing
	if paidStr == nil || paidStr.InputPerMillion != 0.15 || paidStr.OutputPerMillion != 0.6 || paidStr.CacheReadPerMillion != 0.003 {
		t.Fatalf("unexpected paid-str pricing: %+v", paidStr)
	}
	paidNum := def.Models["paid-num"].Pricing
	if paidNum == nil || paidNum.InputPerMillion != 0.3 || paidNum.OutputPerMillion != 1.2 || paidNum.CacheReadPerMillion != 0 {
		t.Fatalf("unexpected paid-num pricing: %+v", paidNum)
	}
	if def.Models["free-zero"].Pricing != nil {
		t.Fatalf("expected nil pricing for zero-priced model, got %+v", def.Models["free-zero"].Pricing)
	}
	if def.Models["no-pricing"].Pricing != nil {
		t.Fatalf("expected nil pricing for unpriced model, got %+v", def.Models["no-pricing"].Pricing)
	}
}
