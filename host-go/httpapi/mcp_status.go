package httpapi

import (
	"context"
	"encoding/json"
	"net/http"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strings"
	"time"

	"ruyi.local/host/mcpclient"
	"ruyi.local/host/provider"
)

type mcpServerStatus struct {
	Name       string   `json:"name"`
	Transport  string   `json:"transport"`
	Target     string   `json:"target"`
	Command    string   `json:"command,omitempty"`
	URL        string   `json:"url,omitempty"`
	Args       []string `json:"args,omitempty"`
	EnvKeys    []string `json:"envKeys,omitempty"`
	HeaderKeys []string `json:"headerKeys,omitempty"`
	Enabled    bool     `json:"enabled"`
	Status     string   `json:"status"` // disabled | connected | connecting | error | configured_unattached
	ToolCount  int      `json:"toolCount"`
	Error      string   `json:"error,omitempty"`
	Tools      []string `json:"tools,omitempty"`
}

type skillSummary struct {
	Name        string `json:"name"`
	Description string `json:"description"`
	Source      string `json:"source"`
	Path        string `json:"path"`
	Enabled     bool   `json:"enabled"`
}

var skillNamePattern = regexp.MustCompile(`^[a-zA-Z0-9][a-zA-Z0-9._-]*$`)

func readMcpConfigAt(path string) map[string]map[string]any {
	out := map[string]map[string]any{}
	raw, err := os.ReadFile(path)
	if err != nil {
		return out
	}
	var doc struct {
		Servers map[string]map[string]any `json:"mcpServers"`
	}
	if json.Unmarshal(raw, &doc) != nil {
		return out
	}
	for name, entry := range doc.Servers {
		out[name] = entry
	}
	return out
}

func mapToStringMap(raw any) map[string]string {
	src, ok := raw.(map[string]any)
	if !ok {
		return nil
	}
	out := map[string]string{}
	for k, v := range src {
		if s, ok := v.(string); ok {
			out[k] = s
		}
	}
	if len(out) == 0 {
		return nil
	}
	return out
}

func (s *Server) buildMcpServersResponse() map[string]any {
	runtimeAttached := s.mcp != nil
	cfgPath := mcpclient.DefaultConfigPath()
	var statuses map[string]mcpclient.ServerStatusInfo
	if s.mcp != nil {
		cfgPath = s.mcp.ConfigFilePath()
		statuses = s.mcp.Statuses()
	}
	cfgs := readMcpConfigAt(cfgPath)
	out := make([]mcpServerStatus, 0, len(cfgs))
	for name, entry := range cfgs {
		urlStr, _ := entry["url"].(string)
		cmdStr, _ := entry["command"].(string)
		transport, _ := entry["transport"].(string)
		if transport == "" {
			if urlStr != "" && cmdStr == "" {
				transport = "http"
			} else {
				transport = "stdio"
			}
		}
		disabled, _ := entry["disabled"].(bool)
		if enabledVal, ok := entry["enabled"].(bool); ok && !enabledVal {
			disabled = true
		}
		var args []string
		if rawArgs, ok := entry["args"].([]any); ok {
			for _, a := range rawArgs {
				if str, ok := a.(string); ok {
					args = append(args, str)
				}
			}
		}
		target := urlStr
		if transport != "http" {
			if len(args) > 0 {
				target = cmdStr + " " + strings.Join(args, " ")
			} else {
				target = cmdStr
			}
		}
		item := mcpServerStatus{
			Name:       name,
			Transport:  transport,
			Target:     strings.TrimSpace(target),
			Command:    cmdStr,
			URL:        urlStr,
			Args:       args,
			EnvKeys:    sortedMapKeys(mapToStringMap(entry["env"])),
			HeaderKeys: sortedMapKeys(mapToStringMap(entry["headers"])),
			Enabled:    !disabled,
			Status:     mcpclient.StatusConfiguredUnattached,
			Tools:      []string{},
		}
		if disabled {
			item.Status = mcpclient.StatusDisabled
		}
		if info, ok := statuses[name]; ok {
			item.Status = info.Status
			item.ToolCount = info.ToolCount
			item.Error = info.Error
			if len(info.ToolNames) > 0 {
				item.Tools = append([]string(nil), info.ToolNames...)
			}
		}
		out = append(out, item)
	}
	sort.Slice(out, func(i, j int) bool {
		return strings.ToLower(out[i].Name) < strings.ToLower(out[j].Name)
	})
	return map[string]any{
		"runtimeAttached": runtimeAttached,
		"servers":         out,
	}
}

func sortedMapKeys(m map[string]string) []string {
	if len(m) == 0 {
		return nil
	}
	keys := make([]string, 0, len(m))
	for k := range m {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	return keys
}

func (s *Server) handleMcpServers(w http.ResponseWriter, _ *http.Request) {
	writeJSON(w, http.StatusOK, s.buildMcpServersResponse())
}

func (s *Server) handleMcpReload(w http.ResponseWriter, r *http.Request) {
	var reloadErr error
	if s.mcp != nil {
		ctx, cancel := context.WithTimeout(r.Context(), 8*time.Second)
		defer cancel()
		reloadErr = s.mcp.Reload(ctx)
	}
	resp := s.buildMcpServersResponse()
	if reloadErr != nil {
		resp["reloadError"] = reloadErr.Error()
		writeJSON(w, http.StatusBadGateway, resp)
		return
	}
	writeJSON(w, http.StatusOK, resp)
}

func validMcpServerName(name string) bool {
	name = strings.TrimSpace(name)
	if name == "" || len(name) > 64 {
		return false
	}
	if strings.ContainsAny(name, "/\\") || strings.Contains(name, "..") {
		return false
	}
	for _, r := range name {
		if !(r >= 'a' && r <= 'z' || r >= 'A' && r <= 'Z' || r >= '0' && r <= '9' || r == '-' || r == '_' || r == '.') {
			return false
		}
	}
	return true
}

func validateMcpServerConfig(cfg map[string]any) error {
	transport, _ := cfg["transport"].(string)
	urlStr, _ := cfg["url"].(string)
	cmdStr, _ := cfg["command"].(string)
	if transport == "" {
		if urlStr != "" && cmdStr == "" {
			transport = "http"
			cfg["transport"] = transport
		} else {
			transport = "stdio"
			cfg["transport"] = transport
		}
	}
	if transport != "stdio" && transport != "http" {
		return errInvalid("transport must be stdio or http")
	}
	if transport == "http" && strings.TrimSpace(urlStr) == "" {
		return errInvalid("http transport requires url")
	}
	if transport == "stdio" && strings.TrimSpace(cmdStr) == "" {
		return errInvalid("stdio transport requires command")
	}
	if enabledVal, ok := cfg["enabled"].(bool); ok {
		cfg["disabled"] = !enabledVal
		delete(cfg, "enabled")
	}
	return nil
}

type errInvalid string

func (e errInvalid) Error() string { return string(e) }

func (s *Server) handleMcpServerPut(w http.ResponseWriter, r *http.Request) {
	name := r.PathValue("name")
	if !validMcpServerName(name) {
		writeError(w, http.StatusBadRequest, "INVALID_NAME", "invalid MCP server name")
		return
	}
	var cfg map[string]any
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1<<20)).Decode(&cfg); err != nil || cfg == nil {
		writeError(w, http.StatusBadRequest, "INVALID_BODY", "body must be a JSON object")
		return
	}
	if err := validateMcpServerConfig(cfg); err != nil {
		writeError(w, http.StatusBadRequest, "INVALID_CONFIG", err.Error())
		return
	}
	if s.mcp != nil {
		if err := s.mcp.UpsertServerConfig(name, cfg); err != nil {
			writeError(w, http.StatusInternalServerError, "CONFIG_WRITE_FAILED", err.Error())
			return
		}
		ctx, cancel := context.WithTimeout(r.Context(), 10*time.Second)
		defer cancel()
		_ = s.mcp.ReconnectServer(ctx, name)
	} else {
		if err := mcpclient.UpsertServer(name, cfg); err != nil {
			writeError(w, http.StatusInternalServerError, "CONFIG_WRITE_FAILED", err.Error())
			return
		}
	}
	writeJSON(w, http.StatusOK, s.buildMcpServersResponse())
}

func (s *Server) handleMcpServerDelete(w http.ResponseWriter, r *http.Request) {
	name := r.PathValue("name")
	if !validMcpServerName(name) {
		writeError(w, http.StatusBadRequest, "INVALID_NAME", "invalid MCP server name")
		return
	}
	if s.mcp != nil {
		if err := s.mcp.DeleteServerConfig(name); err != nil {
			writeError(w, http.StatusInternalServerError, "CONFIG_WRITE_FAILED", err.Error())
			return
		}
		s.mcp.RemoveServer(name)
	} else {
		if err := mcpclient.DeleteServer(name); err != nil {
			writeError(w, http.StatusInternalServerError, "CONFIG_WRITE_FAILED", err.Error())
			return
		}
	}
	writeJSON(w, http.StatusOK, s.buildMcpServersResponse())
}

func (s *Server) handleMcpServerTest(w http.ResponseWriter, r *http.Request) {
	name := r.PathValue("name")
	if !validMcpServerName(name) {
		writeError(w, http.StatusBadRequest, "INVALID_NAME", "invalid MCP server name")
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 10*time.Second)
	defer cancel()
	var (
		count int
		tools []string
		err   error
	)
	if s.mcp != nil {
		count, tools, err = s.mcp.TestServer(ctx, name)
	} else {
		cfgs, rerr := mcpclient.ReadServers()
		if rerr != nil {
			writeError(w, http.StatusInternalServerError, "CONFIG_READ_FAILED", rerr.Error())
			return
		}
		cfg, ok := cfgs[name]
		if !ok {
			writeError(w, http.StatusNotFound, "SERVER_NOT_FOUND", "unknown MCP server: "+name)
			return
		}
		count, tools, err = mcpclient.TestConfig(ctx, cfg)
	}
	if err != nil {
		if strings.Contains(err.Error(), "unknown MCP server") {
			writeError(w, http.StatusNotFound, "SERVER_NOT_FOUND", err.Error())
			return
		}
		writeJSON(w, http.StatusOK, map[string]any{
			"ok":        false,
			"toolCount": 0,
			"tools":     []string{},
			"error":     err.Error(),
		})
		return
	}
	if tools == nil {
		tools = []string{}
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"ok":        true,
		"toolCount": count,
		"tools":     tools,
	})
}

// --- skills ---

type skillRootDir struct {
	Label string
	Dir   string
}

func (s *Server) skillRoots(workspaceRoot string) []skillRootDir {
	root := strings.TrimSpace(workspaceRoot)
	if root == "" {
		root = s.resolveQueryRoot("")
	}
	home, _ := os.UserHomeDir()
	ruyiHome := provider.RuyiHome(os.Getenv)
	var roots []skillRootDir
	if root != "" {
		roots = append(roots,
			skillRootDir{"workspace", filepath.Join(root, ".ruyi", "skills")},
			skillRootDir{"workspace", filepath.Join(root, ".agents", "skills")},
			skillRootDir{"workspace", filepath.Join(root, ".claude", "skills")},
		)
	}
	if ruyiHome != "" {
		roots = append(roots, skillRootDir{"~/.ruyi", filepath.Join(ruyiHome, "skills")})
	}
	if home != "" {
		roots = append(roots,
			skillRootDir{"~/.agents", filepath.Join(home, ".agents", "skills")},
			skillRootDir{"~/.claude", filepath.Join(home, ".claude", "skills")},
			skillRootDir{"~/.gemini", filepath.Join(home, ".gemini", "config", "skills")},
		)
	}
	return roots
}

func parseSkillFrontmatter(raw string) (name, description string) {
	norm := strings.ReplaceAll(raw, "\r\n", "\n")
	if !strings.HasPrefix(norm, "---\n") {
		return "", ""
	}
	end := strings.Index(norm[4:], "\n---")
	if end < 0 {
		return "", ""
	}
	header := norm[4 : 4+end]
	for _, line := range strings.Split(header, "\n") {
		trimmed := strings.TrimSpace(line)
		if strings.HasPrefix(trimmed, "name:") {
			name = strings.Trim(strings.TrimSpace(strings.TrimPrefix(trimmed, "name:")), `"'`)
		} else if strings.HasPrefix(trimmed, "description:") {
			description = strings.Trim(strings.TrimSpace(strings.TrimPrefix(trimmed, "description:")), `"'`)
		}
	}
	return name, description
}

func parseSkillDisabled(raw string) bool {
	norm := strings.ReplaceAll(raw, "\r\n", "\n")
	if !strings.HasPrefix(norm, "---\n") {
		return false
	}
	end := strings.Index(norm[4:], "\n---")
	if end < 0 {
		return false
	}
	header := norm[4 : 4+end]
	for _, line := range strings.Split(header, "\n") {
		trimmed := strings.TrimSpace(line)
		if strings.HasPrefix(trimmed, "disabled:") {
			v := strings.ToLower(strings.Trim(strings.TrimSpace(strings.TrimPrefix(trimmed, "disabled:")), `"'`))
			return v == "true" || v == "yes" || v == "1"
		}
		if strings.HasPrefix(trimmed, "enabled:") {
			v := strings.ToLower(strings.Trim(strings.TrimSpace(strings.TrimPrefix(trimmed, "enabled:")), `"'`))
			if v == "false" || v == "no" || v == "0" {
				return true
			}
		}
	}
	return false
}

func skillBody(raw string) string {
	norm := strings.ReplaceAll(raw, "\r\n", "\n")
	if !strings.HasPrefix(norm, "---\n") {
		return strings.TrimSpace(norm)
	}
	rest := norm[4:]
	idx := strings.Index(rest, "\n---")
	if idx < 0 {
		return strings.TrimSpace(norm)
	}
	body := rest[idx+4:]
	return strings.TrimSpace(body)
}

func setSkillFrontmatterDisabled(raw string, disabled bool, fallbackName string) string {
	norm := strings.ReplaceAll(raw, "\r\n", "\n")
	if !strings.HasPrefix(norm, "---\n") {
		if !disabled {
			return raw
		}
		name := fallbackName
		if name == "" {
			name = "skill"
		}
		return "---\nname: " + name + "\ndisabled: true\n---\n\n" + norm
	}
	rest := norm[4:]
	idx := strings.Index(rest, "\n---")
	if idx < 0 {
		return raw
	}
	header := rest[:idx]
	tail := rest[idx+4:]
	lines := strings.Split(header, "\n")
	kept := make([]string, 0, len(lines)+1)
	for _, line := range lines {
		trimmed := strings.TrimSpace(line)
		if strings.HasPrefix(trimmed, "disabled:") {
			continue
		}
		if !disabled && strings.HasPrefix(trimmed, "enabled:") {
			continue
		}
		kept = append(kept, line)
	}
	if disabled {
		kept = append(kept, "disabled: true")
	}
	out := "---\n" + strings.Join(kept, "\n") + "\n---" + tail
	if !strings.HasSuffix(out, "\n") {
		out += "\n"
	}
	return out
}

func (s *Server) handleListSkills(w http.ResponseWriter, r *http.Request) {
	root := s.resolveQueryRoot(r.URL.Query().Get("root"))
	seen := map[string]bool{}
	out := []skillSummary{}
	for _, sr := range s.skillRoots(root) {
		entries, err := os.ReadDir(sr.Dir)
		if err != nil {
			continue
		}
		for _, entry := range entries {
			if !entry.IsDir() {
				continue
			}
			skillPath := filepath.Join(sr.Dir, entry.Name(), "SKILL.md")
			if seen[skillPath] {
				continue
			}
			raw, err := os.ReadFile(skillPath)
			if err != nil {
				continue
			}
			seen[skillPath] = true
			name, desc := parseSkillFrontmatter(string(raw))
			if name == "" {
				name = entry.Name()
			}
			out = append(out, skillSummary{
				Name:        name,
				Description: desc,
				Source:      sr.Label,
				Path:        skillPath,
				Enabled:     !parseSkillDisabled(string(raw)),
			})
		}
	}
	sort.Slice(out, func(i, j int) bool {
		return strings.ToLower(out[i].Name) < strings.ToLower(out[j].Name)
	})
	writeJSON(w, http.StatusOK, map[string]any{
		"skills": out,
	})
}

func hasSensitiveSkillSegment(p string) bool {
	for _, seg := range strings.Split(filepath.ToSlash(filepath.Clean(p)), "/") {
		switch strings.ToLower(seg) {
		case ".git", ".ssh", ".aws", ".gnupg", ".kube":
			return true
		}
	}
	return false
}

func (s *Server) isAllowedWorkspaceRoot(raw string) bool {
	trimmed := strings.TrimSpace(raw)
	if trimmed == "" {
		return true
	}
	cand := filepath.Clean(trimmed)
	if !filepath.IsAbs(cand) {
		return false
	}
	realCand, err := filepath.EvalSymlinks(cand)
	if err != nil {
		realCand = cand
	}
	for _, root := range s.defaultRoots {
		rc := filepath.Clean(root)
		realRoot, err := filepath.EvalSymlinks(rc)
		if err != nil {
			realRoot = rc
		}
		if realCand == realRoot {
			return true
		}
	}
	return false
}

// resolveRealPath resolves symlinks for target when it exists, or for its
// nearest existing parent directory when creating a new file.
func resolveRealPath(target string) (string, error) {
	cleaned := filepath.Clean(target)
	if real, err := filepath.EvalSymlinks(cleaned); err == nil {
		return real, nil
	}
	dir := filepath.Dir(cleaned)
	base := filepath.Base(cleaned)
	if dir == cleaned {
		return cleaned, nil
	}
	realDir, err := resolveRealPath(dir)
	if err != nil {
		return "", err
	}
	return filepath.Join(realDir, base), nil
}

func isWithinRealRoot(realRoot, realTarget string) bool {
	rel, err := filepath.Rel(realRoot, realTarget)
	return err == nil && rel != "." && !strings.HasPrefix(rel, "..") && !filepath.IsAbs(rel)
}

func (s *Server) matchAllowedSkillRoot(target string, roots []skillRootDir) (string, string, bool) {
	if hasSensitiveSkillSegment(target) {
		return "", "", false
	}
	realTarget, err := resolveRealPath(target)
	if err != nil || hasSensitiveSkillSegment(realTarget) {
		return "", "", false
	}
	for _, sr := range roots {
		root := filepath.Clean(sr.Dir)
		realRoot, err := filepath.EvalSymlinks(root)
		if err != nil {
			continue
		}
		if isWithinRealRoot(realRoot, realTarget) {
			return realTarget, sr.Label, true
		}
	}
	return "", "", false
}

func isSkillFrontmatterStripKey(line string) bool {
	if line == "" || strings.HasPrefix(line, " ") || strings.HasPrefix(line, "\t") {
		return false
	}
	return strings.HasPrefix(line, "name:") ||
		strings.HasPrefix(line, "description:") ||
		strings.HasPrefix(line, "disabled:") ||
		strings.HasPrefix(line, "enabled:")
}

func updateSkillFrontmatter(existing, name, desc string, disabled bool, skillText string) string {
	norm := strings.ReplaceAll(existing, "\r\n", "\n")
	var kept []string
	if strings.HasPrefix(norm, "---\n") {
		if end := strings.Index(norm[4:], "\n---"); end >= 0 {
			header := norm[4 : 4+end]
			lines := strings.Split(header, "\n")
			skippingBlock := false
			for _, line := range lines {
				if skippingBlock {
					// Indented lines or blank lines belong to the stripped YAML key's block scalar.
					if line == "" || strings.HasPrefix(line, " ") || strings.HasPrefix(line, "\t") {
						continue
					}
					skippingBlock = false
				}
				if isSkillFrontmatterStripKey(line) {
					skippingBlock = true
					continue
				}
				kept = append(kept, line)
			}
		}
	}
	var b strings.Builder
	b.WriteString("---\n")
	b.WriteString("name: " + name + "\n")
	if desc != "" {
		b.WriteString("description: " + desc + "\n")
	}
	if disabled {
		b.WriteString("disabled: true\n")
	}
	for _, line := range kept {
		b.WriteString(line + "\n")
	}
	b.WriteString("---\n\n")
	b.WriteString(skillText)
	if !strings.HasSuffix(b.String(), "\n") {
		b.WriteString("\n")
	}
	return b.String()
}

func (s *Server) handleSkillPut(w http.ResponseWriter, r *http.Request) {
	name := r.PathValue("name")
	ruyiHome := provider.RuyiHome(os.Getenv)
	if ruyiHome == "" {
		writeError(w, http.StatusInternalServerError, "NO_HOME", "ruyi home directory is unavailable")
		return
	}
	var body struct {
		Description *string `json:"description"`
		Body        *string `json:"body"`
		Enabled     *bool   `json:"enabled"`
		Path        string  `json:"path"`
		Root        string  `json:"root"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 2<<20)).Decode(&body); err != nil {
		writeError(w, http.StatusBadRequest, "INVALID_BODY", "body must be a JSON object")
		return
	}
	trimmedPath := strings.TrimSpace(body.Path)
	if trimmedPath == "" && !skillNamePattern.MatchString(name) {
		writeError(w, http.StatusBadRequest, "INVALID_NAME", "skill name must match [a-zA-Z0-9][a-zA-Z0-9._-]*")
		return
	}
	sourceLabel := "~/.ruyi"
	var dir, skillPath string
	if trimmedPath != "" {
		if !s.isAllowedWorkspaceRoot(body.Root) {
			writeError(w, http.StatusForbidden, "FORBIDDEN", "root is outside allowed workspace roots")
			return
		}
		target := filepath.Clean(trimmedPath)
		if !filepath.IsAbs(target) || filepath.Base(target) != "SKILL.md" {
			writeError(w, http.StatusBadRequest, "INVALID_PATH", "path must be an absolute path to SKILL.md")
			return
		}
		realTarget, label, allowed := s.matchAllowedSkillRoot(target, s.skillRoots(s.resolveQueryRoot(body.Root)))
		if !allowed {
			writeError(w, http.StatusForbidden, "FORBIDDEN", "path is outside known skill directories")
			return
		}
		sourceLabel = label
		skillPath = realTarget
		dir = filepath.Dir(realTarget)
	} else {
		dir = filepath.Join(ruyiHome, "skills", name)
		skillPath = filepath.Join(dir, "SKILL.md")
	}
	existing, _ := os.ReadFile(skillPath)
	oldName, oldDesc := parseSkillFrontmatter(string(existing))
	if trimmedPath != "" && oldName != "" {
		name = oldName
	}
	desc := oldDesc
	if body.Description != nil {
		desc = strings.TrimSpace(strings.ReplaceAll(*body.Description, "\n", " "))
	}
	skillText := skillBody(string(existing))
	if body.Body != nil {
		skillText = strings.TrimSpace(*body.Body)
	}
	disabled := false
	if len(existing) > 0 {
		disabled = parseSkillDisabled(string(existing))
	}
	if body.Enabled != nil {
		disabled = !*body.Enabled
	}
	if err := os.MkdirAll(dir, 0o700); err != nil {
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	outContent := updateSkillFrontmatter(string(existing), name, desc, disabled, skillText)
	if err := writeSkillFileAtomic(skillPath, []byte(outContent)); err != nil {
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"ok": true,
		"skill": skillSummary{
			Name:        name,
			Description: desc,
			Source:      sourceLabel,
			Path:        skillPath,
			Enabled:     !disabled,
		},
	})
}

// writeSkillFileAtomic writes content to path via a same-directory temp file
// created with os.CreateTemp, then renames it into place. Concurrent saves no
// longer share a fixed .tmp name and can no longer clobber each other.
func writeSkillFileAtomic(path string, content []byte) error {
	dir := filepath.Dir(path)
	tmpFile, err := os.CreateTemp(dir, ".skill-tmp-*")
	if err != nil {
		return err
	}
	tmp := tmpFile.Name()
	cleanup := func() {
		_ = tmpFile.Close()
		_ = os.Remove(tmp)
	}
	if err := tmpFile.Chmod(0o600); err != nil {
		cleanup()
		return err
	}
	if _, err := tmpFile.Write(content); err != nil {
		cleanup()
		return err
	}
	if err := tmpFile.Close(); err != nil {
		_ = os.Remove(tmp)
		return err
	}
	if err := os.Rename(tmp, path); err != nil {
		_ = os.Remove(tmp)
		return err
	}
	return nil
}

func (s *Server) handleSkillDelete(w http.ResponseWriter, r *http.Request) {
	name := r.PathValue("name")
	rawPath := strings.TrimSpace(r.URL.Query().Get("path"))
	if rawPath == "" && !skillNamePattern.MatchString(name) {
		writeError(w, http.StatusBadRequest, "INVALID_NAME", "invalid skill name")
		return
	}
	ruyiHome := provider.RuyiHome(os.Getenv)
	if ruyiHome == "" {
		writeError(w, http.StatusInternalServerError, "NO_HOME", "ruyi home directory is unavailable")
		return
	}
	base := filepath.Clean(filepath.Join(ruyiHome, "skills"))
	dir := filepath.Join(base, name)
	if rawPath != "" {
		target := filepath.Clean(rawPath)
		if !filepath.IsAbs(target) || filepath.Base(target) != "SKILL.md" {
			writeError(w, http.StatusBadRequest, "INVALID_PATH", "path must be an absolute path to SKILL.md")
			return
		}
		dir = filepath.Dir(target)
	}
	if hasSensitiveSkillSegment(dir) {
		writeError(w, http.StatusForbidden, "FORBIDDEN", "only user skills under ~/.ruyi/skills can be deleted from here")
		return
	}
	realBase, err := filepath.EvalSymlinks(base)
	if err != nil {
		writeError(w, http.StatusForbidden, "NOT_USER_SKILL", "only user skills under ~/.ruyi/skills can be deleted from here")
		return
	}
	realDir, err := filepath.EvalSymlinks(dir)
	if err != nil || !isWithinRealRoot(realBase, realDir) || hasSensitiveSkillSegment(realDir) {
		writeError(w, http.StatusForbidden, "FORBIDDEN", "only user skills under ~/.ruyi/skills can be deleted from here")
		return
	}
	info, err := os.Stat(realDir)
	if err != nil || !info.IsDir() {
		writeError(w, http.StatusForbidden, "NOT_USER_SKILL", "only user skills under ~/.ruyi/skills can be deleted from here")
		return
	}
	if err := os.RemoveAll(realDir); err != nil {
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"ok": true})
}

func (s *Server) handleSkillSetEnabled(w http.ResponseWriter, r *http.Request) {
	var body struct {
		Path    string `json:"path"`
		Enabled bool   `json:"enabled"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1<<20)).Decode(&body); err != nil {
		writeError(w, http.StatusBadRequest, "INVALID_BODY", "body must be JSON with path and enabled")
		return
	}
	target := filepath.Clean(strings.TrimSpace(body.Path))
	if target == "" || !filepath.IsAbs(target) || filepath.Base(target) != "SKILL.md" {
		writeError(w, http.StatusBadRequest, "INVALID_PATH", "path must be an absolute path to SKILL.md")
		return
	}
	realTarget, _, allowed := s.matchAllowedSkillRoot(target, s.skillRoots(""))
	if !allowed {
		writeError(w, http.StatusForbidden, "FORBIDDEN", "path is outside known skill directories")
		return
	}
	target = realTarget
	raw, err := os.ReadFile(target)
	if err != nil {
		writeError(w, http.StatusNotFound, "NOT_FOUND", "SKILL.md not found")
		return
	}
	fallbackName := filepath.Base(filepath.Dir(target))
	updated := setSkillFrontmatterDisabled(string(raw), !body.Enabled, fallbackName)
	mode := os.FileMode(0o600)
	if info, statErr := os.Stat(target); statErr == nil {
		mode = info.Mode().Perm()
	}
	tmpFile, err := os.CreateTemp(filepath.Dir(target), ".skill-tmp-*")
	if err != nil {
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	tmp := tmpFile.Name()
	if err := tmpFile.Chmod(mode); err != nil {
		_ = tmpFile.Close()
		_ = os.Remove(tmp)
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	if _, err := tmpFile.Write([]byte(updated)); err != nil {
		_ = tmpFile.Close()
		_ = os.Remove(tmp)
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	if err := tmpFile.Close(); err != nil {
		_ = os.Remove(tmp)
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	if err := os.Rename(tmp, target); err != nil {
		_ = os.Remove(tmp)
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"ok": true, "enabled": body.Enabled})
}

// expandSkillPrompt expands a leading "/skill-name args" prompt into the skill
// instructions plus user args, returning the original display text and skill name.
func (s *Server) expandSkillPrompt(workspaceRoot, text string) (expanded, display, skillName string) {
	trimmed := strings.TrimSpace(text)
	if !strings.HasPrefix(trimmed, "/") || len(trimmed) < 2 {
		return text, "", ""
	}
	rest := trimmed[1:]
	cmd := rest
	args := ""
	if idx := strings.IndexAny(rest, " \t\n"); idx >= 0 {
		cmd = rest[:idx]
		args = strings.TrimSpace(rest[idx+1:])
	}
	if cmd == "" {
		return text, "", ""
	}
	for _, sr := range s.skillRoots(workspaceRoot) {
		entries, err := os.ReadDir(sr.Dir)
		if err != nil {
			continue
		}
		for _, entry := range entries {
			if !entry.IsDir() {
				continue
			}
			path := filepath.Join(sr.Dir, entry.Name(), "SKILL.md")
			raw, err := os.ReadFile(path)
			if err != nil {
				continue
			}
			name, _ := parseSkillFrontmatter(string(raw))
			if name == "" {
				name = entry.Name()
			}
			if name != cmd {
				continue
			}
			if parseSkillDisabled(string(raw)) {
				return text, "", ""
			}
			body := skillBody(string(raw))
			if body == "" {
				return text, "", ""
			}
			var b strings.Builder
			b.WriteString("<skill name=\"" + name + "\">\n")
			b.WriteString(body)
			b.WriteString("\n</skill>")
			if args != "" {
				b.WriteString("\n\n" + args)
			}
			return b.String(), trimmed, name
		}
	}
	return text, "", ""
}
