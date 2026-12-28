package main

import (
	"bufio"
	"encoding/json"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"sort"
	"strings"
)

func defaultAuthFilePath() string {
	if p := os.Getenv("RUYI_AUTH_FILE"); p != "" {
		return p
	}
	home, err := os.UserHomeDir()
	if err != nil {
		return ".ruyi-auth.json"
	}
	return filepath.Join(home, ".local", "share", "ruyi", "auth.json")
}

func loadAuthEntries(path string) map[string]string {
	out := map[string]string{}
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
			if ks, ok := tv["key"].(string); ok {
				if s := strings.TrimSpace(ks); s != "" {
					out[k] = s
				}
			}
		}
	}
	return out
}

func saveAuthEntries(path string, entries map[string]string) error {
	if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
		return err
	}
	payload := map[string]map[string]string{}
	for k, v := range entries {
		if s := strings.TrimSpace(v); s != "" {
			payload[k] = map[string]string{"key": s}
		}
	}
	data, err := json.MarshalIndent(payload, "", "  ")
	if err != nil {
		return err
	}
	data = append(data, '\n')
	tmp := fmt.Sprintf("%s.tmp-%d", path, os.Getpid())
	if err := os.WriteFile(tmp, data, 0o600); err != nil {
		return err
	}
	if err := os.Rename(tmp, path); err != nil {
		_ = os.Remove(tmp)
		return err
	}
	return os.Chmod(path, 0o600)
}

type authProviderEnv struct {
	ID   string
	Env  string
	Opt  bool
}

var builtinAuthProviders = []authProviderEnv{
	{ID: "dashscope", Env: "DASHSCOPE_API_KEY"},
	{ID: "deepseek", Env: "DEEPSEEK_API_KEY"},
	{ID: "moonshot", Env: "MOONSHOT_API_KEY"},
	{ID: "ollama", Env: "OLLAMA_API_KEY", Opt: true},
	{ID: "openai", Env: "OPENAI_API_KEY"},
	{ID: "openrouter", Env: "OPENROUTER_API_KEY"},
	{ID: "siliconflow", Env: "SILICONFLOW_API_KEY"},
	{ID: "zhipu", Env: "ZHIPU_API_KEY"},
}

func runAuthCLI(action, providerID, explicitKey string, asJSON bool, authPath string, stdin io.Reader, stdout, stderr io.Writer) int {
	if authPath == "" {
		authPath = defaultAuthFilePath()
	}
	switch action {
	case "", "list", "status":
		entries := loadAuthEntries(authPath)
		seen := map[string]bool{}
		type row struct {
			ID         string `json:"id"`
			Configured bool   `json:"configured"`
			AuthSource string `json:"authSource"`
			Env        string `json:"env,omitempty"`
		}
		var rows []row
		for _, p := range builtinAuthProviders {
			seen[p.ID] = true
			src := "none"
			cfg := false
			if strings.TrimSpace(os.Getenv(p.Env)) != "" {
				src = "env"
				cfg = true
			} else if _, ok := entries[p.ID]; ok {
				src = "auth-file"
				cfg = true
			} else if p.Opt {
				src = "optional"
				cfg = true
			}
			rows = append(rows, row{ID: p.ID, Configured: cfg, AuthSource: src, Env: p.Env})
		}
		var extras []string
		for k := range entries {
			if !seen[k] {
				extras = append(extras, k)
			}
		}
		sort.Strings(extras)
		for _, k := range extras {
			rows = append(rows, row{ID: k, Configured: true, AuthSource: "auth-file"})
		}
		if asJSON {
			b, _ := json.MarshalIndent(map[string]any{"authFile": authPath, "providers": rows}, "", "  ")
			fmt.Fprintln(stdout, string(b))
			return 0
		}
		fmt.Fprintf(stdout, "auth file: %s\n", authPath)
		for _, r := range rows {
			state := "missing key"
			if r.Configured {
				state = "ready (" + r.AuthSource + ")"
			}
			if r.Env != "" {
				fmt.Fprintf(stdout, "  %-14s %-18s env=%s\n", r.ID, state, r.Env)
			} else {
				fmt.Fprintf(stdout, "  %-14s %-18s\n", r.ID, state)
			}
		}
		return 0

	case "login":
		if strings.TrimSpace(providerID) == "" {
			fmt.Fprintln(stderr, "usage: ruyi auth login <provider> [--key KEY]")
			return 2
		}
		key := strings.TrimSpace(explicitKey)
		if key == "" {
			fmt.Fprintf(stderr, "Enter API key for %s (stored with mode 0600): ", providerID)
			line, _ := bufio.NewReader(stdin).ReadString('\n')
			key = strings.TrimSpace(line)
		}
		if key == "" {
			fmt.Fprintf(stderr, "[ruyi] empty API key for provider %q\n", providerID)
			return 2
		}
		entries := loadAuthEntries(authPath)
		entries[providerID] = key
		if err := saveAuthEntries(authPath, entries); err != nil {
			fmt.Fprintf(stderr, "[ruyi] failed to save auth file: %v\n", err)
			return 1
		}
		if asJSON {
			b, _ := json.MarshalIndent(map[string]any{"ok": true, "provider": providerID, "authFile": authPath}, "", "  ")
			fmt.Fprintln(stdout, string(b))
		} else {
			fmt.Fprintf(stdout, "[ruyi] saved credentials for %s in %s (mode 0600)\n", providerID, authPath)
		}
		return 0

	case "logout":
		if strings.TrimSpace(providerID) == "" {
			fmt.Fprintln(stderr, "usage: ruyi auth logout <provider>")
			return 2
		}
		entries := loadAuthEntries(authPath)
		_, existed := entries[providerID]
		if existed {
			delete(entries, providerID)
			if err := saveAuthEntries(authPath, entries); err != nil {
				fmt.Fprintf(stderr, "[ruyi] failed to update auth file: %v\n", err)
				return 1
			}
		}
		if asJSON {
			b, _ := json.MarshalIndent(map[string]any{"ok": true, "provider": providerID, "removed": existed}, "", "  ")
			fmt.Fprintln(stdout, string(b))
		} else if existed {
			fmt.Fprintf(stdout, "[ruyi] removed saved credentials for %s\n", providerID)
		} else {
			fmt.Fprintf(stdout, "[ruyi] no saved credentials for %s\n", providerID)
		}
		return 0

	default:
		fmt.Fprintf(stderr, "invalid auth subcommand: %s (expected list, login, or logout)\n", action)
		return 2
	}
}
