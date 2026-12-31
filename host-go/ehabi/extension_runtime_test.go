package ehabi

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestExtensionSkillLoadsThroughSkillToolAndSystemContext(t *testing.T) {
	isolateSkillEnv(t)
	ruyiHome := os.Getenv("RUYI_HOME")
	extDir := filepath.Join(ruyiHome, "extensions")
	writeEhabiSkill(t, extDir, "ext-demo-dir", "---\nname: ext-demo-skill\ndescription: Extension skill description\n---\n\n# Ext body\n\nUse it.")
	writeExtensionManifest(t, extDir, "ext-demo", `{"id":"ext-demo","name":"Ext Demo","kind":"skill","enabled":true,"skillPath":"ext-demo-dir"}`)

	srv, ctx, root, digest := newSkillTestServer(t, ModeReal, NewFixtureStore())
	systemCtx := BuildSystemContext(root)
	if !strings.Contains(systemCtx, "ext-demo-skill: Extension skill description") {
		t.Fatalf("system context missing extension skill index:\n%s", systemCtx)
	}
	tok := newSkillToken("ses_skill", digest, "cap_ext_skill", "ext-demo-skill")
	res := callSkill(t, srv, ctx, skillRequestJSON(t, 20, "ext-demo-skill", tok))
	if res["ok"] != true {
		t.Fatalf("skill tool failed to load extension skill: %+v", res)
	}
	if res["name"] != "ext-demo-skill" || !strings.Contains(res["content"].(string), "# Ext body") {
		t.Fatalf("unexpected extension skill result: %+v", res)
	}
}
