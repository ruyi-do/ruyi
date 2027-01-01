package httpapi

import (
	"encoding/json"
	"errors"
	"net/http"
	"os"
	"path/filepath"
	"strings"

	"ruyi.local/host/extensions"
	"ruyi.local/host/provider"
)

const maxExtensionBodyBytes = 256 * 1024

func (s *Server) extensionDirs(workspaceRoot string) []string {
	var dirs []string
	if ruyiHome := provider.RuyiHome(os.Getenv); ruyiHome != "" {
		dirs = append(dirs, filepath.Join(ruyiHome, "extensions"))
	}
	root := s.resolveQueryRoot(workspaceRoot)
	if root != "" {
		dirs = append(dirs, filepath.Join(root, ".ruyi", "extensions"))
	}
	return dirs
}

func (s *Server) userExtensionsDir() string {
	ruyiHome := provider.RuyiHome(os.Getenv)
	if ruyiHome == "" {
		return ""
	}
	return filepath.Join(ruyiHome, "extensions")
}

func (s *Server) subagentDirs(workspaceRoot string) []string {
	var dirs []string
	if ruyiHome := provider.RuyiHome(os.Getenv); ruyiHome != "" {
		dirs = append(dirs, filepath.Join(ruyiHome, "subagents"))
	}
	root := s.resolveQueryRoot(workspaceRoot)
	if root != "" {
		dirs = append(dirs, filepath.Join(root, ".ruyi", "subagents"))
	}
	return dirs
}

func writeExtensionValidationError(w http.ResponseWriter, err error) {
	code := "INVALID_EXTENSION_SPEC"
	if errors.Is(err, extensions.ErrLimitExceeds) {
		code = "HARD_LIMIT_OVERRIDE"
	}
	writeError(w, http.StatusBadRequest, code, err.Error())
}

// writeExtensionManifest atomically writes a user extension manifest to
// dir/<id>.json with mode 0600, creating dir with mode 0700.
func writeExtensionManifest(dir string, m extensions.Manifest) error {
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return err
	}
	if err := os.Chmod(dir, 0o700); err != nil {
		return err
	}
	raw, err := json.MarshalIndent(m, "", "  ")
	if err != nil {
		return err
	}
	raw = append(raw, '\n')
	tmp, err := os.CreateTemp(dir, ".extension-*.tmp")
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
	if err := os.Rename(tmpName, filepath.Join(dir, m.ID+".json")); err != nil {
		_ = os.Remove(tmpName)
		return err
	}
	return nil
}

// handleListExtensions lists validated extension manifests, reading fresh from
// the user and workspace extension directories on every request.
func (s *Server) handleListExtensions(w http.ResponseWriter, r *http.Request) {
	reg := extensions.NewRegistry()
	dirs := s.extensionDirs(r.URL.Query().Get("root"))
	managed := map[string]bool{}
	for _, dir := range dirs {
		if dir != "" {
			managed[cleanAbsPath(dir)] = true
		}
	}
	for _, root := range s.defaultRoots {
		managed[cleanAbsPath(filepath.Join(root, ".ruyi", "extensions"))] = true
	}
	for _, dir := range dirs {
		_, _ = reg.LoadFromDir(dir)
	}
	if s.extensions != nil {
		for _, m := range s.extensions.List() {
			if _, exists := reg.Get(m.ID); exists {
				continue
			}
			if m.SourceDir != "" && managed[cleanAbsPath(m.SourceDir)] {
				continue
			}
			_ = reg.Register(m)
		}
	}
	userDir := cleanAbsPath(s.userExtensionsDir())
	listed := reg.List()
	for i := range listed {
		editable := listed[i].SourceDir != "" && cleanAbsPath(listed[i].SourceDir) == userDir
		listed[i].Editable = &editable
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"extensions":     listed,
		"runtimeEnabled": extensions.RuntimeEnabled,
		"runtimeStatus":  extensions.RuntimeStatus,
		"runtimeNotice":  extensions.RuntimeNotice,
	})
}

func cleanAbsPath(path string) string {
	if abs, err := filepath.Abs(path); err == nil {
		return filepath.Clean(abs)
	}
	return filepath.Clean(path)
}

// handleExtensionPut installs or replaces a user extension manifest at
// $RUYI_HOME/extensions/<id>.json.
func (s *Server) handleExtensionPut(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	if !extensions.ValidID(id) {
		writeError(w, http.StatusBadRequest, "INVALID_EXTENSION_ID", "extension id must match ^[a-zA-Z0-9][a-zA-Z0-9._-]{0,63}$")
		return
	}
	var m extensions.Manifest
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, maxExtensionBodyBytes)).Decode(&m); err != nil {
		writeError(w, http.StatusBadRequest, "INVALID_BODY", "body must be a JSON extension manifest")
		return
	}
	if strings.TrimSpace(m.ID) == "" {
		m.ID = id
	} else if m.ID != id {
		writeError(w, http.StatusBadRequest, "ID_MISMATCH", "manifest id must match the id in the path")
		return
	}
	if err := extensions.ValidateManifest(m); err != nil {
		writeExtensionValidationError(w, err)
		return
	}
	dir := s.userExtensionsDir()
	if dir == "" {
		writeError(w, http.StatusInternalServerError, "NO_HOME", "ruyi home directory is unavailable")
		return
	}
	if err := writeExtensionManifest(dir, m); err != nil {
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"ok": true, "extension": m})
}

// handleExtensionSetEnabled flips the enabled field of a user extension manifest.
func (s *Server) handleExtensionSetEnabled(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	if !extensions.ValidID(id) {
		writeError(w, http.StatusBadRequest, "INVALID_EXTENSION_ID", "extension id must match ^[a-zA-Z0-9][a-zA-Z0-9._-]{0,63}$")
		return
	}
	var body struct {
		Enabled *bool `json:"enabled"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1<<20)).Decode(&body); err != nil || body.Enabled == nil {
		writeError(w, http.StatusBadRequest, "INVALID_BODY", "body must be JSON with an enabled boolean")
		return
	}
	dir := s.userExtensionsDir()
	if dir == "" {
		writeError(w, http.StatusInternalServerError, "NO_HOME", "ruyi home directory is unavailable")
		return
	}
	path := filepath.Join(dir, id+".json")
	raw, err := os.ReadFile(path)
	if err != nil {
		if os.IsNotExist(err) {
			writeError(w, http.StatusNotFound, "NOT_FOUND", "extension not found")
			return
		}
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	var m extensions.Manifest
	if err := json.Unmarshal(raw, &m); err != nil {
		writeError(w, http.StatusBadRequest, "INVALID_EXTENSION_SPEC", "stored extension manifest is not valid JSON")
		return
	}
	m.Enabled = *body.Enabled
	if err := extensions.ValidateManifest(m); err != nil {
		writeExtensionValidationError(w, err)
		return
	}
	if err := writeExtensionManifest(dir, m); err != nil {
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"ok": true, "extension": m})
}

// handleExtensionDelete removes a user extension manifest.
func (s *Server) handleExtensionDelete(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	if !extensions.ValidID(id) {
		writeError(w, http.StatusBadRequest, "INVALID_EXTENSION_ID", "extension id must match ^[a-zA-Z0-9][a-zA-Z0-9._-]{0,63}$")
		return
	}
	dir := s.userExtensionsDir()
	if dir == "" {
		writeError(w, http.StatusInternalServerError, "NO_HOME", "ruyi home directory is unavailable")
		return
	}
	if err := os.Remove(filepath.Join(dir, id+".json")); err != nil {
		if os.IsNotExist(err) {
			writeError(w, http.StatusNotFound, "NOT_FOUND", "extension not found")
			return
		}
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"ok": true})
}

// handleListSubagents lists validated subagent manifests. The host parallel
// subagent runtime resolves these manifests; the kernel built-in sequential
// subagent tool still uses its fixed template.
func (s *Server) handleListSubagents(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, http.StatusOK, map[string]any{
		"subagents":      extensions.LoadSubagentsFromDirs(s.subagentDirs(r.URL.Query().Get("root"))),
		"runtimeEnabled": extensions.SubagentRuntimeEnabled,
		"runtimeStatus":  extensions.SubagentRuntimeStatus,
		"runtimeNotice":  extensions.SubagentRuntimeNotice,
	})
}

func (s *Server) handleValidateAttachment(w http.ResponseWriter, r *http.Request) {
	var body extensions.Attachment
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1<<20)).Decode(&body); err != nil {
		writeError(w, http.StatusBadRequest, "INVALID_BODY", "body must be a JSON attachment object")
		return
	}
	if err := extensions.ValidateAttachment(body, s.defaultRoots); err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]any{
			"ok":    false,
			"error": err.Error(),
		})
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"ok": true})
}
