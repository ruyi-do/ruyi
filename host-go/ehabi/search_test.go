package ehabi

import (
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"ruyi.local/host/capability"
)

func searchTestServer(t *testing.T) (*Server, context.Context, string, string) {
	t.Helper()
	dir := t.TempDir()
	root, _ := filepath.EvalSymlinks(dir)
	if err := os.MkdirAll(filepath.Join(root, "src"), 0o755); err != nil {
		t.Fatal(err)
	}
	_ = os.WriteFile(filepath.Join(root, "src", "a.go"), []byte("package src\nneedle here\n"), 0o644)
	_ = os.WriteFile(filepath.Join(root, "top.txt"), []byte("needle top\n"), 0o644)
	_ = os.WriteFile(filepath.Join(root, ".gitignore"), []byte("skip/\n"), 0o644)
	_ = os.MkdirAll(filepath.Join(root, "skip"), 0o755)
	_ = os.WriteFile(filepath.Join(root, "skip", "s.txt"), []byte("needle skipped\n"), 0o644)
	_ = os.MkdirAll(filepath.Join(root, ".git"), 0o755)
	_ = os.WriteFile(filepath.Join(root, ".git", "config"), []byte("secret\n"), 0o644)
	srv := NewServer(Options{WorkspaceRoots: []string{root}})
	ctx := context.Background()
	initResp := srv.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":1,"method":"ehabi.initialize","params":{"protocolVersion":"1","sessionId":"ses_search"}}`))
	digest := initResp.Result.(map[string]any)["policyDigest"].(string)
	return srv, ctx, root, digest
}

func searchToken(digest, resource, capID string) json.RawMessage {
	now := time.Now().UnixMilli()
	tok, _ := json.Marshal(&capability.Token{
		CapID: capID, SessionID: "ses_search", Turn: 1, Step: 1,
		EffectKind: "FsRead", Ops: []string{"read"}, Resources: []string{resource},
		Write: false, Preset: "build", PolicyDigest: digest, IssuedAt: now, ExpiresAt: now + 60000,
	})
	return tok
}

func callFsRead(t *testing.T, srv *Server, ctx context.Context, id int, params map[string]any) map[string]any {
	t.Helper()
	body, _ := json.Marshal(map[string]any{"jsonrpc": "2.0", "id": id, "method": "fs.read", "params": params})
	resp := srv.Handle(ctx, body)
	if resp.Error != nil {
		t.Fatalf("unexpected rpc error: %+v", resp.Error)
	}
	return resp.Result.(map[string]any)
}

func errCode(v map[string]any) string {
	if em, ok := v["error"].(map[string]string); ok {
		return em["code"]
	}
	if em, ok := v["error"].(map[string]any); ok {
		return em["code"].(string)
	}
	return ""
}

func TestEhabiFsSearchListDirGlobGrep(t *testing.T) {
	srv, ctx, root, digest := searchTestServer(t)

	list := callFsRead(t, srv, ctx, 2, map[string]any{"op": "list_dir", "path": "src", "token": searchToken(digest, filepath.Join(root, "src"), "cap_list")})
	if list["ok"] != true || !strings.Contains(list["content"].(string), "a.go") {
		t.Fatalf("list_dir failed: %+v", list)
	}

	g, _ := json.Marshal(map[string]any{"jsonrpc": "2.0", "id": 3, "method": "fs.read", "params": map[string]any{"op": "glob", "pattern": "**/*.go", "token": searchToken(digest, root, "cap_glob")}})
	gr := srv.Handle(ctx, g).Result.(map[string]any)
	if gr["ok"] != true || !strings.Contains(gr["content"].(string), "src/a.go") || strings.Contains(gr["content"].(string), "skip/") {
		t.Fatalf("glob failed: %+v", gr)
	}

	gre := callFsRead(t, srv, ctx, 4, map[string]any{"op": "grep", "pattern": "needle", "token": searchToken(digest, root, "cap_grep")})
	if gre["ok"] != true || !strings.Contains(gre["content"].(string), "src/a.go:2: needle here") {
		t.Fatalf("grep failed: %+v", gre)
	}
	if strings.Contains(gre["content"].(string), "skipped") {
		t.Fatalf("grep leaked gitignored file: %+v", gre)
	}
}

func TestEhabiFsSearchConfinesPathsAndConsumesTokens(t *testing.T) {
	srv, ctx, root, digest := searchTestServer(t)

	denied := callFsRead(t, srv, ctx, 2, map[string]any{"op": "list_dir", "path": "../", "token": searchToken(digest, root, "cap_deny")})
	if denied["ok"] != false || errCode(denied) != "PATH_DENIED" {
		t.Fatalf("expected traversal denied: %+v", denied)
	}
	git := callFsRead(t, srv, ctx, 3, map[string]any{"op": "list_dir", "path": ".git", "token": searchToken(digest, filepath.Join(root, ".git"), "cap_git")})
	if git["ok"] != false {
		t.Fatalf("expected .git denied: %+v", git)
	}
	noTok := callFsRead(t, srv, ctx, 4, map[string]any{"op": "list_dir", "path": "src"})
	if noTok["ok"] != false {
		t.Fatalf("expected missing token denied: %+v", noTok)
	}
	okTok := searchToken(digest, filepath.Join(root, "src"), "cap_reuse")
	first := callFsRead(t, srv, ctx, 5, map[string]any{"op": "list_dir", "path": "src", "token": okTok})
	second := callFsRead(t, srv, ctx, 6, map[string]any{"op": "list_dir", "path": "src", "token": okTok})
	if first["ok"] != true || second["ok"] != false {
		t.Fatalf("expected single-use token: first=%+v second=%+v", first, second)
	}
	bad := callFsRead(t, srv, ctx, 7, map[string]any{"op": "grep", "pattern": "[", "token": searchToken(digest, root, "cap_bad")})
	if bad["ok"] != false || errCode(bad) != "INVALID_PATTERN" {
		t.Fatalf("expected INVALID_PATTERN: %+v", bad)
	}
	unknown := callFsRead(t, srv, ctx, 8, map[string]any{"op": "bogus", "token": searchToken(digest, root, "cap_bogus")})
	if unknown["ok"] != false {
		t.Fatalf("expected unknown op rejected: %+v", unknown)
	}
}
