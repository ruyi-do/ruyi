package provider

import (
	"encoding/json"
	"errors"
	"fmt"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"strings"
)

var validProviderIDRe = regexp.MustCompile(`^[a-z0-9][a-z0-9_-]{0,63}$`)

var (
	ErrInvalidProviderID = errors.New("provider id must match ^[a-z0-9][a-z0-9_-]{0,63}$")
	ErrBuiltinProvider   = errors.New("builtin providers cannot be deleted")
	ErrProviderNotFound  = errors.New("provider not found")
)

// PrimaryConfigPath returns the writable ruyi.json path used for persisting
// custom provider definitions.
func (r *Registry) PrimaryConfigPath() string {
	r.mu.RLock()
	defer r.mu.RUnlock()
	for _, p := range r.configPaths {
		if strings.TrimSpace(p) != "" {
			return p
		}
	}
	return filepath.Join(RuyiHome(r.getenv), "ruyi.json")
}

// UpsertCustomProvider validates and persists a custom provider definition to
// ruyi.json (preserving unrelated keys) and updates the in-memory registry.
func (r *Registry) UpsertCustomProvider(def ProviderDefinition) (ProviderSummary, error) {
	id := strings.ToLower(strings.TrimSpace(def.ID))
	if !validProviderIDRe.MatchString(id) {
		return ProviderSummary{}, ErrInvalidProviderID
	}
	baseURL := strings.TrimRight(strings.TrimSpace(def.BaseURL), "/")
	parsedURL, err := url.Parse(baseURL)
	if err != nil || (parsedURL.Scheme != "http" && parsedURL.Scheme != "https") || parsedURL.Host == "" {
		return ProviderSummary{}, fmt.Errorf("baseUrl must be a valid http or https URL")
	}
	proto := strings.ToLower(strings.TrimSpace(def.Protocol))
	switch proto {
	case "", "openai":
		proto = ""
	case "anthropic", "responses", "gemini":
	default:
		return ProviderSummary{}, fmt.Errorf("protocol must be one of openai, anthropic, responses, gemini")
	}
	thinking := ThinkingFormat(strings.ToLower(strings.TrimSpace(string(def.ThinkingFormat))))
	if thinking == "" {
		thinking = ThinkingNone
	}
	switch thinking {
	case ThinkingNone, ThinkingDeepSeekObject, ThinkingReasoningEffort, ThinkingAnthropicBudget:
	default:
		return ProviderSummary{}, fmt.Errorf("thinkingFormat must be one of none, deepseek-object, reasoning-effort, anthropic-budget")
	}

	name := strings.TrimSpace(def.Name)
	if name == "" {
		name = id
	}
	enabled := true
	if def.Enabled != nil {
		enabled = *def.Enabled
	}

	models := make(map[string]ModelDefinition, len(def.Models))
	for rawMid, m := range def.Models {
		mid := strings.TrimSpace(m.ID)
		if mid == "" {
			mid = strings.TrimSpace(rawMid)
		}
		if mid == "" {
			continue
		}
		m.ID = mid
		if strings.TrimSpace(m.Name) == "" {
			m.Name = mid
		}
		if m.ContextLimit <= 0 {
			m.ContextLimit = 128000
		}
		if m.OutputLimit <= 0 {
			m.OutputLimit = 8192
		}
		models[mid] = m
	}

	normalized := ProviderDefinition{
		ID:             id,
		Name:           name,
		BaseURL:        baseURL,
		Env:            append([]string(nil), def.Env...),
		APIKey:         strings.TrimSpace(def.APIKey),
		Headers:        def.Headers,
		AuthOptional:   def.AuthOptional,
		Protocol:       proto,
		ThinkingFormat: thinking,
		Enabled:        &enabled,
		Models:         models,
		Source:         "custom",
	}

	cfgPath := r.PrimaryConfigPath()
	r.mu.Lock()
	defer r.mu.Unlock()

	if existing, ok := r.providers[id]; ok {
		if existing.Source == "builtin" {
			normalized.Source = "builtin"
		}
		// Preserve stored fields when the caller omits them on update.
		if normalized.APIKey == "" && existing.APIKey != "" {
			normalized.APIKey = existing.APIKey
		}
		if len(normalized.Models) == 0 && len(existing.Models) > 0 {
			copied := make(map[string]ModelDefinition, len(existing.Models))
			for k, v := range existing.Models {
				copied[k] = v
			}
			normalized.Models = copied
		}
		if len(normalized.Env) == 0 && len(existing.Env) > 0 {
			normalized.Env = append([]string(nil), existing.Env...)
		}
		if len(normalized.Headers) == 0 && len(existing.Headers) > 0 {
			copied := make(map[string]string, len(existing.Headers))
			for k, v := range existing.Headers {
				copied[k] = v
			}
			normalized.Headers = copied
		}
		if def.Enabled == nil && existing.Enabled != nil {
			e := *existing.Enabled
			normalized.Enabled = &e
		}
	}

	doc, err := readConfigMap(cfgPath)
	if err != nil {
		return ProviderSummary{}, err
	}
	providersMap, _ := doc["providers"].(map[string]any)
	if providersMap == nil {
		providersMap = map[string]any{}
	}
	diskDef := normalized
	diskDef.Source = ""
	providersMap[id] = diskDef
	doc["providers"] = providersMap

	if err := writeConfigMapAtomic(cfgPath, doc); err != nil {
		return ProviderSummary{}, err
	}
	r.providers[id] = normalized

	_, src, cfg := r.resolveAuthLocked(id)
	return ProviderSummary{
		ID:             normalized.ID,
		Name:           normalized.Name,
		BaseURL:        normalized.BaseURL,
		Env:            append([]string(nil), normalized.Env...),
		Configured:     cfg,
		AuthSource:     src,
		AuthOptional:   normalized.AuthOptional,
		Protocol:       normalized.Protocol,
		ThinkingFormat: normalized.ThinkingFormat,
		ModelCount:     len(normalized.Models),
		Source:         normalized.Source,
	}, nil
}

// DeleteCustomProvider removes a custom provider from ruyi.json and memory.
func (r *Registry) DeleteCustomProvider(id string) error {
	id = strings.ToLower(strings.TrimSpace(id))
	if !validProviderIDRe.MatchString(id) {
		return ErrInvalidProviderID
	}
	cfgPath := r.PrimaryConfigPath()
	r.mu.Lock()
	defer r.mu.Unlock()

	existing, ok := r.providers[id]
	if !ok {
		return ErrProviderNotFound
	}
	if existing.Source == "builtin" {
		return ErrBuiltinProvider
	}

	doc, err := readConfigMap(cfgPath)
	if err != nil {
		return err
	}
	if providersMap, ok := doc["providers"].(map[string]any); ok {
		delete(providersMap, id)
		doc["providers"] = providersMap
		if err := writeConfigMapAtomic(cfgPath, doc); err != nil {
			return err
		}
	}
	delete(r.providers, id)
	return nil
}

// PersistDiscoveredModels writes the in-memory model catalog of a custom
// provider back to ruyi.json so discovery survives host restarts.
func (r *Registry) PersistDiscoveredModels(providerID string) error {
	id := strings.ToLower(strings.TrimSpace(providerID))
	cfgPath := r.PrimaryConfigPath()

	r.mu.Lock()
	defer r.mu.Unlock()
	def, ok := r.providers[id]
	if !ok || def.Source != "custom" || len(def.Models) == 0 {
		return nil
	}
	doc, err := readConfigMap(cfgPath)
	if err != nil {
		return err
	}
	providersMap, _ := doc["providers"].(map[string]any)
	if providersMap == nil {
		return fmt.Errorf("provider %s missing from config", id)
	}
	rawEntry, ok := providersMap[id].(map[string]any)
	if !ok {
		return fmt.Errorf("provider %s missing from config", id)
	}
	rawEntry["models"] = def.Models
	if err := writeConfigMapAtomic(cfgPath, doc); err != nil {
		return err
	}
	return nil
}

func readConfigMap(path string) (map[string]any, error) {
	data, err := os.ReadFile(path)
	if err != nil {
		if os.IsNotExist(err) {
			return map[string]any{}, nil
		}
		return nil, err
	}
	var doc map[string]any
	if err := json.Unmarshal(data, &doc); err != nil {
		return nil, fmt.Errorf("parse %s: %w", path, err)
	}
	if doc == nil {
		doc = map[string]any{}
	}
	return doc, nil
}

func writeConfigMapAtomic(path string, doc map[string]any) error {
	if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
		return err
	}
	data, err := json.MarshalIndent(doc, "", "  ")
	if err != nil {
		return err
	}
	data = append(data, '\n')
	tmp, err := os.CreateTemp(filepath.Dir(path), ".ruyi.json.*")
	if err != nil {
		return err
	}
	tmpPath := tmp.Name()
	cleanup := true
	defer func() {
		if cleanup {
			_ = os.Remove(tmpPath)
		}
	}()
	if _, err := tmp.Write(data); err != nil {
		_ = tmp.Close()
		return err
	}
	if err := tmp.Chmod(0o600); err != nil {
		_ = tmp.Close()
		return err
	}
	if err := tmp.Close(); err != nil {
		return err
	}
	if err := os.Rename(tmpPath, path); err != nil {
		return err
	}
	cleanup = false
	return nil
}
