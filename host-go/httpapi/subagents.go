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

const maxSubagentBodyBytes = 256 * 1024

type subagentResponseItem struct {
	extensions.SubagentSpec
	Editable bool `json:"editable"`
}

func (s *Server) subagentDirs(workspaceRoot string) []string {
	var dirs []string
	if userDir := s.userSubagentDir(); userDir != "" {
		dirs = append(dirs, userDir)
	}
	root := s.resolveQueryRoot(workspaceRoot)
	if root != "" {
		dirs = append(dirs, filepath.Join(root, ".ruyi", "subagents"))
	}
	return dirs
}

func (s *Server) userSubagentDir() string {
	ruyiHome := provider.RuyiHome(os.Getenv)
	if ruyiHome == "" {
		return ""
	}
	return filepath.Join(ruyiHome, "subagents")
}

// userSubagentFileMap maps spec.ID -> manifest path for valid regular .json files
// directly inside userDir. Symlinks, subdirectories, and files outside userDir are
// excluded. The first file in directory order wins, matching LoadSubagentsFromDirs.
func userSubagentFileMap(userDir string) map[string]string {
	out := map[string]string{}
	if strings.TrimSpace(userDir) == "" {
		return out
	}
	cleanDir := cleanAbsPath(userDir)
	entries, err := os.ReadDir(cleanDir)
	if err != nil {
		return out
	}
	for _, entry := range entries {
		if entry.IsDir() || !strings.HasSuffix(entry.Name(), ".json") {
			continue
		}
		path := filepath.Join(cleanDir, entry.Name())
		if filepath.Dir(path) != cleanDir {
			continue
		}
		info, err := os.Lstat(path)
		if err != nil || !info.Mode().IsRegular() {
			continue
		}
		raw, err := os.ReadFile(path)
		if err != nil {
			continue
		}
		var spec extensions.SubagentSpec
		if json.Unmarshal(raw, &spec) != nil || extensions.ValidateSubagent(spec) != nil {
			continue
		}
		if _, exists := out[spec.ID]; !exists {
			out[spec.ID] = path
		}
	}
	return out
}

// resolveUserSubagentFile returns the manifest path inside cleanAbsPath(userDir)
// that defines id. Only regular (non-symlink) files directly under userDir qualify.
func resolveUserSubagentFile(userDir, id string) (string, bool) {
	if strings.TrimSpace(userDir) == "" || !extensions.ValidID(id) {
		return "", false
	}
	if path, ok := userSubagentFileMap(userDir)[id]; ok {
		return path, true
	}
	// Fallback for a <id>.json file whose stored spec currently fails validation.
	cleanDir := cleanAbsPath(userDir)
	candidate := filepath.Join(cleanDir, id+".json")
	if filepath.Dir(candidate) != cleanDir || !strings.HasSuffix(candidate, ".json") {
		return "", false
	}
	info, err := os.Lstat(candidate)
	if err != nil || !info.Mode().IsRegular() {
		return "", false
	}
	return candidate, true
}

// writeSubagentManifest atomically writes a user subagent manifest to targetPath
// (defaulting to dir/<id>.json when targetPath is empty) with mode 0600,
// creating dir with mode 0700.
func writeSubagentManifest(dir, targetPath string, spec extensions.SubagentSpec) error {
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return err
	}
	if err := os.Chmod(dir, 0o700); err != nil {
		return err
	}
	if targetPath == "" {
		targetPath = filepath.Join(dir, spec.ID+".json")
	}
	raw, err := json.MarshalIndent(spec, "", "  ")
	if err != nil {
		return err
	}
	raw = append(raw, '\n')
	tmp, err := os.CreateTemp(dir, ".subagent-*.tmp")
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
	if err := os.Rename(tmpName, targetPath); err != nil {
		_ = os.Remove(tmpName)
		return err
	}
	return nil
}

func writeSubagentValidationError(w http.ResponseWriter, err error) {
	code := "INVALID_SUBAGENT_SPEC"
	if errors.Is(err, extensions.ErrLimitExceeds) {
		code = "HARD_LIMIT_OVERRIDE"
	}
	writeError(w, http.StatusBadRequest, code, err.Error())
}

// handleListSubagents lists validated subagent manifests with an editable flag
// for entries backed by a file in the user subagent directory.
func (s *Server) handleListSubagents(w http.ResponseWriter, r *http.Request) {
	userFiles := userSubagentFileMap(s.userSubagentDir())
	specs := extensions.LoadSubagentsFromDirs(s.subagentDirs(r.URL.Query().Get("root")))
	items := make([]subagentResponseItem, 0, len(specs))
	for _, spec := range specs {
		_, editable := userFiles[spec.ID]
		items = append(items, subagentResponseItem{SubagentSpec: spec, Editable: editable})
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"subagents":      items,
		"runtimeEnabled": extensions.SubagentRuntimeEnabled,
		"runtimeStatus":  extensions.SubagentRuntimeStatus,
		"runtimeNotice":  extensions.SubagentRuntimeNotice,
	})
}

// handleSubagentPut creates or replaces a user subagent manifest at
// $RUYI_HOME/subagents/<id>.json. Workspace manifests are never written.
func (s *Server) handleSubagentPut(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	if !extensions.ValidID(id) {
		writeError(w, http.StatusBadRequest, "INVALID_SUBAGENT_ID", "subagent id must match ^[a-zA-Z0-9][a-zA-Z0-9._-]{0,63}$")
		return
	}
	var spec extensions.SubagentSpec
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, maxSubagentBodyBytes)).Decode(&spec); err != nil {
		writeError(w, http.StatusBadRequest, "INVALID_BODY", "body must be a JSON subagent manifest (max 256 KiB)")
		return
	}
	if strings.TrimSpace(spec.ID) == "" {
		spec.ID = id
	} else if spec.ID != id {
		writeError(w, http.StatusBadRequest, "ID_MISMATCH", "subagent id must match the id in the path")
		return
	}
	if err := extensions.ValidateSubagent(spec); err != nil {
		writeSubagentValidationError(w, err)
		return
	}
	dir := s.userSubagentDir()
	if dir == "" {
		writeError(w, http.StatusInternalServerError, "NO_HOME", "ruyi home directory is unavailable")
		return
	}
	targetPath := userSubagentFileMap(dir)[spec.ID]
	if err := writeSubagentManifest(dir, targetPath, spec); err != nil {
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"ok":       true,
		"subagent": subagentResponseItem{SubagentSpec: spec, Editable: true},
	})
}

// handleSubagentDelete removes a manifest from the user subagent directory only.
func (s *Server) handleSubagentDelete(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	if !extensions.ValidID(id) {
		writeError(w, http.StatusBadRequest, "INVALID_SUBAGENT_ID", "subagent id must match ^[a-zA-Z0-9][a-zA-Z0-9._-]{0,63}$")
		return
	}
	dir := s.userSubagentDir()
	if dir == "" {
		writeError(w, http.StatusInternalServerError, "NO_HOME", "ruyi home directory is unavailable")
		return
	}
	path, ok := resolveUserSubagentFile(dir, id)
	if !ok {
		writeError(w, http.StatusNotFound, "NOT_FOUND", "user subagent manifest not found")
		return
	}
	if err := os.Remove(path); err != nil {
		if os.IsNotExist(err) {
			writeError(w, http.StatusNotFound, "NOT_FOUND", "user subagent manifest not found")
			return
		}
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"ok": true})
}
