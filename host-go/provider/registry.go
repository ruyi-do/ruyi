package provider

import (
	"encoding/json"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strings"
	"sync"
)

const DefaultModelRef = "deepseek/deepseek-flash"

type ThinkingFormat string

const (
	ThinkingDeepSeekObject ThinkingFormat = "deepseek-object"
	ThinkingNone           ThinkingFormat = "none"
)

type ModelPricing struct {
	InputPerMillion     float64 `json:"inputPerMillion"`
	OutputPerMillion    float64 `json:"outputPerMillion"`
	CacheReadPerMillion float64 `json:"cacheReadPerMillion,omitempty"`
}

type ModelDefinition struct {
	ID           string        `json:"id"`
	Name         string        `json:"name"`
	ContextLimit int           `json:"contextLimit"`
	OutputLimit  int           `json:"outputLimit"`
	Reasoning    bool          `json:"reasoning"`
	ToolCall     bool          `json:"toolCall"`
	Pricing      *ModelPricing `json:"pricing,omitempty"`
}

type ProviderDefinition struct {
	ID             string                     `json:"id"`
	Name           string                     `json:"name"`
	BaseURL        string                     `json:"baseUrl"`
	Env            []string                   `json:"env"`
	APIKey         string                     `json:"apiKey,omitempty"`
	Headers        map[string]string          `json:"headers,omitempty"`
	AuthOptional   bool                       `json:"authOptional,omitempty"`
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
	Pricing      *ModelPricing `json:"pricing,omitempty"`
}

type ParsedModelRef struct {
	ProviderID string
	ModelID    string
}

var envPlaceholderRe = regexp.MustCompile(`\{env:([A-Za-z_][A-Za-z0-9_]*)\}`)

func ResolveEnvPlaceholder(val string, lookup func(string) string) string {
	return envPlaceholderRe.ReplaceAllStringFunc(val, func(match string) string {
		sub := envPlaceholderRe.FindStringSubmatch(match)
		if len(sub) < 2 {
			return ""
		}
		return lookup(sub[1])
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

func builtinProviders() map[string]ProviderDefinition {
	t := true
	return map[string]ProviderDefinition{
		"deepseek": {
			ID: "deepseek", Name: "DeepSeek", BaseURL: "https://api.deepseek.com",
			Env: []string{"DEEPSEEK_API_KEY"}, ThinkingFormat: ThinkingDeepSeekObject, Source: "builtin", Enabled: &t,
			Models: map[string]ModelDefinition{
				"deepseek-flash":  {ID: "deepseek-flash", Name: "DeepSeek Flash", ContextLimit: 128000, OutputLimit: 16384, Reasoning: true, ToolCall: true, Pricing: &ModelPricing{0.27, 1.1, 0.07}},
				"deepseek-chat":   {ID: "deepseek-chat", Name: "DeepSeek Chat", ContextLimit: 128000, OutputLimit: 8192, Reasoning: false, ToolCall: true, Pricing: &ModelPricing{0.27, 1.1, 0.07}},
				"deepseek-v4-pro": {ID: "deepseek-v4-pro", Name: "DeepSeek V4 Pro", ContextLimit: 128000, OutputLimit: 16384, Reasoning: true, ToolCall: true, Pricing: &ModelPricing{0.55, 2.19, 0.14}},
			},
		},
		"openai": {
			ID: "openai", Name: "OpenAI", BaseURL: "https://api.openai.com/v1",
			Env: []string{"OPENAI_API_KEY"}, ThinkingFormat: ThinkingNone, Source: "builtin", Enabled: &t,
			Models: map[string]ModelDefinition{
				"gpt-4.1":      {ID: "gpt-4.1", Name: "GPT-4.1", ContextLimit: 1047576, OutputLimit: 32768, ToolCall: true},
				"gpt-4.1-mini": {ID: "gpt-4.1-mini", Name: "GPT-4.1 Mini", ContextLimit: 1047576, OutputLimit: 32768, ToolCall: true},
				"o3-mini":      {ID: "o3-mini", Name: "o3-mini", ContextLimit: 200000, OutputLimit: 100000, Reasoning: true, ToolCall: true},
			},
		},
		"openrouter": {
			ID: "openrouter", Name: "OpenRouter", BaseURL: "https://openrouter.ai/api/v1",
			Env: []string{"OPENROUTER_API_KEY"}, ThinkingFormat: ThinkingNone, Source: "builtin", Enabled: &t,
			Models: map[string]ModelDefinition{
				"anthropic/claude-sonnet-4": {ID: "anthropic/claude-sonnet-4", Name: "Claude Sonnet 4 (OpenRouter)", ContextLimit: 200000, OutputLimit: 16384, Reasoning: true, ToolCall: true},
				"deepseek/deepseek-chat":    {ID: "deepseek/deepseek-chat", Name: "DeepSeek Chat (OpenRouter)", ContextLimit: 128000, OutputLimit: 8192, ToolCall: true},
			},
		},
		"moonshot": {
			ID: "moonshot", Name: "Moonshot (Kimi)", BaseURL: "https://api.moonshot.cn/v1",
			Env: []string{"MOONSHOT_API_KEY"}, ThinkingFormat: ThinkingNone, Source: "builtin", Enabled: &t,
			Models: map[string]ModelDefinition{
				"kimi-k2-0905-preview": {ID: "kimi-k2-0905-preview", Name: "Kimi K2", ContextLimit: 256000, OutputLimit: 16384, ToolCall: true},
			},
		},
		"dashscope": {
			ID: "dashscope", Name: "Alibaba DashScope (Qwen)", BaseURL: "https://dashscope.aliyuncs.com/compatible-mode/v1",
			Env: []string{"DASHSCOPE_API_KEY"}, ThinkingFormat: ThinkingNone, Source: "builtin", Enabled: &t,
			Models: map[string]ModelDefinition{
				"qwen3-coder-plus": {ID: "qwen3-coder-plus", Name: "Qwen3 Coder Plus", ContextLimit: 262144, OutputLimit: 65536, ToolCall: true},
			},
		},
		"zhipu": {
			ID: "zhipu", Name: "Zhipu AI (GLM)", BaseURL: "https://open.bigmodel.cn/api/paas/v4",
			Env: []string{"ZHIPU_API_KEY"}, ThinkingFormat: ThinkingNone, Source: "builtin", Enabled: &t,
			Models: map[string]ModelDefinition{
				"glm-4.5": {ID: "glm-4.5", Name: "GLM-4.5", ContextLimit: 128000, OutputLimit: 16384, Reasoning: true, ToolCall: true},
			},
		},
		"siliconflow": {
			ID: "siliconflow", Name: "SiliconFlow", BaseURL: "https://api.siliconflow.cn/v1",
			Env: []string{"SILICONFLOW_API_KEY"}, ThinkingFormat: ThinkingNone, Source: "builtin", Enabled: &t,
			Models: map[string]ModelDefinition{},
		},
		"ollama": {
			ID: "ollama", Name: "Ollama (Local)", BaseURL: "http://127.0.0.1:11434/v1",
			Env: []string{"OLLAMA_API_KEY"}, AuthOptional: true, ThinkingFormat: ThinkingNone, Source: "builtin", Enabled: &t,
			Models: map[string]ModelDefinition{
				"qwen3-coder": {ID: "qwen3-coder", Name: "Qwen3 Coder (Local)", ContextLimit: 128000, OutputLimit: 16384, ToolCall: true},
			},
		},
	}
}

type Registry struct {
	mu           sync.RWMutex
	defaultModel string
	authPath     string
	providers    map[string]ProviderDefinition
	authKeys     map[string]string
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
		providers:    builtinProviders(),
		authKeys:     loadAuthMap(authPath),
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

type configFilePayload struct {
	Model     string                        `json:"model"`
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
				Pricing:      m.Pricing,
			})
		}
	}
	sort.Slice(out, func(i, j int) bool { return out[i].ID < out[j].ID })
	return out
}
