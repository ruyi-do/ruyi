package provider

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"log"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strings"
	"sync"
	"time"
)

const DefaultModelRef = "deepseek/deepseek-flash"

type ThinkingFormat string

const (
	ThinkingDeepSeekObject  ThinkingFormat = "deepseek-object"
	ThinkingReasoningEffort ThinkingFormat = "reasoning-effort"
	ThinkingAnthropicBudget ThinkingFormat = "anthropic-budget"
	ThinkingNone            ThinkingFormat = "none"
)

type ModelPricing struct {
	InputPerMillion     float64 `json:"inputPerMillion"`
	OutputPerMillion    float64 `json:"outputPerMillion"`
	CacheReadPerMillion float64 `json:"cacheReadPerMillion,omitempty"`
}

type ModelDefinition struct {
	ID           string `json:"id"`
	Name         string `json:"name"`
	ContextLimit int    `json:"contextLimit"`
	OutputLimit  int    `json:"outputLimit"`
	Reasoning    bool   `json:"reasoning"`
	ToolCall     bool   `json:"toolCall"`
	// Vision marks a model that accepts image_url content blocks. Models
	// without it get a text degradation notice instead of image data.
	Vision  bool          `json:"vision,omitempty"`
	Pricing *ModelPricing `json:"pricing,omitempty"`
}

// ProviderDefinition describes one provider preset or custom provider. Protocol
// selects the wire protocol: empty means OpenAI-compatible chat completions;
// "anthropic", "responses", and "gemini" select the native Anthropic Messages,
// OpenAI Responses, and Google Gemini APIs respectively.
type ProviderDefinition struct {
	ID             string                     `json:"id"`
	Name           string                     `json:"name"`
	BaseURL        string                     `json:"baseUrl"`
	Env            []string                   `json:"env"`
	APIKey         string                     `json:"apiKey,omitempty"`
	Headers        map[string]string          `json:"headers,omitempty"`
	AuthOptional   bool                       `json:"authOptional,omitempty"`
	Protocol       string                     `json:"protocol,omitempty"`
	ThinkingFormat ThinkingFormat             `json:"thinkingFormat"`
	Enabled        *bool                      `json:"enabled,omitempty"`
	Models         map[string]ModelDefinition `json:"models"`
	Source         string                     `json:"source"`
}

type ProviderSummary struct {
	ID             string         `json:"id"`
	Name           string         `json:"name"`
	BaseURL        string         `json:"baseUrl"`
	Env            []string       `json:"env"`
	Configured     bool           `json:"configured"`
	AuthSource     string         `json:"authSource"`
	AuthOptional   bool           `json:"authOptional"`
	Protocol       string         `json:"protocol,omitempty"`
	ThinkingFormat ThinkingFormat `json:"thinkingFormat"`
	ModelCount     int            `json:"modelCount"`
	Source         string         `json:"source"`
}

type ModelSummary struct {
	ID           string        `json:"id"`
	ProviderID   string        `json:"providerId"`
	ModelID      string        `json:"modelId"`
	Name         string        `json:"name"`
	Configured   bool          `json:"configured"`
	ContextLimit int           `json:"contextLimit"`
	OutputLimit  int           `json:"outputLimit"`
	Reasoning    bool          `json:"reasoning"`
	ToolCall     bool          `json:"toolCall"`
	Vision       bool          `json:"vision,omitempty"`
	Pricing      *ModelPricing `json:"pricing,omitempty"`
}

type ParsedModelRef struct {
	ProviderID string
	ModelID    string
}

var envPlaceholderRe = regexp.MustCompile(`\{env:([A-Za-z_][A-Za-z0-9_]*)\}`)

func ResolveEnvPlaceholder(val string, lookup func(string) string) string {
	if !strings.Contains(val, "{env:") {
		return val
	}
	return envPlaceholderRe.ReplaceAllStringFunc(val, func(match string) string {
		// match always conforms to {env:NAME}.
		return lookup(match[5 : len(match)-1])
	})
}

func ParseModelRef(raw, defaultProvider string) ParsedModelRef {
	trimmed := strings.TrimSpace(raw)
	slash := strings.IndexByte(trimmed, '/')
	if slash <= 0 || slash == len(trimmed)-1 {
		return ParsedModelRef{ProviderID: defaultProvider, ModelID: trimmed}
	}
	return ParsedModelRef{
		ProviderID: trimmed[:slash],
		ModelID:    trimmed[slash+1:],
	}
}

func normalizeOpenAIBaseURL(raw string) string {
	u := strings.TrimRight(strings.TrimSpace(raw), "/")
	if u == "" {
		return ""
	}
	if !strings.HasSuffix(strings.ToLower(u), "/v1") {
		u += "/v1"
	}
	return u
}

func builtinProviders(getenv func(string) string) map[string]ProviderDefinition {
	t := true
	magpieBaseURL := "http://127.0.0.1:3425/v1"
	if getenv != nil {
		if v := normalizeOpenAIBaseURL(getenv("MAGPIE_BASE_URL")); v != "" {
			magpieBaseURL = v
		}
	}
	return map[string]ProviderDefinition{
		"deepseek": {
			ID: "deepseek", Name: "DeepSeek", BaseURL: "https://api.deepseek.com",
			Env: []string{"DEEPSEEK_API_KEY"}, ThinkingFormat: ThinkingDeepSeekObject, Source: "builtin", Enabled: &t,
			Models: map[string]ModelDefinition{
				"deepseek-flash":  {ID: "deepseek-flash", Name: "DeepSeek Flash", ContextLimit: 128000, OutputLimit: 16384, Reasoning: true, ToolCall: true, Vision: true, Pricing: &ModelPricing{0.27, 1.1, 0.07}},
				"deepseek-chat":   {ID: "deepseek-chat", Name: "DeepSeek Chat", ContextLimit: 128000, OutputLimit: 8192, Reasoning: false, ToolCall: true, Vision: true, Pricing: &ModelPricing{0.27, 1.1, 0.07}},
				"deepseek-v4-pro": {ID: "deepseek-v4-pro", Name: "DeepSeek V4 Pro", ContextLimit: 128000, OutputLimit: 16384, Reasoning: true, ToolCall: true, Vision: true, Pricing: &ModelPricing{0.55, 2.19, 0.14}},
			},
		},
		"magpie": {
			ID: "magpie", Name: "Magpie", BaseURL: magpieBaseURL,
			Env: []string{"MAGPIE_API_KEY"}, AuthOptional: true, ThinkingFormat: ThinkingNone, Source: "builtin", Enabled: &t,
			Models: map[string]ModelDefinition{},
		},
		"anthropic": {
			ID: "anthropic", Name: "Anthropic", BaseURL: "https://api.anthropic.com",
			Env: []string{"ANTHROPIC_API_KEY"}, Protocol: "anthropic", ThinkingFormat: ThinkingAnthropicBudget, Source: "builtin", Enabled: &t,
			Models: map[string]ModelDefinition{
				"claude-opus-5-6":   {ID: "claude-opus-5-6", Name: "Claude Opus 5.6", ContextLimit: 1000000, OutputLimit: 128000, Reasoning: true, ToolCall: true, Vision: true},
				"claude-sonnet-5-6": {ID: "claude-sonnet-5-6", Name: "Claude Sonnet 5.6", ContextLimit: 1000000, OutputLimit: 128000, Reasoning: true, ToolCall: true, Vision: true},
			},
		},
	}
}

type Registry struct {
	mu           sync.RWMutex
	defaultModel string
	authPath     string
	configPaths  []string
	providers    map[string]ProviderDefinition
	authKeys     map[string]string
	routing      RoutingConfig
	health       *HealthTracker
	getenv       func(string) string
}

type RegistryOptions struct {
	Env          map[string]string
	AuthFilePath string
	ConfigPaths  []string
	DefaultModel string
}

// RuyiHome resolves Ruyi's unified configuration and state directory.
// Defaults to ~/.ruyi and can be overridden with RUYI_HOME.
func RuyiHome(getenv func(string) string) string {
	if getenv != nil {
		if v := strings.TrimSpace(getenv("RUYI_HOME")); v != "" {
			return v
		}
	}
	if home, err := os.UserHomeDir(); err == nil && home != "" {
		return filepath.Join(home, ".ruyi")
	}
	return ".ruyi"
}

func NewRegistry(opts RegistryOptions) *Registry {
	getenv := os.Getenv
	if opts.Env != nil {
		envCopy := map[string]string{}
		for k, v := range opts.Env {
			envCopy[k] = v
		}
		getenv = func(k string) string { return envCopy[k] }
	}
	authPath := opts.AuthFilePath
	if authPath == "" {
		if p := getenv("RUYI_AUTH_FILE"); p != "" {
			authPath = p
		} else {
			authPath = filepath.Join(RuyiHome(getenv), "auth.json")
		}
	}
	defModel := opts.DefaultModel
	if defModel == "" {
		if m := getenv("RUYI_MODEL"); m != "" {
			defModel = m
		} else {
			defModel = DefaultModelRef
		}
	}
	r := &Registry{
		defaultModel: defModel,
		authPath:     authPath,
		configPaths:  append([]string(nil), opts.ConfigPaths...),
		providers:    builtinProviders(getenv),
		authKeys:     loadAuthMap(authPath),
		routing:      (RoutingConfig{}).normalized(),
		health:       NewHealthTracker(DefaultCircuitThreshold, time.Duration(DefaultCircuitCooldownSec)*time.Second),
		getenv:       getenv,
	}
	for _, cfgPath := range opts.ConfigPaths {
		_ = r.ApplyConfigFile(cfgPath)
	}
	return r
}

func loadAuthMap(path string) map[string]string {
	out := map[string]string{}
	if path == "" {
		return out
	}
	if info, err := os.Stat(path); err == nil && info.Mode().Perm()&0o077 != 0 {
		log.Printf("provider: warning: %s has permissive mode %04o; recommended 0600", path, info.Mode().Perm())
	}
	data, err := os.ReadFile(path)
	if err != nil {
		return out
	}
	var raw map[string]any
	if err := json.Unmarshal(data, &raw); err != nil {
		return out
	}
	for k, v := range raw {
		switch tv := v.(type) {
		case string:
			if s := strings.TrimSpace(tv); s != "" {
				out[k] = s
			}
		case map[string]any:
			if ks, ok := tv["key"].(string); ok && strings.TrimSpace(ks) != "" {
				out[k] = strings.TrimSpace(ks)
			}
		}
	}
	return out
}

// ReloadAuth refreshes provider keys from the configured auth.json path.
func (r *Registry) ReloadAuth() {
	r.mu.Lock()
	defer r.mu.Unlock()
	r.authKeys = loadAuthMap(r.authPath)
}

// ReloadConfig refreshes provider keys from auth.json and re-applies configured ruyi.json files.
func (r *Registry) ReloadConfig() {
	r.ReloadAuth()
	r.mu.RLock()
	paths := append([]string(nil), r.configPaths...)
	r.mu.RUnlock()
	for _, cfgPath := range paths {
		_ = r.ApplyConfigFile(cfgPath)
	}
}

type openAIModelsResponse struct {
	Data []struct {
		ID              string `json:"id"`
		Name            string `json:"name,omitempty"`
		OwnedBy         string `json:"owned_by,omitempty"`
		ContextWindow   int    `json:"context_window,omitempty"`
		ContextLimit    int    `json:"context_limit,omitempty"`
		MaxOutputTokens int    `json:"max_output_tokens,omitempty"`
		OutputLimit     int    `json:"output_limit,omitempty"`
		Reasoning       bool   `json:"reasoning,omitempty"`
		ToolCall        *bool  `json:"tool_call,omitempty"`
		Vision          bool   `json:"vision,omitempty"`
	} `json:"data"`
}

var discoveryHTTPClient = &http.Client{
	Transport: &http.Transport{
		Proxy:                 http.ProxyFromEnvironment,
		MaxIdleConns:          32,
		MaxIdleConnsPerHost:   8,
		IdleConnTimeout:       60 * time.Second,
		ResponseHeaderTimeout: 2500 * time.Millisecond,
	},
}

// DiscoverOpenAIModels fetches GET <baseUrl>/models for the given OpenAI-compatible
// provider and replaces its dynamically discovered model catalog.
func (r *Registry) DiscoverOpenAIModels(ctx context.Context, providerID string) (int, error) {
	r.mu.RLock()
	def, ok := r.providers[providerID]
	if !ok {
		r.mu.RUnlock()
		return 0, fmt.Errorf("unknown provider: %s", providerID)
	}
	baseURL := strings.TrimRight(def.BaseURL, "/")
	if providerID == "magpie" {
		baseURL = normalizeOpenAIBaseURL(baseURL)
	}
	key, _, _ := r.resolveAuthLocked(providerID)
	headers := map[string]string{}
	for k, v := range def.Headers {
		if resolved := ResolveEnvPlaceholder(v, r.getenv); resolved != "" {
			headers[k] = resolved
		}
	}
	r.mu.RUnlock()

	if baseURL == "" {
		return 0, fmt.Errorf("provider %s has empty baseUrl", providerID)
	}
	parsedURL, err := url.Parse(baseURL)
	if err != nil || (parsedURL.Scheme != "http" && parsedURL.Scheme != "https") || parsedURL.Host == "" {
		return 0, fmt.Errorf("provider %s has invalid baseUrl scheme: %s", providerID, baseURL)
	}
	reqCtx, cancel := context.WithTimeout(ctx, 2500*time.Millisecond)
	defer cancel()

	req, err := http.NewRequestWithContext(reqCtx, http.MethodGet, baseURL+"/models", nil)
	if err != nil {
		return 0, err
	}
	req.Header.Set("Accept", "application/json")
	if key != "" {
		req.Header.Set("Authorization", "Bearer "+key)
	}
	for k, v := range headers {
		req.Header.Set(k, v)
	}
	resp, err := discoveryHTTPClient.Do(req)
	if err != nil {
		return 0, err
	}
	defer resp.Body.Close()

	body, err := io.ReadAll(io.LimitReader(resp.Body, 4*1024*1024))
	if err != nil {
		return 0, err
	}
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return 0, fmt.Errorf("models endpoint returned HTTP %d", resp.StatusCode)
	}
	var parsed openAIModelsResponse
	if err := json.Unmarshal(body, &parsed); err != nil {
		return 0, fmt.Errorf("invalid models response: %w", err)
	}

	models := make(map[string]ModelDefinition, len(parsed.Data))
	for _, item := range parsed.Data {
		id := strings.TrimSpace(item.ID)
		if id == "" {
			continue
		}
		name := strings.TrimSpace(item.Name)
		if name == "" {
			name = id
		}
		ctxLimit := item.ContextWindow
		if ctxLimit <= 0 {
			ctxLimit = item.ContextLimit
		}
		if ctxLimit <= 0 {
			ctxLimit = 128000
		}
		outLimit := item.MaxOutputTokens
		if outLimit <= 0 {
			outLimit = item.OutputLimit
		}
		if outLimit <= 0 {
			outLimit = 16384
		}
		toolCall := true
		if item.ToolCall != nil {
			toolCall = *item.ToolCall
		}
		models[id] = ModelDefinition{
			ID:           id,
			Name:         name,
			ContextLimit: ctxLimit,
			OutputLimit:  outLimit,
			Reasoning:    item.Reasoning,
			ToolCall:     toolCall,
			Vision:       item.Vision,
		}
	}

	if len(models) == 0 {
		return 0, nil
	}

	r.mu.Lock()
	defer r.mu.Unlock()
	if cur, exists := r.providers[providerID]; exists {
		cur.Models = models
		r.providers[providerID] = cur
	}
	return len(models), nil
}

type configFilePayload struct {
	Model     string                        `json:"model"`
	Routing   *RoutingConfig                `json:"routing,omitempty"`
	Providers map[string]ProviderDefinition `json:"providers"`
}

func (r *Registry) ApplyConfigFile(path string) error {
	data, err := os.ReadFile(path)
	if err != nil {
		return err
	}
	var cfg configFilePayload
	if err := json.Unmarshal(data, &cfg); err != nil {
		return err
	}
	r.mu.Lock()
	defer r.mu.Unlock()
	if strings.TrimSpace(cfg.Model) != "" {
		r.defaultModel = strings.TrimSpace(cfg.Model)
	}
	if cfg.Routing != nil {
		r.routing = cfg.Routing.normalized()
		if r.health != nil {
			r.health.Configure(r.routing.CircuitThreshold, time.Duration(r.routing.CircuitCooldownSec)*time.Second)
		}
	}
	for id, patch := range cfg.Providers {
		existing, ok := r.providers[id]
		if !ok {
			existing = ProviderDefinition{ID: id, Name: id, Source: "custom", ThinkingFormat: ThinkingNone, Models: map[string]ModelDefinition{}}
		}
		if patch.Name != "" {
			existing.Name = patch.Name
		}
		if patch.BaseURL != "" {
			existing.BaseURL = strings.TrimRight(patch.BaseURL, "/")
		}
		if len(patch.Env) > 0 {
			existing.Env = append([]string(nil), patch.Env...)
		}
		if patch.APIKey != "" {
			existing.APIKey = patch.APIKey
		}
		if patch.ThinkingFormat != "" {
			existing.ThinkingFormat = patch.ThinkingFormat
		}
		if patch.Protocol != "" {
			existing.Protocol = patch.Protocol
		}
		if patch.Enabled != nil {
			existing.Enabled = patch.Enabled
		}
		if patch.AuthOptional {
			existing.AuthOptional = true
		}
		if len(patch.Headers) > 0 {
			if existing.Headers == nil {
				existing.Headers = map[string]string{}
			}
			for k, v := range patch.Headers {
				existing.Headers[k] = v
			}
		}
		for mid, mdef := range patch.Models {
			mdef.ID = mid
			if mdef.Name == "" {
				mdef.Name = mid
			}
			if mdef.ContextLimit == 0 {
				mdef.ContextLimit = 128000
			}
			if mdef.OutputLimit == 0 {
				mdef.OutputLimit = 8192
			}
			existing.Models[mid] = mdef
		}
		r.providers[id] = existing
	}
	return nil
}

func (r *Registry) DefaultModel() string {
	r.mu.RLock()
	defer r.mu.RUnlock()
	return r.defaultModel
}

// ContextLimit returns the declared context window for a provider/model ref.
// An empty ref resolves to the registry default model. Unknown models return 0
// so callers can keep their conservative fallback.
func (r *Registry) ContextLimit(ref string) int {
	ref = strings.TrimSpace(ref)
	r.mu.RLock()
	defer r.mu.RUnlock()
	defaultRef := r.defaultModel
	if ref == "" {
		ref = defaultRef
	}
	defaultProvider := "deepseek"
	if parsedDefault := ParseModelRef(defaultRef, "deepseek"); parsedDefault.ProviderID != "" {
		defaultProvider = parsedDefault.ProviderID
	}
	parsed := ParseModelRef(ref, defaultProvider)
	def, ok := r.providers[parsed.ProviderID]
	if !ok {
		return 0
	}
	model, ok := def.Models[parsed.ModelID]
	if !ok || model.ContextLimit <= 0 {
		return 0
	}
	return model.ContextLimit
}

// Routing returns a copy of the normalized routing configuration.
func (r *Registry) Routing() RoutingConfig {
	r.mu.RLock()
	defer r.mu.RUnlock()
	return r.routing.normalized()
}

// Health returns the registry's per-model health tracker and circuit breaker.
func (r *Registry) Health() *HealthTracker {
	r.mu.RLock()
	defer r.mu.RUnlock()
	return r.health
}

// FallbackChain returns the ordered list of unique model refs to try for
// primaryRef: the primary ref first, followed by any configured fallbacks for
// the exact model ref or its provider ID.
func (r *Registry) FallbackChain(primaryRef string) []string {
	parsed := ParseModelRef(primaryRef, "deepseek")
	canonical := parsed.ProviderID + "/" + parsed.ModelID
	r.mu.RLock()
	fallbacks := r.routing.Fallbacks
	r.mu.RUnlock()
	seen := map[string]bool{canonical: true}
	out := []string{canonical}
	appendList := func(list []string) {
		for _, raw := range list {
			p := ParseModelRef(raw, "deepseek")
			if p.ProviderID == "" || p.ModelID == "" {
				continue
			}
			ref := p.ProviderID + "/" + p.ModelID
			if seen[ref] {
				continue
			}
			seen[ref] = true
			out = append(out, ref)
		}
	}
	if len(fallbacks) > 0 {
		appendList(fallbacks[canonical])
		appendList(fallbacks[strings.TrimSpace(primaryRef)])
		appendList(fallbacks[parsed.ProviderID])
	}
	return out
}

func (r *Registry) GetProvider(id string) (ProviderDefinition, bool) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	p, ok := r.providers[id]
	return p, ok
}

func (r *Registry) ResolveAuth(providerID string) (key, source string, configured bool) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	return r.resolveAuthLocked(providerID)
}

func (r *Registry) resolveAuthLocked(providerID string) (key, source string, configured bool) {
	def, ok := r.providers[providerID]
	if !ok {
		return "", "none", false
	}
	for _, varName := range def.Env {
		if v := strings.TrimSpace(r.getenv(varName)); v != "" {
			return v, "env", true
		}
	}
	if v, ok := r.authKeys[providerID]; ok && v != "" {
		return v, "auth-file", true
	}
	if def.APIKey != "" {
		if v := strings.TrimSpace(ResolveEnvPlaceholder(def.APIKey, r.getenv)); v != "" {
			return v, "config", true
		}
	}
	if def.AuthOptional {
		return "", "optional", true
	}
	return "", "none", false
}

func (r *Registry) ResolveHeaders(providerID string) map[string]string {
	r.mu.RLock()
	defer r.mu.RUnlock()
	out := map[string]string{}
	def, ok := r.providers[providerID]
	if !ok {
		return out
	}
	for k, v := range def.Headers {
		if resolved := ResolveEnvPlaceholder(v, r.getenv); resolved != "" {
			out[k] = resolved
		}
	}
	return out
}

func (r *Registry) ListProviders() []ProviderSummary {
	r.mu.RLock()
	defer r.mu.RUnlock()
	var out []ProviderSummary
	for _, def := range r.providers {
		if def.Enabled != nil && !*def.Enabled {
			continue
		}
		if def.BaseURL == "" {
			continue
		}
		_, src, cfg := r.resolveAuthLocked(def.ID)
		out = append(out, ProviderSummary{
			ID:             def.ID,
			Name:           def.Name,
			BaseURL:        def.BaseURL,
			Env:            append([]string(nil), def.Env...),
			Configured:     cfg,
			AuthSource:     src,
			AuthOptional:   def.AuthOptional,
			Protocol:       def.Protocol,
			ThinkingFormat: def.ThinkingFormat,
			ModelCount:     len(def.Models),
			Source:         def.Source,
		})
	}
	sort.Slice(out, func(i, j int) bool { return out[i].ID < out[j].ID })
	return out
}

func (r *Registry) ListModels(providerID string) []ModelSummary {
	r.mu.RLock()
	defer r.mu.RUnlock()
	var out []ModelSummary
	for _, def := range r.providers {
		if def.Enabled != nil && !*def.Enabled {
			continue
		}
		if def.BaseURL == "" {
			continue
		}
		if providerID != "" && def.ID != providerID {
			continue
		}
		_, _, cfg := r.resolveAuthLocked(def.ID)
		for _, m := range def.Models {
			out = append(out, ModelSummary{
				ID:           def.ID + "/" + m.ID,
				ProviderID:   def.ID,
				ModelID:      m.ID,
				Name:         m.Name,
				Configured:   cfg,
				ContextLimit: m.ContextLimit,
				OutputLimit:  m.OutputLimit,
				Reasoning:    m.Reasoning,
				ToolCall:     m.ToolCall,
				Vision:       m.Vision,
				Pricing:      m.Pricing,
			})
		}
	}
	sort.Slice(out, func(i, j int) bool { return out[i].ID < out[j].ID })
	return out
}
