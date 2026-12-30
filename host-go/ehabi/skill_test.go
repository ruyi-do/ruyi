package ehabi

import (
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
	"unicode/utf8"

	"ruyi.local/host/capability"
)

const skillDemoBody = "# Demo body\n\nFollow steps."

func writeEhabiSkill(t *testing.T, root, relDir, raw string) {
	t.Helper()
	dir := filepath.Join(root, relDir)
	if err := os.MkdirAll(dir, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "SKILL.md"), []byte(raw), 0o600); err != nil {
		t.Fatal(err)
	}
}

func newSkillTestServer(t *testing.T, mode string, fixtures *FixtureStore) (*Server, context.Context, string, string) {
	t.Helper()
	dir := t.TempDir()
	root, err := filepath.EvalSymlinks(dir)
	if err != nil {
		t.Fatal(err)
	}
	writeEhabiSkill(t, root, filepath.Join(".agents", "skills", "demo"),
		"---\nname: demo\ndescription: Demo skill\n---\n\n"+skillDemoBody+"\n")
	writeEhabiSkill(t, root, filepath.Join(".agents", "skills", "hidden"),
		"---\nname: hidden\ndescription: Hidden skill\ndisabled: true\n---\n\nTOP_SECRET_BODY\n")
	srv := NewServer(Options{WorkspaceRoots: []string{root}, Mode: mode, Fixtures: fixtures})
	ctx := context.Background()
	initRaw, _ := json.Marshal(map[string]any{
		"jsonrpc": "2.0", "id": 1, "method": "ehabi.initialize",
		"params": map[string]any{"protocolVersion": "1", "sessionId": "ses_skill"},
	})
	resp := srv.Handle(ctx, initRaw)
	if resp == nil || resp.Error != nil {
		t.Fatalf("initialize failed: %+v", resp)
	}
	result, ok := resp.Result.(map[string]any)
	if !ok {
		t.Fatalf("unexpected initialize result: %+v", resp.Result)
	}
	digest, _ := result["policyDigest"].(string)
	if digest == "" {
		t.Fatalf("initialize returned empty digest: %+v", result)
	}
	return srv, ctx, root, digest
}

func newSkillToken(sessionID, digest, capID, name string) *capability.Token {
	now := time.Now().UnixMilli()
	return &capability.Token{
		CapID: capID, SessionID: sessionID, Turn: 1, Step: 1,
		EffectKind: "FsRead", Ops: []string{"skill"}, Resources: []string{"skill:" + name},
		Write: false, Preset: "build", PolicyDigest: digest, IssuedAt: now, ExpiresAt: now + 60000,
	}
}

func skillRequestJSON(t *testing.T, id int, name string, tok *capability.Token) []byte {
	t.Helper()
	params := map[string]any{"op": "skill", "name": name, "callId": "call_skill"}
	if tok != nil {
		params["token"] = tok
	}
	raw, err := json.Marshal(map[string]any{
		"jsonrpc": "2.0", "id": id, "method": "fs.read", "params": params,
	})
	if err != nil {
		t.Fatalf("marshal: %v", err)
	}
	return raw
}

func callSkill(t *testing.T, srv *Server, ctx context.Context, raw []byte) map[string]any {
	t.Helper()
	resp := srv.Handle(ctx, raw)
	if resp == nil || resp.Error != nil {
		t.Fatalf("unexpected rpc error: %+v", resp)
	}
	m, ok := resp.Result.(map[string]any)
	if !ok {
		t.Fatalf("unexpected result: %+v", resp.Result)
	}
	return m
}

func errorMessage(m map[string]any) string {
	if em, ok := m["error"].(map[string]string); ok {
		return em["message"]
	}
	if em, ok := m["error"].(map[string]any); ok {
		msg, _ := em["message"].(string)
		return msg
	}
	return ""
}

func TestEhabiFsSkillReturnsEnabledBody(t *testing.T) {
	isolateSkillEnv(t)
	srv, ctx, _, digest := newSkillTestServer(t, ModeReal, NewFixtureStore())
	tok := newSkillToken("ses_skill", digest, "cap_skill_ok", "demo")
	res := callSkill(t, srv, ctx, skillRequestJSON(t, 2, "demo", tok))
	if res["ok"] != true {
		t.Fatalf("skill op failed: %+v", res)
	}
	if res["name"] != "demo" || res["content"] != skillDemoBody {
		t.Fatalf("unexpected skill result: %+v", res)
	}
	if v, ok := res["truncated"]; !ok || v != false {
		t.Fatalf("truncated must be present and false: %+v", res)
	}
	content, _ := res["content"].(string)
	if strings.Contains(content, "description:") || strings.Contains(content, "---") {
		t.Fatalf("content leaked frontmatter: %q", content)
	}
	// Capability token is single-use.
	again := callSkill(t, srv, ctx, skillRequestJSON(t, 3, "demo", tok))
	if again["ok"] != false || errCode(again) != "CAPABILITY_DENIED" {
		t.Fatalf("replayed token must be denied: %+v", again)
	}
}

func TestEhabiFsSkillErrorsDoNotLeakDisabledBody(t *testing.T) {
	isolateSkillEnv(t)
	srv, ctx, _, digest := newSkillTestServer(t, ModeReal, NewFixtureStore())
	cases := []struct {
		name     string
		wantCode string
		tok      *capability.Token
	}{
		{"hidden", "SKILL_DISABLED", newSkillToken("ses_skill", digest, "cap_skill_disabled", "hidden")},
		{"ghost", "SKILL_NOT_FOUND", newSkillToken("ses_skill", digest, "cap_skill_missing", "ghost")},
		{"demo", "CAPABILITY_DENIED", newSkillToken("ses_skill", digest, "cap_skill_mismatch", "other")},
	}
	for i, tc := range cases {
		res := callSkill(t, srv, ctx, skillRequestJSON(t, 10+i, tc.name, tc.tok))
		if res["ok"] != false || errCode(res) != tc.wantCode {
			t.Fatalf("%s: got %+v, want %s", tc.name, res, tc.wantCode)
		}
		if _, hasContent := res["content"]; hasContent {
			t.Fatalf("%s leaked content: %+v", tc.name, res)
		}
		if strings.Contains(errorMessage(res), "TOP_SECRET_BODY") {
			t.Fatalf("%s leaked disabled body in error: %+v", tc.name, res)
		}
	}
	wrongOp := newSkillToken("ses_skill", digest, "cap_skill_wrongop", "demo")
	wrongOp.Ops = []string{"read"}
	raws := [][]byte{
		skillRequestJSON(t, 20, "demo", wrongOp),
		skillRequestJSON(t, 21, "demo", nil),
		mustJSON(t, map[string]any{"jsonrpc": "2.0", "id": 22, "method": "fs.read", "params": map[string]any{"op": "skill", "token": newSkillToken("ses_skill", digest, "cap_skill_noname", "demo")}}),
		mustJSON(t, map[string]any{"jsonrpc": "2.0", "id": 23, "method": "fs.read", "params": map[string]any{"op": "skill", "name": "", "token": newSkillToken("ses_skill", digest, "cap_skill_empty", "demo")}}),
	}
	for i, raw := range raws {
		res := callSkill(t, srv, ctx, raw)
		want := "CAPABILITY_DENIED"
		if i >= 2 {
			want = "INVALID_ARGS"
		}
		if res["ok"] != false || errCode(res) != want {
			t.Fatalf("case %d code = %q want %s: %+v", i, errCode(res), want, res)
		}
	}
}

func TestEhabiFsSkillTruncatesBodyAt64KiBBoundary(t *testing.T) {
	isolateSkillEnv(t)
	srv, ctx, root, digest := newSkillTestServer(t, ModeReal, NewFixtureStore())
	bigPrefix := strings.Repeat("a", MaxSkillBodyBytes-1)
	bigBody := bigPrefix + "é" + strings.Repeat("b", 16)
	writeEhabiSkill(t, root, filepath.Join(".agents", "skills", "big"),
		"---\nname: big\ndescription: Big skill\n---\n\n"+bigBody+"\n")
	res := callSkill(t, srv, ctx, skillRequestJSON(t, 2, "big", newSkillToken("ses_skill", digest, "cap_skill_big", "big")))
	if res["ok"] != true || res["truncated"] != true {
		t.Fatalf("expected truncated skill: %+v", res)
	}
	content, _ := res["content"].(string)
	if content != bigPrefix {
		t.Fatalf("truncated content length=%d matches prefix=%v", len(content), content == bigPrefix)
	}
	if !utf8.ValidString(content) {
		t.Fatal("truncated content must be valid UTF-8")
	}
	exactBody := strings.Repeat("c", MaxSkillBodyBytes)
	writeEhabiSkill(t, root, filepath.Join(".agents", "skills", "exact"),
		"---\nname: exact\ndescription: Exact skill\n---\n\n"+exactBody+"\n")
	exact := callSkill(t, srv, ctx, skillRequestJSON(t, 3, "exact", newSkillToken("ses_skill", digest, "cap_skill_exact", "exact")))
	if exact["ok"] != true || exact["truncated"] != false || exact["content"] != exactBody {
		t.Fatalf("exact-cap body unexpected: ok=%v truncated=%v len=%d", exact["ok"], exact["truncated"], len(exact["content"].(string)))
	}
}

func TestEhabiFsSkillDryRunAndReplay(t *testing.T) {
	isolateSkillEnv(t)
	fixtures := NewFixtureStore()
	dry, dryCtx, _, dryDigest := newSkillTestServer(t, ModeDryRun, fixtures)
	req := skillRequestJSON(t, 2, "demo", newSkillToken("ses_skill", dryDigest, "cap_skill_dry", "demo"))
	res := callSkill(t, dry, dryCtx, req)
	if res["ok"] != true || res["content"] != skillDemoBody || res["truncated"] != false {
		t.Fatalf("dry-run skill result unexpected: %+v", res)
	}
	rep, repCtx, repRoot, _ := newSkillTestServer(t, ModeReplay, fixtures)
	if err := os.RemoveAll(filepath.Join(repRoot, ".agents", "skills", "demo")); err != nil {
		t.Fatal(err)
	}
	replayed := callSkill(t, rep, repCtx, req)
	if replayed["ok"] != true || replayed["content"] != skillDemoBody {
		t.Fatalf("replayed skill result unexpected: %+v", replayed)
	}
	missing := callSkill(t, rep, repCtx, skillRequestJSON(t, 3, "other", newSkillToken("ses_skill", dryDigest, "cap_skill_rep_miss", "other")))
	if missing["ok"] != false || errCode(missing) != "REPLAY_MISMATCH" {
		t.Fatalf("expected REPLAY_MISMATCH, got %+v", missing)
	}
}
