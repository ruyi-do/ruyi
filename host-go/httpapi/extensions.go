package httpapi

import (
	"encoding/json"
	"net/http"
	"os"
	"path/filepath"

	"ruyi.local/host/extensions"
	"ruyi.local/host/provider"
)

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

// handleListExtensions lists validated extension manifests. This is a configuration
// validation preview only: the host does not execute extensions.
func (s *Server) handleListExtensions(w http.ResponseWriter, r *http.Request) {
	reg := s.extensions
	if reg == nil {
		reg = extensions.NewRegistry()
		for _, dir := range s.extensionDirs(r.URL.Query().Get("root")) {
			_, _ = reg.LoadFromDir(dir)
		}
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"extensions":     reg.List(),
		"runtimeEnabled": extensions.RuntimeEnabled,
		"runtimeStatus":  extensions.RuntimeStatus,
		"runtimeNotice":  extensions.RuntimeNotice,
	})
}

// handleListSubagents lists validated subagent manifests. This is a configuration
// validation preview only: the host does not run subagents.
func (s *Server) handleListSubagents(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, http.StatusOK, map[string]any{
		"subagents":      extensions.LoadSubagentsFromDirs(s.subagentDirs(r.URL.Query().Get("root"))),
		"runtimeEnabled": extensions.RuntimeEnabled,
		"runtimeStatus":  extensions.RuntimeStatus,
		"runtimeNotice":  extensions.RuntimeNotice,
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
