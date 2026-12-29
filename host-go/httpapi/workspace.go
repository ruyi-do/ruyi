package httpapi

import (
	"context"
	"io/fs"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
	"time"
)

type workspaceFileItem struct {
	Path string `json:"path"`
	Name string `json:"name"`
}

func (s *Server) resolveQueryRoot(raw string) string {
	trimmed := strings.TrimSpace(raw)
	if trimmed != "" {
		return filepath.Clean(trimmed)
	}
	if len(s.defaultRoots) > 0 {
		return filepath.Clean(s.defaultRoots[0])
	}
	return ""
}

func isIgnoredDirName(name string) bool {
	switch name {
	case ".git", ".hg", ".svn", "node_modules", "build", "dist", "target",
		".dart_tool", ".probe-out", ".next", ".venv", "__pycache__", "Pods":
		return true
	default:
		return false
	}
}

func (s *Server) handleWorkspaceFiles(w http.ResponseWriter, r *http.Request) {
	root := s.resolveQueryRoot(r.URL.Query().Get("root"))
	if root == "" {
		writeJSON(w, http.StatusOK, map[string]any{"root": "", "files": []workspaceFileItem{}})
		return
	}
	info, err := os.Stat(root)
	if err != nil || !info.IsDir() {
		writeJSON(w, http.StatusOK, map[string]any{"root": root, "files": []workspaceFileItem{}})
		return
	}
	q := strings.ToLower(strings.TrimSpace(r.URL.Query().Get("q")))
	limit := 40
	if rawLim := strings.TrimSpace(r.URL.Query().Get("limit")); rawLim != "" {
		if n, err := strconv.Atoi(rawLim); err == nil && n > 0 && n <= 100 {
			limit = n
		}
	}

	const maxScanned = 2500
	scanned := 0
	var matches []workspaceFileItem
	_ = filepath.WalkDir(root, func(path string, d fs.DirEntry, walkErr error) error {
		if walkErr != nil {
			return nil
		}
		if d.IsDir() {
			if path != root && isIgnoredDirName(d.Name()) {
				return filepath.SkipDir
			}
			return nil
		}
		scanned++
		if scanned > maxScanned {
			return filepath.SkipAll
		}
		rel, err := filepath.Rel(root, path)
		if err != nil {
			return nil
		}
		relSlash := filepath.ToSlash(rel)
		if q == "" || strings.Contains(strings.ToLower(relSlash), q) {
			matches = append(matches, workspaceFileItem{
				Path: relSlash,
				Name: d.Name(),
			})
		}
		if q == "" && len(matches) >= limit*2 {
			return filepath.SkipAll
		}
		return nil
	})
	sort.Slice(matches, func(i, j int) bool {
		if q != "" {
			li := strings.HasPrefix(strings.ToLower(matches[i].Name), q)
			lj := strings.HasPrefix(strings.ToLower(matches[j].Name), q)
			if li != lj {
				return li
			}
		}
		if len(matches[i].Path) != len(matches[j].Path) {
			return len(matches[i].Path) < len(matches[j].Path)
		}
		return matches[i].Path < matches[j].Path
	})
	if len(matches) > limit {
		matches = matches[:limit]
	}
	if matches == nil {
		matches = []workspaceFileItem{}
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"root":  root,
		"files": matches,
	})
}

func (s *Server) handleWorkspaceGitStatus(w http.ResponseWriter, r *http.Request) {
	root := s.resolveQueryRoot(r.URL.Query().Get("root"))
	if root == "" {
		writeJSON(w, http.StatusOK, map[string]any{"isRepo": false, "branch": "", "dirty": false, "changedCount": 0})
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 2*time.Second)
	defer cancel()
	cmd := exec.CommandContext(ctx, "git", "-C", root, "status", "--porcelain=v1", "-b")
	out, err := cmd.Output()
	if err != nil {
		writeJSON(w, http.StatusOK, map[string]any{"isRepo": false, "branch": "", "dirty": false, "changedCount": 0})
		return
	}
	lines := strings.Split(strings.TrimSpace(string(out)), "\n")
	branch := ""
	changed := 0
	for i, line := range lines {
		if i == 0 && strings.HasPrefix(line, "## ") {
			header := strings.TrimPrefix(line, "## ")
			if idx := strings.Index(header, "..."); idx >= 0 {
				header = header[:idx]
			}
			if idx := strings.Index(header, " "); idx >= 0 {
				header = header[:idx]
			}
			branch = strings.TrimSpace(header)
			continue
		}
		if strings.TrimSpace(line) != "" {
			changed++
		}
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"isRepo":       true,
		"branch":       branch,
		"dirty":        changed > 0,
		"changedCount": changed,
	})
}
