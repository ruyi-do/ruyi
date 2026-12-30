package ehabi

import (
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
	"unicode/utf8"

	"ruyi.local/host/capability"
	"ruyi.local/host/eventstore"
	"ruyi.local/host/workspace"
)

func writePathRulesTestFile(t *testing.T, path, content string) {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, []byte(content), 0o644); err != nil {
		t.Fatal(err)
	}
}

func pathRulesTestEnv(t *testing.T) (root, ruyiHome string) {
	t.Helper()
	root, err := filepath.EvalSymlinks(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	root, err = filepath.Abs(root)
	if err != nil {
		t.Fatal(err)
	}
	ruyiHome = filepath.Join(t.TempDir(), ".ruyi")
	t.Setenv("RUYI_HOME", ruyiHome)
	return root, ruyiHome
}

func newPathRulesServer(t *testing.T, root string) (*Server, *eventstore.Store, string) {
	t.Helper()
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { store.Close() })
	sessionID := "ses_path_rules"
	if _, err := store.OpenSession(sessionID, []string{root}, "real"); err != nil {
		t.Fatal(err)
	}
	srv := NewServer(Options{Store: store, WorkspaceRoots: []string{root}, Mode: ModeReal})
	srv.sessionID = sessionID
	return srv, store, sessionID
}

func pathRulesRead(t *testing.T, srv *Server, sessionID, target, callID string) map[string]any {
	t.Helper()
	digest, _, _, _ := srv.foldedPolicy(sessionID)
	now := time.Now().UnixMilli()
	tok := &capability.Token{
		CapID: "cap_pr_" + callID, SessionID: sessionID, Turn: 1, Step: 1,
		EffectKind: "FsRead", Ops: []string{"read"},
		Resources: []string{target}, Write: false,
		Preset: "build", PolicyDigest: digest, IssuedAt: now - 1000, ExpiresAt: now + 60_000,
	}
	params, _ := json.Marshal(map[string]any{"path": target, "callId": callID, "token": tok})
	resp := srv.handleFsRead(json.RawMessage("0"), params, sessionID)
	if resp == nil || resp.Error != nil {
		t.Fatalf("fs.read rpc failed: %+v", resp)
	}
	res, ok := resp.Result.(map[string]any)
	if !ok {
		t.Fatalf("unexpected fs.read result: %#v", resp.Result)
	}
	return res
}

func TestParseRuleFileFrontmatter(t *testing.T) {
	paths, body, ok := parseRuleFile("---\ndescription: \"ignored\"\npaths:\n  - \"src/**/*.go\"\n  - 'docs/*.md'\n  - tests/**\n---\n  body line 1\nbody line 2\n\n")
	if !ok || body != "body line 1\nbody line 2" {
		t.Fatalf("block frontmatter parse failed: ok=%v body=%q", ok, body)
	}
	if strings.Join(paths, ",") != "src/**/*.go,docs/*.md,tests/**" {
		t.Fatalf("unexpected block paths: %v", paths)
	}

	paths, body, ok = parseRuleFile("---\r\npaths: [\"*.go\", 'docs/**/*.zh.md']\r\n---\r\n\r\nBody\r\n")
	if !ok || body != "Body" || strings.Join(paths, ",") != "*.go,docs/**/*.zh.md" {
		t.Fatalf("inline frontmatter parse failed: ok=%v paths=%v body=%q", ok, paths, body)
	}

	invalid := []string{
		"no frontmatter at all\n",
		"---\npaths:\n  - \"**/*\"\nno closing delimiter\n",
		"---\ntitle: no paths\n---\nbody\n",
		"---\npaths: []\n---\nbody\n",
		"---\npaths:\n  - \"**/*\"\n---\n   \n\n",
		"---\npaths: \"*.go\"\n---\nbody\n",
	}
	for _, raw := range invalid {
		if p, b, valid := parseRuleFile(raw); valid || len(p) != 0 || b != "" {
			t.Fatalf("expected invalid rule ignored for %q, got paths=%v body=%q ok=%v", raw, p, b, valid)
		}
	}
}

func TestMatchPathGlob(t *testing.T) {
	cases := []struct {
		pattern string
		path    string
		want    bool
	}{
		{"*.go", "main.go", true},
		{"*.go", "src/main.go", false},
		{"src/**/*.ts", "src/a/b.ts", true},
		{"src/**/*.ts", "src/x.ts", true},
		{"src/**/*.ts", "src/a/b.js", false},
		{"src/**/*.ts", "other/src/x.ts", false},
		{"**/*.go", "main.go", true},
		{"**/*.go", "a/b/main.go", true},
		{"**/*.go", "a/b/main.js", false},
		{"src/*.ts", "src/x.ts", true},
		{"src/*.ts", "src/a/x.ts", false},
		{"src/*.ts", "src/x.tsx", false},
		{"src/**", "src/x.ts", true},
		{"src/**", "src/a/b.ts", true},
		{"src/**", "srcx/a.ts", false},
		{"src/**", "other/x.ts", false},
		{"a?c.go", "abc.go", true},
		{"a?c.go", "ac.go", false},
		{"a?c.go", "a/c.go", false},
		{"a?c.go", "aéc.go", true},
		{"README.md", "README.md", true},
		{"README.md", "docs/README.md", false},
		{"a/**/b", "a/b", true},
		{"a/**/b", "a/x/y/b", true},
		{"a/**/b", "a/x/y/c", false},
		{"file(1).txt", "file(1).txt", true},
		{"file(1).txt", "file1.txt", false},
		{"a+b.md", "a+b.md", true},
		{"a+b.md", "aab.md", false},
		{"[x].md", "[x].md", true},
		{"[x].md", "x.md", false},
		{"./src/*.go", "src/a.go", true},
		{"src/*.go", "", false},
		{"", "a.go", false},
	}
	for _, tc := range cases {
		if got := matchPathGlob(tc.pattern, tc.path); got != tc.want {
			t.Errorf("matchPathGlob(%q, %q) = %v, want %v", tc.pattern, tc.path, got, tc.want)
		}
	}
}

func TestLoadDirRulesOrderingAndRejects(t *testing.T) {
	dir := t.TempDir()
	writePathRulesTestFile(t, filepath.Join(dir, "b.md"), "---\npaths: [\"**\"]\n---\nBody B\n")
	writePathRulesTestFile(t, filepath.Join(dir, "a.md"), "---\npaths:\n  - \"**/*.go\"\n---\nBody A\n")
	writePathRulesTestFile(t, filepath.Join(dir, "c.md"), "no frontmatter\n")
	writePathRulesTestFile(t, filepath.Join(dir, "d.md"), "---\npaths: [\"**\"]\n---\n   \n")
	writePathRulesTestFile(t, filepath.Join(dir, "e.md"), "---\ntitle: missing paths\n---\nBody E\n")
	writePathRulesTestFile(t, filepath.Join(dir, "notes.txt"), "---\npaths: [\"**\"]\n---\nnot markdown\n")
	if err := os.MkdirAll(filepath.Join(dir, "folder.md"), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink(filepath.Join(dir, "a.md"), filepath.Join(dir, "s.md")); err != nil {
		t.Fatal(err)
	}
	rules := loadDirRules(dir, "user:")
	if len(rules) != 2 {
		t.Fatalf("expected 2 valid rules, got %+v", rules)
	}
	if rules[0].label != "user:a.md" || rules[0].body != "Body A" || rules[1].label != "user:b.md" || rules[1].body != "Body B" {
		t.Fatalf("unexpected rule order or content: %+v", rules)
	}
	linkDir := filepath.Join(t.TempDir(), "linked-rules")
	if err := os.Symlink(dir, linkDir); err != nil {
		t.Fatal(err)
	}
	if got := loadDirRules(linkDir, "user:"); len(got) != 0 {
		t.Fatalf("expected symlinked rules directory rejected, got %+v", got)
	}
}

func TestMatchingPathRulesPrecedence(t *testing.T) {
	root, home := pathRulesTestEnv(t)
	userDir := filepath.Join(home, "rules")
	writePathRulesTestFile(t, filepath.Join(userDir, "zz.md"), "---\npaths: [\"src/**\"]\n---\nuser zz\n")
	writePathRulesTestFile(t, filepath.Join(userDir, "aa.md"), "---\npaths:\n  - \"**/*.go\"\n---\nuser aa\n")
	writePathRulesTestFile(t, filepath.Join(userDir, "nomatch.md"), "---\npaths: [\"docs/**\"]\n---\nuser docs\n")
	wsDir := filepath.Join(root, ".ruyi", "rules")
	writePathRulesTestFile(t, filepath.Join(wsDir, "mm.md"), "---\npaths: [\"src/**\"]\n---\nws mm\n")
	writePathRulesTestFile(t, filepath.Join(wsDir, "00.md"), "---\npaths:\n  - \"**/*.go\"\n---\nws 00\n")

	rules := matchingPathRules("src/a.go", root)
	if len(rules) != 4 {
		t.Fatalf("expected 4 matching rules, got %+v", rules)
	}
	got := []string{rules[0].label, rules[1].label, rules[2].label, rules[3].label}
	want := []string{"user:aa.md", "user:zz.md", "workspace:.ruyi/rules/00.md", "workspace:.ruyi/rules/mm.md"}
	if strings.Join(got, ",") != strings.Join(want, ",") {
		t.Fatalf("unexpected rule order: got %v want %v", got, want)
	}
	if docs := matchingPathRules("docs/x.md", root); len(docs) != 1 || docs[0].label != "user:nomatch.md" {
		t.Fatalf("unexpected docs rules: %+v", docs)
	}
	if none := matchingPathRules("README.md", root); len(none) != 0 {
		t.Fatalf("expected no matching rules, got %+v", none)
	}
}

func TestFormatPathRulesFooter(t *testing.T) {
	rules := []pathRule{
		{label: "user:01.md", body: "first body"},
		{label: "workspace:.ruyi/rules/02.md", body: "second body"},
	}
	want := "\n\n<path_rules path=\"src/a.go\">\nuser:01.md\nfirst body\nworkspace:.ruyi/rules/02.md\nsecond body\n</path_rules>"
	if got := formatPathRulesFooter("src/a.go", rules); got != want {
		t.Fatalf("unexpected footer:\ngot  %q\nwant %q", got, want)
	}
	if got := formatPathRulesFooter("src/a.go", nil); got != "" {
		t.Fatalf("expected empty footer with no rules, got %q", got)
	}

	big := []pathRule{{label: "user:big.md", body: strings.Repeat("规则", 10000)}}
	footer := formatPathRulesFooter("src/a.go", big)
	if len(footer) > MaxPathRulesBytes {
		t.Fatalf("footer exceeds cap: %d > %d", len(footer), MaxPathRulesBytes)
	}
	if !utf8.ValidString(footer) {
		t.Fatal("truncated footer is not valid UTF-8")
	}
	if !strings.Contains(footer, pathRulesTruncatedMarker) {
		t.Fatalf("expected truncation marker in %q", footer)
	}
	if !strings.HasPrefix(footer, "\n\n<path_rules path=\"src/a.go\">\nuser:big.md\n") || !strings.HasSuffix(footer, "\n</path_rules>") {
		t.Fatalf("unexpected truncated footer shape: prefix=%q suffix=%q", footer[:60], footer[len(footer)-30:])
	}
}

func TestPathRulesFooterForFileBoundaries(t *testing.T) {
	root, _ := pathRulesTestEnv(t)
	writePathRulesTestFile(t, filepath.Join(root, ".ruyi", "rules", "all.md"), "---\npaths: [\"**\"]\n---\nall files\n")
	outside := filepath.Join(t.TempDir(), "outside.txt")
	writePathRulesTestFile(t, outside, "outside\n")
	if got := pathRulesFooterForFile(outside, []string{root}); got != "" {
		t.Fatalf("expected no footer outside workspace, got %q", got)
	}
	sensitive := filepath.Join(root, ".git", "config")
	if got := pathRulesFooterForFile(sensitive, []string{root}); got != "" {
		t.Fatalf("expected no footer for sensitive dir, got %q", got)
	}
	inside := filepath.Join(root, "src", "a.go")
	writePathRulesTestFile(t, inside, "package src\n")
	if got := pathRulesFooterForFile(inside, []string{root}); !strings.Contains(got, "all files") || !strings.Contains(got, "path=\"src/a.go\"") {
		t.Fatalf("expected footer for workspace file, got %q", got)
	}
}

func TestPathRulesFsReadAppendsMatchingRules(t *testing.T) {
	root, home := pathRulesTestEnv(t)
	writePathRulesTestFile(t, filepath.Join(home, "rules", "01-user.md"), "---\npaths:\n  - \"**/*.go\"\n---\nUser rule: check go fmt.\n")
	writePathRulesTestFile(t, filepath.Join(root, ".ruyi", "rules", "02-ws.md"), "---\npaths: [\"src/**/*.go\"]\n---\nWorkspace rule: tests live in src.\n")
	writePathRulesTestFile(t, filepath.Join(root, ".ruyi", "rules", "03-bad.md"), "no frontmatter MUST NOT APPEAR\n")
	writePathRulesTestFile(t, filepath.Join(root, ".ruyi", "rules", "04-docs.md"), "---\npaths: [\"docs/**\"]\n---\nDocs rule.\n")
	originalGo := "package src\n\nfunc A() {}\n"
	writePathRulesTestFile(t, filepath.Join(root, "src", "a.go"), originalGo)
	originalTxt := "plain text\n"
	writePathRulesTestFile(t, filepath.Join(root, "src", "b.txt"), originalTxt)
	originalDocs := "package docs\n"
	writePathRulesTestFile(t, filepath.Join(root, "docs", "guide.go"), originalDocs)

	srv, store, sessionID := newPathRulesServer(t, root)

	res := pathRulesRead(t, srv, sessionID, filepath.Join(root, "src", "a.go"), "c_read_a")
	if res["ok"] != true {
		t.Fatalf("read failed: %+v", res)
	}
	content, _ := res["content"].(string)
	if !strings.HasPrefix(content, originalGo) {
		t.Fatalf("content must start with original file: %q", content)
	}
	if !strings.Contains(content, "<path_rules path=\"src/a.go\">") {
		t.Fatalf("missing path_rules opening tag: %q", content)
	}
	if !strings.Contains(content, "user:01-user.md\nUser rule: check go fmt.") {
		t.Fatalf("missing user rule body: %q", content)
	}
	if !strings.Contains(content, "workspace:.ruyi/rules/02-ws.md\nWorkspace rule: tests live in src.") {
		t.Fatalf("missing workspace rule body: %q", content)
	}
	if strings.Index(content, "user:01-user.md") > strings.Index(content, "workspace:.ruyi/rules/02-ws.md") {
		t.Fatalf("expected user rule before workspace rule: %q", content)
	}
	if strings.Contains(content, "03-bad") || strings.Contains(content, "MUST NOT APPEAR") || strings.Contains(content, "Docs rule.") {
		t.Fatalf("non-matching or invalid rule leaked: %q", content)
	}
	if !strings.HasSuffix(content, "\n</path_rules>") {
		t.Fatalf("missing closing path_rules tag: %q", content)
	}
	if res["contentHash"] != workspace.SHA256Text(originalGo) || res["size"] != len(originalGo) {
		t.Fatalf("size/contentHash must reflect original file: size=%v hash=%v", res["size"], res["contentHash"])
	}

	events, err := store.ReadAfter(sessionID, -1)
	if err != nil {
		t.Fatal(err)
	}
	var observed bool
	for _, ev := range events {
		if ev.Type != "fs/observed" {
			continue
		}
		var data map[string]any
		if err := json.Unmarshal(ev.Data, &data); err != nil {
			t.Fatal(err)
		}
		if data["path"] == filepath.Join(root, "src", "a.go") {
			observed = true
			if data["contentHash"] != workspace.SHA256Text(originalGo) {
				t.Fatalf("fs/observed contentHash must be original file hash, got %v", data["contentHash"])
			}
		}
	}
	if !observed {
		t.Fatal("expected fs/observed event for model read")
	}

	plain := pathRulesRead(t, srv, sessionID, filepath.Join(root, "src", "b.txt"), "c_read_b")
	if plain["ok"] != true || plain["content"] != originalTxt || strings.Contains(plain["content"].(string), "<path_rules") {
		t.Fatalf("non-matching file read must be unchanged: %+v", plain)
	}
	if plain["contentHash"] != workspace.SHA256Text(originalTxt) {
		t.Fatalf("unexpected contentHash for non-matching read: %v", plain["contentHash"])
	}

	docs := pathRulesRead(t, srv, sessionID, filepath.Join(root, "docs", "guide.go"), "c_read_docs")
	docsContent, _ := docs["content"].(string)
	if docs["ok"] != true || !strings.HasPrefix(docsContent, originalDocs) {
		t.Fatalf("docs read failed: %+v", docs)
	}
	if !strings.Contains(docsContent, "user:01-user.md") || strings.Contains(docsContent, "workspace:.ruyi/rules/02-ws.md") {
		t.Fatalf("expected only user rule for docs/guide.go: %q", docsContent)
	}
	if !strings.Contains(docsContent, "<path_rules path=\"docs/guide.go\">") {
		t.Fatalf("expected workspace-relative path in footer: %q", docsContent)
	}
}

func TestPathRulesFsReadFooterCapAndNoRules(t *testing.T) {
	root, home := pathRulesTestEnv(t)
	writePathRulesTestFile(t, filepath.Join(home, "rules", "big.md"), "---\npaths: [\"**/*.go\"]\n---\n"+strings.Repeat("规则", 10000)+"\n")
	original := "package src\n"
	writePathRulesTestFile(t, filepath.Join(root, "src", "a.go"), original)
	srv, _, sessionID := newPathRulesServer(t, root)
	res := pathRulesRead(t, srv, sessionID, filepath.Join(root, "src", "a.go"), "c_big")
	if res["ok"] != true {
		t.Fatalf("read failed: %+v", res)
	}
	content := res["content"].(string)
	if !strings.HasPrefix(content, original) {
		t.Fatalf("content must start with original file")
	}
	footerLen := len(content) - len(original)
	if footerLen <= 0 || footerLen > MaxPathRulesBytes {
		t.Fatalf("footer length %d outside (0, %d]", footerLen, MaxPathRulesBytes)
	}
	if !utf8.ValidString(content) {
		t.Fatal("content with truncated footer is not valid UTF-8")
	}
	if !strings.Contains(content, pathRulesTruncatedMarker) || !strings.HasSuffix(content, "\n</path_rules>") {
		t.Fatalf("expected truncated footer with closing tag, got tail %q", content[len(content)-80:])
	}
	if res["contentHash"] != workspace.SHA256Text(original) || res["size"] != len(original) {
		t.Fatalf("size/contentHash must reflect original file: %+v", res)
	}

	// No rule files at all: read must be byte-identical and carry no footer.
	noneRoot, err := filepath.EvalSymlinks(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	t.Setenv("RUYI_HOME", filepath.Join(t.TempDir(), "empty-home"))
	writePathRulesTestFile(t, filepath.Join(noneRoot, "src", "a.go"), original)
	srv2, _, sessionID2 := newPathRulesServer(t, noneRoot)
	plain := pathRulesRead(t, srv2, sessionID2, filepath.Join(noneRoot, "src", "a.go"), "c_none")
	if plain["ok"] != true || plain["content"] != original || strings.Contains(plain["content"].(string), "path_rules") {
		t.Fatalf("read without rules must be unchanged: %+v", plain)
	}
	if plain["contentHash"] != workspace.SHA256Text(original) || plain["size"] != len(original) {
		t.Fatalf("unexpected size/contentHash without rules: %+v", plain)
	}
}
