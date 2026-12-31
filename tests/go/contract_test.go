package tests

import (
	"fmt"
	"math"
	"regexp"
	"strings"
	"testing"

	"ruyi.local/host/ehabi"
	"ruyi.local/host/eventstore"
	"ruyi.local/tests/spec"
)

func TestContractsCatalogs(t *testing.T) {
	root := repoRoot(t)

	var catalog struct {
		Version           string   `json:"version"`
		EventTypes        []string `json:"eventTypes"`
		SurfaceEventTypes []string `json:"surfaceEventTypes"`
	}
	readJSONFile(t, root+"/protocol/events/catalog.json", &catalog)
	if catalog.Version != "0" || len(catalog.EventTypes) < 30 {
		t.Fatalf("unexpected event catalog: %+v", catalog)
	}
	types := map[string]bool{}
	for _, typ := range catalog.EventTypes {
		if types[typ] {
			t.Fatalf("duplicate event type %q", typ)
		}
		types[typ] = true
	}
	surface := map[string]bool{}
	for _, typ := range catalog.SurfaceEventTypes {
		if !types[typ] {
			t.Fatalf("surface type %q not in event catalog", typ)
		}
		surface[typ] = true
	}
	if !surface["user/message"] || !surface["compaction/summary"] || surface["tool/call"] {
		t.Fatal("surface event catalog mismatch")
	}
	if !types["control/applied"] {
		t.Fatal("control/applied missing from event catalog")
	}
	if !types["todo/updated"] {
		t.Fatal("todo/updated missing from event catalog")
	}
	if surface["todo/updated"] {
		t.Fatal("todo/updated must be a non-surface event")
	}
	if !types["goal/updated"] {
		t.Fatal("goal/updated missing from event catalog")
	}
	if surface["goal/updated"] {
		t.Fatal("goal/updated must be a non-surface event")
	}
	if !types["plan/updated"] {
		t.Fatal("plan/updated missing from event catalog")
	}
	if surface["plan/updated"] {
		t.Fatal("plan/updated must be a non-surface event")
	}
	for _, typ := range []string{
		"subagent/started",
		"subagent/step",
		"subagent/tool-call",
		"subagent/tool-result",
		"subagent/completed",
	} {
		if !types[typ] {
			t.Fatalf("%s missing from event catalog", typ)
		}
		if surface[typ] {
			t.Fatalf("%s must be a non-surface audit event", typ)
		}
	}

	validate := func(eventType string, hasSurfaceOp bool, replaceStart, replaceEnd int, hasReplace bool) error {
		if !types[eventType] {
			return fmt.Errorf("unknown event type: %s", eventType)
		}
		if surface[eventType] && !hasSurfaceOp {
			return fmt.Errorf("surface event %s requires surfaceOp", eventType)
		}
		if !surface[eventType] && hasSurfaceOp {
			return fmt.Errorf("non-surface event %s must not carry surface metadata", eventType)
		}
		if hasReplace && (replaceStart < 0 || replaceEnd < replaceStart) {
			return fmt.Errorf("invalid replace range [%d, %d]", replaceStart, replaceEnd)
		}
		return nil
	}
	if err := validate("turn/start", false, 0, 0, false); err != nil {
		t.Fatalf("valid turn/start rejected: %v", err)
	}
	if err := validate("turn/start", true, 0, 0, false); err == nil {
		t.Fatal("non-surface with surfaceOp must fail")
	}
	if err := validate("user/message", false, 0, 0, false); err == nil {
		t.Fatal("surface without surfaceOp must fail")
	}
	if err := validate("user/message", true, 0, 0, false); err != nil {
		t.Fatalf("valid user/message rejected: %v", err)
	}
	if err := validate("compaction/summary", true, 5, 2, true); err == nil {
		t.Fatal("invalid replace range must fail")
	}
	if err := validate("not/an-event", false, 0, 0, false); err == nil {
		t.Fatal("unknown event type must fail")
	}

	var effects struct {
		Version    string   `json:"version"`
		Capability []string `json:"capability"`
		Meta       []string `json:"meta"`
	}
	readJSONFile(t, root+"/protocol/rules/effects.json", &effects)
	if effects.Version != "0" {
		t.Fatalf("effects version = %q", effects.Version)
	}
	wantCap := []string{"LLMCall", "FsRead", "FsWrite", "ShellExec", "NetFetch", "LspQuery", "Snapshot"}
	wantMeta := []string{"AskPermission", "AskUser", "Blob", "ClockNow", "Random"}
	if fmt.Sprint(effects.Capability) != fmt.Sprint(wantCap) || fmt.Sprint(effects.Meta) != fmt.Sprint(wantMeta) {
		t.Fatalf("effect vocabulary mismatch: %+v", effects)
	}
	all := append(append([]string{}, effects.Capability...), effects.Meta...)
	if len(all) != len(uniqueStrings(all)) {
		t.Fatal("effect vocabulary must be unique")
	}

	var precedence struct {
		Version string `json:"version"`
		Cases   []struct {
			Name     string `json:"name"`
			Expected string `json:"expected"`
			Requests []any  `json:"requests"`
			Rules    []struct {
				Effect string `json:"effect"`
			} `json:"rules"`
		} `json:"cases"`
	}
	readJSONFile(t, root+"/protocol/rules/precedence-vectors.json", &precedence)
	if precedence.Version != "0" || len(precedence.Cases) < 8 {
		t.Fatalf("precedence vectors metadata invalid")
	}
	names := map[string]bool{}
	for _, c := range precedence.Cases {
		if names[c.Name] {
			t.Fatalf("duplicate precedence vector %q", c.Name)
		}
		names[c.Name] = true
		if len(c.Requests) == 0 || !validEffect(c.Expected) {
			t.Fatalf("malformed precedence vector %q", c.Name)
		}
		for _, rule := range c.Rules {
			if !validEffect(rule.Effect) {
				t.Fatalf("malformed rule effect in %q", c.Name)
			}
		}
	}

	var profile map[string]any
	readJSONFile(t, root+"/protocol/deepseek/profile.json", &profile)
	version, ok := profile["profileVersion"].(string)
	if !ok || !regexp.MustCompile(`^\d+-verified$`).MatchString(version) {
		t.Fatalf("invalid deepseek profileVersion: %v", profile["profileVersion"])
	}
	for _, key := range []string{"baseUrl", "models", "stream", "usage", "errors", "notes"} {
		if _, ok := profile[key]; !ok {
			t.Fatalf("deepseek profile missing %s", key)
		}
	}

	var methods struct {
		ProtocolVersion string         `json:"protocolVersion"`
		MaxFrameBytes   int            `json:"maxFrameBytes"`
		DomainErrors    []string       `json:"domainErrors"`
		Methods         map[string]any `json:"methods"`
		Notifications   map[string]any `json:"notifications"`
	}
	readJSONFile(t, root+"/protocol/ehabi/methods.json", &methods)
	if methods.ProtocolVersion != "1" || methods.MaxFrameBytes != 16*1024*1024 {
		t.Fatalf("EHABI constants mismatch: %+v", methods)
	}
	if methods.MaxFrameBytes != spec.MaxEhabiFrameBytes || len(methods.Methods) != 21 {
		t.Fatalf("EHABI methods.json mismatch: methods=%d", len(methods.Methods))
	}
	if _, ok := methods.Methods["log.read"]; !ok {
		t.Fatal("methods.json missing log.read")
	}
	// GAP-06: ehabi.initialize must declare the bounded static system context.
	if initMethod, ok := methods.Methods["ehabi.initialize"].(map[string]any); ok {
		result, _ := initMethod["result"].(map[string]any)
		if _, ok := result["systemContext"]; !ok {
			t.Fatal("methods.json ehabi.initialize result missing systemContext")
		}
		if _, ok := result["verifyEnabled"]; !ok {
			t.Fatal("methods.json ehabi.initialize result missing verifyEnabled")
		}
		if _, ok := result["writeApprovalEnabled"]; !ok {
			t.Fatal("methods.json ehabi.initialize result missing writeApprovalEnabled")
		}
	} else {
		t.Fatal("methods.json ehabi.initialize entry missing")
	}
	// GAP-02: policy.get must declare the folded thinking level the kernel reads
	// at the turn boundary to fill request/header.config.thinkingMode.
	if pg, ok := methods.Methods["policy.get"].(map[string]any); ok {
		result, _ := pg["result"].(map[string]any)
		if _, ok := result["thinking"]; !ok {
			t.Fatal("methods.json policy.get result missing thinking")
		}
	} else {
		t.Fatal("methods.json policy.get entry missing")
	}
	// GAP-07: fs.read multiplexes the read-only search ops (list_dir/glob/grep)
	// through an optional op field so the EHABI method count stays at 20.
	if fr, ok := methods.Methods["fs.read"].(map[string]any); ok {
		params, _ := fr["params"].(map[string]any)
		if _, ok := params["op"]; !ok {
			t.Fatal("methods.json fs.read params missing op for list_dir/glob/grep")
		}
		if op, _ := params["op"].(string); !strings.Contains(op, "skill") {
			t.Fatal("methods.json fs.read op missing skill")
		}
		if op, _ := params["op"].(string); !strings.Contains(op, "websearch") {
			t.Fatal("methods.json fs.read op missing websearch")
		}
		if op, _ := params["op"].(string); !strings.Contains(op, "notebook") {
			t.Fatal("methods.json fs.read op missing notebook")
		}
		for _, f := range []string{"pattern", "glob", "depth", "caseSensitive", "maxResults", "query"} {
			if _, ok := params[f]; !ok {
				t.Fatalf("methods.json fs.read params missing %s", f)
			}
		}
		if _, ok := params["name"]; !ok {
			t.Fatal("methods.json fs.read params missing name for skill op")
		}
		result, _ := fr["result"].(map[string]any)
		if _, ok := result["name"]; !ok {
			t.Fatal("methods.json fs.read result missing name for skill op")
		}
		for _, f := range []string{"query", "results", "count"} {
			if _, ok := result[f]; !ok {
				t.Fatalf("methods.json fs.read result missing %s for websearch op", f)
			}
		}
		if _, ok := result["cells"]; !ok {
			t.Fatal("methods.json fs.read result missing cells for notebook op")
		}
	} else {
		t.Fatal("methods.json fs.read entry missing")
	}
	// fs.write multiplexes the project-memory op (memory add/replace/clear) via
	// an optional op field so the EHABI method count stays at 20.
	if fw, ok := methods.Methods["fs.write"].(map[string]any); ok {
		params, _ := fw["params"].(map[string]any)
		if op, _ := params["op"].(string); !strings.Contains(op, "memory") {
			t.Fatalf("methods.json fs.write params op missing memory: %q", op)
		}
		if action, _ := params["action"].(string); !strings.Contains(action, "add") || !strings.Contains(action, "replace") || !strings.Contains(action, "clear") {
			t.Fatalf("methods.json fs.write params action missing add/replace/clear: %q", action)
		}
		if op, _ := params["op"].(string); !strings.Contains(op, "notebook") {
			t.Fatalf("methods.json fs.write params op missing notebook: %q", op)
		}
		if action, _ := params["action"].(string); !strings.Contains(action, "replace_cell") || !strings.Contains(action, "insert_cell") || !strings.Contains(action, "delete_cell") {
			t.Fatalf("methods.json fs.write params action missing notebook cell actions: %q", action)
		}
		for _, f := range []string{"index", "cellType"} {
			if _, ok := params[f]; !ok {
				t.Fatalf("methods.json fs.write params missing %s for notebook op", f)
			}
		}
		for _, f := range []string{"callId", "content", "token"} {
			if _, ok := params[f]; !ok {
				t.Fatalf("methods.json fs.write params missing %s", f)
			}
		}
		result, _ := fw["result"].(map[string]any)
		for _, f := range []string{"ok", "action", "content", "size", "simulated", "hookOutput", "error"} {
			if _, ok := result[f]; !ok {
				t.Fatalf("methods.json fs.write result missing %s", f)
			}
		}
		for _, f := range []string{"cells", "index"} {
			if _, ok := result[f]; !ok {
				t.Fatalf("methods.json fs.write result missing %s for notebook op", f)
			}
		}
	} else {
		t.Fatal("methods.json fs.write entry missing")
	}
	// fs.edit and fs.patch expose the optional postTool hook feedback field.
	for _, method := range []string{"fs.edit", "fs.patch"} {
		m, ok := methods.Methods[method].(map[string]any)
		if !ok {
			t.Fatalf("methods.json %s entry missing", method)
		}
		result, _ := m["result"].(map[string]any)
		if _, ok := result["hookOutput"]; !ok {
			t.Fatalf("methods.json %s result missing hookOutput", method)
		}
	}
	// shell.exec multiplexes job control (job_output/job_input/job_kill) via op
	// so the EHABI method count stays at 20.
	if se, ok := methods.Methods["shell.exec"].(map[string]any); ok {
		params, _ := se["params"].(map[string]any)
		for _, f := range []string{"op", "jobId", "offset", "limit", "data"} {
			if _, ok := params[f]; !ok {
				t.Fatalf("methods.json shell.exec params missing %s", f)
			}
		}
		if op, _ := params["op"].(string); !strings.Contains(op, "job_output") || !strings.Contains(op, "job_input") || !strings.Contains(op, "job_kill") {
			t.Fatalf("methods.json shell.exec op missing job control ops: %q", op)
		}
		if op, _ := params["op"].(string); !strings.Contains(op, "verify") {
			t.Fatalf("methods.json shell.exec op missing verify: %q", op)
		}
		result, _ := se["result"].(map[string]any)
		for _, f := range []string{"status", "output", "offset", "nextOffset", "totalBytes", "eof", "bytesWritten", "killed", "simulated", "hookOutput", "error"} {
			if _, ok := result[f]; !ok {
				t.Fatalf("methods.json shell.exec result missing %s", f)
			}
		}
	} else {
		t.Fatal("methods.json shell.exec entry missing")
	}
	if lq, ok := methods.Methods["lsp.query"].(map[string]any); ok {
		params, _ := lq["params"].(map[string]any)
		if op, _ := params["op"].(string); !strings.Contains(op, "diagnostics") {
			t.Fatalf("methods.json lsp.query params op missing diagnostics: %q", op)
		}
	} else {
		t.Fatal("methods.json lsp.query entry missing")
	}
	if _, ok := methods.Notifications["$/cancelRequest"]; !ok {
		t.Fatal("methods.json missing $/cancelRequest notification")
	}
}

func uniqueStrings(items []string) []string {
	seen := map[string]bool{}
	out := make([]string, 0, len(items))
	for _, item := range items {
		if !seen[item] {
			seen[item] = true
			out = append(out, item)
		}
	}
	return out
}

func validEffect(value string) bool {
	return value == "allow" || value == "ask" || value == "deny"
}

func TestPolicyRevisionHostOwned(t *testing.T) {
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("eventstore open: %v", err)
	}
	defer store.Close()
	for _, sid := range []string{"ses_a", "ses_b"} {
		if _, err := store.OpenSession(sid, []string{"/work"}, "real"); err != nil {
			t.Fatalf("OpenSession %s: %v", sid, err)
		}
	}
	digest, preset, approval, rules := ehabi.FoldPolicy(store, "ses_a", []string{"/work"})
	if digest != "pol.v2:ses_a:-1" || preset != "build" || approval != "ask" || len(rules) != 0 {
		t.Fatalf("unexpected genesis policy: %s %s %s %+v", digest, preset, approval, rules)
	}
	// Non-policy events do not advance the revision.
	if _, err := store.Append("ses_a", []eventstore.EventInput{{Type: "turn/start", Data: map[string]any{"turn": 1}}}); err != nil {
		t.Fatalf("append turn/start: %v", err)
	}
	if d, _, _, _ := ehabi.FoldPolicy(store, "ses_a", []string{"/work"}); d != digest {
		t.Fatalf("non-policy event changed revision: %s -> %s", digest, d)
	}
	// Policy-affecting events advance the revision to their seq.
	if _, err := store.Append("ses_a", []eventstore.EventInput{
		{Type: "policy/set", Data: map[string]any{"key": "preset", "value": "plan"}},
		{Type: "permission/rule-added", Data: map[string]any{"ruleId": "r1", "action": "shell", "resource": "git *"}},
	}); err != nil {
		t.Fatalf("append policy events: %v", err)
	}
	nextDigest, nextPreset, _, nextRules := ehabi.FoldPolicy(store, "ses_a", []string{"/work"})
	if nextDigest != "pol.v2:ses_a:2" || nextPreset != "plan" || len(nextRules) != 1 || nextRules[0].RuleID != "r1" {
		t.Fatalf("unexpected updated policy: %s %s %+v", nextDigest, nextPreset, nextRules)
	}
	if nextDigest == digest {
		t.Fatal("policy change must advance revision")
	}
	if d, _, _, _ := ehabi.FoldPolicy(store, "ses_a", []string{"/work"}); d != nextDigest {
		t.Fatalf("revision must be stable across recomputation: %s vs %s", d, nextDigest)
	}
	otherDigest, _, _, _ := ehabi.FoldPolicy(store, "ses_b", []string{"/work"})
	if otherDigest != "pol.v2:ses_b:-1" || otherDigest == nextDigest {
		t.Fatalf("revision must be scoped to session: %s", otherDigest)
	}
}

func TestPolicyFoldAndWildcardsContract(t *testing.T) {
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("eventstore open: %v", err)
	}
	defer store.Close()
	open := func(id string, roots []string) {
		if _, err := store.OpenSession(id, roots, "real"); err != nil {
			t.Fatalf("OpenSession %s: %v", id, err)
		}
	}
	appendEvents := func(id string, inputs []eventstore.EventInput) {
		if len(inputs) == 0 {
			return
		}
		if _, err := store.Append(id, inputs); err != nil {
			t.Fatalf("Append %s: %v", id, err)
		}
	}
	open("ses_set", []string{"/work"})
	appendEvents("ses_set", []eventstore.EventInput{
		{Type: "policy/set", Data: map[string]any{"key": "preset", "value": "plan"}},
		{Type: "policy/set", Data: map[string]any{"key": "approval", "value": "never"}},
		{Type: "policy/set", Data: map[string]any{"key": "workspace-roots", "value": []any{"/z", "/a"}}},
		{Type: "policy/set", Data: map[string]any{"key": "route", "value": map[string]any{"model": "x"}}},
		{Type: "policy/set", Data: map[string]any{"key": "preset", "value": ""}},
		{Type: "policy/set", Data: map[string]any{"key": "approval", "value": "maybe"}},
		{Type: "policy/set", Data: map[string]any{"key": "workspace-roots", "value": []any{"/ok", 7}}},
	})
	digest, preset, approval, _ := ehabi.FoldPolicy(store, "ses_set", []string{"/work"})
	if preset != "plan" || approval != "never" || digest != "pol.v2:ses_set:6" {
		t.Fatalf("policy/set fold mismatch: digest=%s preset=%s approval=%s", digest, preset, approval)
	}

	open("ses_override", []string{"/work"})
	appendEvents("ses_override", []eventstore.EventInput{
		{Type: "policy/set", Data: map[string]any{"key": "preset", "value": "plan"}},
		{Type: "policy/set", Data: map[string]any{"key": "preset", "value": "build"}},
		{Type: "policy/set", Data: map[string]any{"key": "approval", "value": "never"}},
		{Type: "policy/set", Data: map[string]any{"key": "approval", "value": "ask"}},
	})
	_, preset, approval, _ = ehabi.FoldPolicy(store, "ses_override", []string{"/work"})
	if preset != "build" || approval != "ask" {
		t.Fatalf("later policy/set must win: preset=%s approval=%s", preset, approval)
	}

	open("ses_rules", []string{"/work"})
	ruleEvents := []eventstore.EventInput{
		{Type: "permission/rule-added", Data: map[string]any{"ruleId": "rule_b", "action": "shell", "resource": "git *", "scope": "project"}},
		{Type: "permission/rule-added", Data: map[string]any{"ruleId": "rule_a", "action": "shell", "resource": "npm test *", "scope": "project"}},
		{Type: "permission/rule-added", Data: map[string]any{"ruleId": "rule_c", "action": "edit", "resource": "/work/src/*.ts", "scope": "project"}},
		{Type: "permission/rule-added", Data: map[string]any{"ruleId": "", "action": "shell", "resource": "*"}},
		{Type: "permission/rule-added", Data: map[string]any{"action": "shell", "resource": "*"}},
	}
	appendEvents("ses_rules", ruleEvents)
	firstDigest, _, _, firstRules := ehabi.FoldPolicy(store, "ses_rules", []string{"/work"})
	if len(firstRules) != 3 || firstRules[0].RuleID != "rule_a" || firstRules[1].RuleID != "rule_b" || firstRules[2].RuleID != "rule_c" {
		t.Fatalf("unexpected sorted rules: %+v", firstRules)
	}
	appendEvents("ses_rules", []eventstore.EventInput{
		{Type: "permission/rule-added", Data: map[string]any{"ruleId": "rule_b", "action": "shell", "resource": "git status *"}},
		{Type: "permission/rule-removed", Data: map[string]any{"ruleId": "rule_a"}},
		{Type: "permission/rule-removed", Data: map[string]any{"ruleId": "missing"}},
		{Type: "permission/rule-removed", Data: map[string]any{}},
	})
	secondDigest, _, _, secondRules := ehabi.FoldPolicy(store, "ses_rules", []string{"/work"})
	if len(secondRules) != 2 || secondRules[0].RuleID != "rule_b" || secondRules[0].Resource != "git status *" || secondRules[1].RuleID != "rule_c" {
		t.Fatalf("unexpected second rules: %+v", secondRules)
	}
	if secondDigest == firstDigest {
		t.Fatal("rule changes must advance revision")
	}
	if secondDigest != "pol.v2:ses_rules:8" {
		t.Fatalf("revision digest = %s, want pol.v2:ses_rules:8", secondDigest)
	}

	cases := []struct {
		pattern, text string
		want          bool
	}{
		{"git *", "git status --short", true},
		{"git *", "git", false},
		{"git *", "npm test", false},
		{"/work/src/*.ts", "/work/src/a.ts", true},
		{"/work/src/*.ts", "/work/src/deep/a.ts", true},
		{"a?c", "abc", true},
		{"a?c", "ac", false},
	}
	for _, tc := range cases {
		if got := spec.WildcardMatch(tc.pattern, tc.text); got != tc.want {
			t.Fatalf("WildcardMatch(%q,%q)=%v want %v", tc.pattern, tc.text, got, tc.want)
		}
	}
	if !spec.PermissionRuleMatches("shell", "git status", "shell", "git *") {
		t.Fatal("PermissionRuleMatches shell true expected")
	}
	if spec.PermissionRuleMatches("shell", "git status", "edit", "git *") {
		t.Fatal("PermissionRuleMatches action mismatch expected false")
	}
	if !spec.PermissionRuleMatches("read", "/work/a.txt", "read", "/work/*") {
		t.Fatal("PermissionRuleMatches read true expected")
	}
}

func TestLimitsAndRevertContract(t *testing.T) {
	if spec.SoftStepLimit != 24 || spec.HardStepLimit != 64 || spec.MaxBackgroundJobsPerSession != 4 || spec.MaxBackgroundOutputBytes != 16*1024*1024 || spec.MaxEhabiFrameBytes != 16*1024*1024 {
		t.Fatal("hard limit constants mismatch")
	}
	if spec.ClampHardLimit(nil, 24, 64) != 24 {
		t.Fatal("ClampHardLimit default")
	}
	f := func(v float64) *float64 { return &v }
	if spec.ClampHardLimit(f(100), 24, 64) != 64 || spec.ClampHardLimit(f(0), 24, 64) != 1 || spec.ClampHardLimit(f(-5), 24, 64) != 1 {
		t.Fatal("ClampHardLimit clamping failed")
	}
	nan := math.NaN()
	if spec.ClampHardLimit(&nan, 24, 64) != 24 {
		t.Fatal("ClampHardLimit must fall back on NaN")
	}
	if spec.IsShellWildcardAllowed("*") || !spec.IsShellWildcardAllowed("npm *") {
		t.Fatal("shell wildcard hard limit mismatch")
	}
	if spec.IsWriteWildcardAllowed("*") || spec.IsWriteWildcardAllowed("**") || spec.IsWriteWildcardAllowed("/ws/a/**") || !spec.IsWriteWildcardAllowed("/ws/src/*") {
		t.Fatal("write wildcard hard limit mismatch")
	}

	events := []spec.RevertEventLike{
		{Seq: 0, Type: "turn/start", Data: map[string]any{"turn": 1}},
		{Seq: 1, Type: "user/message", Data: map[string]any{}},
		{Seq: 2, Type: "snapshot/created", Data: map[string]any{"snapshotId": "snap_pre"}},
		{Seq: 3, Type: "assistant/message", Data: map[string]any{}},
		{Seq: 4, Type: "revert/staged", Data: map[string]any{"targetSeq": 0.0}},
		{Seq: 5, Type: "revert/committed", Data: map[string]any{"targetSeq": 0.0}},
		{Seq: 6, Type: "user/message", Data: map[string]any{}},
	}
	ranges := spec.FoldRevertRanges(events)
	if len(ranges) != 1 || ranges[0].TargetSeq != 0 || ranges[0].CommittedSeq != 5 {
		t.Fatalf("unexpected revert ranges: %+v", ranges)
	}
	if spec.IsHiddenByRevert(0, ranges) || !spec.IsHiddenByRevert(1, ranges) || !spec.IsHiddenByRevert(3, ranges) || spec.IsHiddenByRevert(5, ranges) || spec.IsHiddenByRevert(6, ranges) {
		t.Fatal("revert range boundary semantics mismatch")
	}
	visible := spec.ProjectConversationEvents(events)
	gotSeqs := make([]int, 0, len(visible))
	for _, ev := range visible {
		gotSeqs = append(gotSeqs, ev.Seq)
	}
	wantSeqs := []int{0, 2, 4, 5, 6}
	if fmt.Sprint(gotSeqs) != fmt.Sprint(wantSeqs) {
		t.Fatalf("projected seqs = %v want %v", gotSeqs, wantSeqs)
	}
	if ranges := spec.FoldRevertRanges(events[:5]); len(ranges) != 0 {
		t.Fatal("staged-only revert must not hide events")
	}
	cancelled := append(append([]spec.RevertEventLike{}, events[:5]...),
		spec.RevertEventLike{Seq: 5, Type: "revert/cancelled", Data: map[string]any{"targetSeq": 0.0}},
		spec.RevertEventLike{Seq: 6, Type: "user/message", Data: map[string]any{}},
	)
	if len(spec.FoldRevertRanges(cancelled)) != 0 {
		t.Fatal("cancelled revert must not hide events")
	}
}
