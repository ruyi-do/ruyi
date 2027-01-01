package httpapi

import (
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"os"
	"path/filepath"
	"strings"

	"ruyi.local/host/extensions"
	"ruyi.local/host/provider"
)

const (
	hooksMaxEntries      = 100
	hooksMaxCommandBytes = 32 * 1024
	hooksMaxBodyBytes    = 512 * 1024
)

// HookConfigEntry mirrors one entry in $RUYI_HOME/hooks.json.
type HookConfigEntry struct {
	Event    string   `json:"event"`
	Tools    []string `json:"tools,omitempty"`
	Command  string   `json:"command"`
	Priority int      `json:"priority"`
}

type hooksConfigPayload struct {
	Hooks []HookConfigEntry `json:"hooks"`
}

func userHooksConfigPath() string {
	home := provider.RuyiHome(os.Getenv)
	if home == "" {
		return ""
	}
	return filepath.Join(home, "hooks.json")
}

// ValidateHooksConfig rejects entries the runtime would silently ignore or
// that would bypass the documented hard limits.
func ValidateHooksConfig(entries []HookConfigEntry) error {
	if len(entries) > hooksMaxEntries {
		return fmt.Errorf("at most %d hooks are allowed", hooksMaxEntries)
	}
	for i, entry := range entries {
		if !extensions.HookEventAllowed(entry.Event) {
			return fmt.Errorf("hook %d: event must be preTool, postTool, userPromptSubmit, or stop", i+1)
		}
		if !extensions.HookEventUsesTools(entry.Event) && len(entry.Tools) > 0 {
			return fmt.Errorf("hook %d: %s does not accept tools", i+1, entry.Event)
		}
		command := strings.TrimSpace(entry.Command)
		if command == "" {
			return fmt.Errorf("hook %d: command must not be empty", i+1)
		}
		if len(entry.Command) > hooksMaxCommandBytes {
			return fmt.Errorf("hook %d: command exceeds %d bytes", i+1, hooksMaxCommandBytes)
		}
		for _, tool := range entry.Tools {
			if !extensions.HookToolAllowed(tool) {
				return fmt.Errorf("hook %d: unsupported tool %q", i+1, tool)
			}
		}
	}
	return nil
}

func writeHooksConfig(path string, entries []HookConfigEntry) error {
	if entries == nil {
		entries = []HookConfigEntry{}
	}
	dir := filepath.Dir(path)
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return err
	}
	raw, err := json.MarshalIndent(hooksConfigPayload{Hooks: entries}, "", "  ")
	if err != nil {
		return err
	}
	raw = append(raw, '\n')
	tmp, err := os.CreateTemp(dir, ".hooks-*.tmp")
	if err != nil {
		return err
	}
	tmpName := tmp.Name()
	cleanup := func() {
		_ = tmp.Close()
		_ = os.Remove(tmpName)
	}
	if err := tmp.Chmod(0o600); err != nil {
		cleanup()
		return err
	}
	if _, err := tmp.Write(raw); err != nil {
		cleanup()
		return err
	}
	if err := tmp.Sync(); err != nil {
		cleanup()
		return err
	}
	if err := tmp.Close(); err != nil {
		_ = os.Remove(tmpName)
		return err
	}
	if err := os.Rename(tmpName, path); err != nil {
		_ = os.Remove(tmpName)
		return err
	}
	return nil
}

func (s *Server) handleGetHooks(w http.ResponseWriter, _ *http.Request) {
	path := userHooksConfigPath()
	if path == "" {
		writeError(w, http.StatusInternalServerError, "NO_HOME", "ruyi home directory is unavailable")
		return
	}
	raw, err := os.ReadFile(path)
	if err != nil {
		if errors.Is(err, os.ErrNotExist) {
			writeJSON(w, http.StatusOK, map[string]any{
				"hooks":   []HookConfigEntry{},
				"runtime": extensions.HookRuntimeSnapshot(),
			})
			return
		}
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	var cfg hooksConfigPayload
	if err := json.Unmarshal(raw, &cfg); err != nil {
		writeError(w, http.StatusUnprocessableEntity, "INVALID_HOOKS_CONFIG", "hooks.json is not valid JSON")
		return
	}
	hooks := make([]HookConfigEntry, 0, len(cfg.Hooks))
	for _, entry := range cfg.Hooks {
		if validateErr := ValidateHooksConfig([]HookConfigEntry{entry}); validateErr != nil {
			writeError(w, http.StatusUnprocessableEntity, "INVALID_HOOKS_CONFIG", "hooks.json contains an invalid entry: "+validateErr.Error())
			return
		}
		hooks = append(hooks, entry)
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"hooks":   hooks,
		"runtime": extensions.HookRuntimeSnapshot(),
	})
}

func (s *Server) handlePutHooks(w http.ResponseWriter, r *http.Request) {
	var payload hooksConfigPayload
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, hooksMaxBodyBytes)).Decode(&payload); err != nil {
		writeError(w, http.StatusBadRequest, "INVALID_BODY", "body must be JSON with a hooks array")
		return
	}
	if err := ValidateHooksConfig(payload.Hooks); err != nil {
		writeError(w, http.StatusBadRequest, "INVALID_HOOKS_CONFIG", err.Error())
		return
	}
	path := userHooksConfigPath()
	if path == "" {
		writeError(w, http.StatusInternalServerError, "NO_HOME", "ruyi home directory is unavailable")
		return
	}
	if err := writeHooksConfig(path, payload.Hooks); err != nil {
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	hooks := payload.Hooks
	if hooks == nil {
		hooks = []HookConfigEntry{}
	}
	writeJSON(w, http.StatusOK, map[string]any{"ok": true, "hooks": hooks})
}
