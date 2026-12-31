package tests

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strings"
	"testing"
)

func walkFiles(t *testing.T, dir string, predicate func(string) bool) []string {
	t.Helper()
	var out []string
	var walk func(string)
	walk = func(current string) {
		entries, err := os.ReadDir(current)
		if err != nil {
			t.Fatalf("readdir %s: %v", current, err)
		}
		for _, entry := range entries {
			name := entry.Name()
			full := filepath.Join(current, name)
			if entry.IsDir() {
				if name == "node_modules" || name == "dist" || name == "build" || strings.HasPrefix(name, ".") || name == ".dart_tool" {
					continue
				}
				walk(full)
			} else if predicate(full) {
				out = append(out, full)
			}
		}
	}
	walk(dir)
	return out
}

func parseGoImports(source string) []string {
	var imports []string
	blockRe := regexp.MustCompile(`(?s)import\s*\((.*?)\)`)
	for _, block := range blockRe.FindAllStringSubmatch(source, -1) {
		for _, line := range strings.Split(block[1], "\n") {
			cleaned := strings.TrimSpace(line)
			if idx := strings.Index(cleaned, "//"); idx >= 0 {
				cleaned = strings.TrimSpace(cleaned[:idx])
			}
			if m := regexp.MustCompile(`"([^"]+)"`).FindStringSubmatch(cleaned); m != nil {
				imports = append(imports, m[1])
			}
		}
	}
	singleRe := regexp.MustCompile(`(?m)^import\s+(?:[A-Za-z_.]+\s+)?"([^"]+)"`)
	for _, m := range singleRe.FindAllStringSubmatch(source, -1) {
		imports = append(imports, m[1])
	}
	return imports
}

func readGoInternalDeps(t *testing.T, root string) map[string]map[string]bool {
	t.Helper()
	prefix := "ruyi.local/host/"
	deps := map[string]map[string]bool{}
	hostDir := filepath.Join(root, "host-go")
	files := walkFiles(t, hostDir, func(f string) bool { return strings.HasSuffix(f, ".go") && !strings.HasSuffix(f, "_test.go") })
	for _, file := range files {
		rel, _ := filepath.Rel(hostDir, file)
		pkg := "."
		if strings.Contains(rel, string(filepath.Separator)) {
			pkg = filepath.Dir(rel)
		}
		if deps[pkg] == nil {
			deps[pkg] = map[string]bool{}
		}
		raw, err := os.ReadFile(file)
		if err != nil {
			t.Fatalf("read %s: %v", file, err)
		}
		for _, imp := range parseGoImports(string(raw)) {
			if strings.HasPrefix(imp, prefix) {
				deps[pkg][strings.TrimPrefix(imp, prefix)] = true
			}
		}
	}
	return deps
}

func extractSQLNames(source, kind string) []string {
	re := regexp.MustCompile(`(?i)CREATE\s+` + kind + `\s+IF\s+NOT\s+EXISTS\s+([a-z_][a-z0-9_]*)`)
	seen := map[string]bool{}
	for _, m := range re.FindAllStringSubmatch(source, -1) {
		seen[strings.ToLower(m[1])] = true
	}
	out := make([]string, 0, len(seen))
	for name := range seen {
		out = append(out, name)
	}
	sort.Strings(out)
	return out
}

func setKeys(m map[string]bool) []string {
	out := make([]string, 0, len(m))
	for k := range m {
		out = append(out, k)
	}
	sort.Strings(out)
	return out
}

func TestArchitectureGuards(t *testing.T) {
	root := repoRoot(t)
	t.Run("A0-HostRetired", func(t *testing.T) {
		if dirExists(filepath.Join(root, "host")) {
			t.Fatal("legacy host/ directory must remain removed (archive/ts-host)")
		}
	})
	t.Run("A1-TypeScriptRetiredAndDesktopStateless", func(t *testing.T) {
		for _, rel := range []string{"protocol/src", "protocol/package.json", "protocol/tsconfig.json", "package.json", "pnpm-workspace.yaml", "pnpm-lock.yaml", "tsconfig.base.json", "tsconfig.build.json"} {
			if _, err := os.Stat(filepath.Join(root, rel)); err == nil {
				t.Fatalf("%s must remain removed (ADR 0006: TypeScript contract/test layer retired)", rel)
			}
		}
		tsFiles := walkFiles(t, filepath.Join(root, "protocol"), func(f string) bool { return strings.HasSuffix(f, ".ts") })
		if len(tsFiles) != 0 {
			t.Fatalf("protocol/ must stay language-neutral JSON (found TypeScript: %v)", tsFiles)
		}
		for _, rel := range []string{"protocol/events/catalog.json", "protocol/rules/effects.json", "protocol/rules/precedence-vectors.json", "protocol/ehabi/methods.json", "protocol/deepseek/profile.json"} {
			if !fileExists(filepath.Join(root, rel)) {
				t.Fatalf("required shared contract artifact missing: %s", rel)
			}
		}
		pubspecPath := filepath.Join(root, "clients", "desktop", "pubspec.yaml")
		pubspec, err := os.ReadFile(pubspecPath)
		if err != nil {
			t.Fatalf("read desktop pubspec: %v", err)
		}
		for _, dbPkg := range []string{"sqflite", "sqlite3", "drift", "isar", "hive"} {
			if regexp.MustCompile(`(?m)^\s*` + dbPkg + `\s*:`).Match(pubspec) {
				t.Fatalf("desktop client must remain a stateless view layer without local DB package: %s", dbPkg)
			}
		}
	})
	t.Run("A2-GoDAGAndNoCycles", func(t *testing.T) {
		deps := readGoInternalDeps(t, root)
		for _, pkg := range []string{"blob", "capability", "eventstore", "executil", "framing", "lsp", "provider", "snapshot", "workspace"} {
			if len(deps[pkg]) != 0 {
				t.Fatalf("leaf package host-go/%s must have zero internal deps, got %v", pkg, setKeys(deps[pkg]))
			}
		}
		if got := strings.Join(setKeys(deps["adapter"]), ","); got != "provider" {
			t.Fatalf("adapter may only depend on provider, got %s", got)
		}
		if got := strings.Join(setKeys(deps["jobs"]), ","); got != "executil" {
			t.Fatalf("jobs may only depend on executil, got %s", got)
		}
		forbidden := map[string]bool{"executil": true, "snapshot": true, "lsp": true, "workspace": true, "capability": true, "framing": true, "adapter": true}
		for dep := range deps["httpapi"] {
			if forbidden[dep] {
				t.Fatalf("httpapi violates transport boundary by importing %s", dep)
			}
		}
		visiting := map[string]bool{}
		visited := map[string]bool{}
		var dfs func(string, []string)
		dfs = func(pkg string, stack []string) {
			if visited[pkg] {
				return
			}
			if visiting[pkg] {
				t.Fatalf("cycle detected in host-go: %s", strings.Join(append(stack, pkg), " -> "))
			}
			visiting[pkg] = true
			for next := range deps[pkg] {
				dfs(next, append(stack, pkg))
			}
			delete(visiting, pkg)
			visited[pkg] = true
		}
		for pkg := range deps {
			dfs(pkg, nil)
		}
	})
	t.Run("A3-BlodMethodsImplementedInGo", func(t *testing.T) {
		schemaRaw, err := os.ReadFile(filepath.Join(root, "protocol", "ehabi", "methods.json"))
		if err != nil {
			t.Fatalf("read protocol/ehabi/methods.json: %v", err)
		}
		var schema struct {
			ProtocolVersion string                     `json:"protocolVersion"`
			Transport       string                     `json:"transport"`
			MaxFrameBytes   int                        `json:"maxFrameBytes"`
			Notifications   map[string]json.RawMessage `json:"notifications"`
			Methods         map[string]json.RawMessage `json:"methods"`
		}
		if err := json.Unmarshal(schemaRaw, &schema); err != nil {
			t.Fatalf("parse protocol/ehabi/methods.json: %v", err)
		}
		if schema.ProtocolVersion != "1" {
			t.Fatalf("EHABI protocolVersion = %q, want \"1\" (breaking change requires version bump + ADR)", schema.ProtocolVersion)
		}
		if schema.Transport != "ndjson-stdio" {
			t.Fatalf("EHABI transport = %q, want \"ndjson-stdio\"", schema.Transport)
		}
		if schema.MaxFrameBytes != 16*1024*1024 {
			t.Fatalf("EHABI maxFrameBytes = %d, want %d", schema.MaxFrameBytes, 16*1024*1024)
		}
		if _, ok := schema.Notifications["$/cancelRequest"]; !ok {
			t.Fatal("protocol/ehabi/methods.json must declare $/cancelRequest notification")
		}

		bloodRaw, err := os.ReadFile(filepath.Join(root, "kernel", "ehabi.blood"))
		if err != nil {
			t.Fatalf("read ehabi.blood: %v", err)
		}
		bloodMethods := map[string]bool{}
		for _, m := range regexp.MustCompile(`rpc_request\("([^"]+)"`).FindAllStringSubmatch(string(bloodRaw), -1) {
			bloodMethods[m[1]] = true
		}
		goRaw, err := os.ReadFile(filepath.Join(root, "host-go", "ehabi", "server.go"))
		if err != nil {
			t.Fatalf("read server.go: %v", err)
		}
		goMethods := map[string]bool{}
		for _, m := range regexp.MustCompile(`case "([^"]+)":`).FindAllStringSubmatch(string(goRaw), -1) {
			name := m[1]
			if strings.Contains(name, ".") || strings.HasPrefix(name, "$/") {
				goMethods[name] = true
			}
		}
		for _, m := range regexp.MustCompile(`req\.Method == "([^"]+)"`).FindAllStringSubmatch(string(goRaw), -1) {
			goMethods[m[1]] = true
		}

		schemaMethods := map[string]bool{}
		for method := range schema.Methods {
			schemaMethods[method] = true
		}

		// Three-way lock: schema RPC methods == Blood rpc_request methods == Go RPC methods.
		var bloodMissingFromSchema, schemaMissingFromBlood, schemaMissingFromGo []string
		for method := range bloodMethods {
			if !schemaMethods[method] {
				bloodMissingFromSchema = append(bloodMissingFromSchema, method)
			}
		}
		for method := range schemaMethods {
			if !bloodMethods[method] {
				schemaMissingFromBlood = append(schemaMissingFromBlood, method)
			}
			if !goMethods[method] {
				schemaMissingFromGo = append(schemaMissingFromGo, method)
			}
		}
		sort.Strings(bloodMissingFromSchema)
		sort.Strings(schemaMissingFromBlood)
		sort.Strings(schemaMissingFromGo)
		if len(bloodMissingFromSchema) != 0 {
			t.Fatalf("Blood EHABI methods missing from protocol/ehabi/methods.json: %v", bloodMissingFromSchema)
		}
		if len(schemaMissingFromBlood) != 0 {
			t.Fatalf("protocol/ehabi/methods.json methods missing from kernel/ehabi.blood: %v", schemaMissingFromBlood)
		}
		if len(schemaMissingFromGo) != 0 {
			t.Fatalf("protocol/ehabi/methods.json methods missing from host-go/ehabi/server.go: %v", schemaMissingFromGo)
		}
		if !goMethods["$/cancelRequest"] {
			t.Fatal("host-go must handle $/cancelRequest")
		}
		var goExtra []string
		for method := range goMethods {
			if !schemaMethods[method] {
				if _, isNotif := schema.Notifications[method]; !isNotif {
					goExtra = append(goExtra, method)
				}
			}
		}
		sort.Strings(goExtra)
		if len(goExtra) != 0 {
			t.Fatalf("host-go handles undeclared EHABI methods/notifications: %v", goExtra)
		}
		if len(schemaMethods) != 21 || len(goMethods) != 22 {
			t.Fatalf("expected 21 EHABI RPC methods (+ $/cancelRequest in host-go = 22), got schema=%d blood=%d go=%d", len(schemaMethods), len(bloodMethods), len(goMethods))
		}
	})
	t.Run("A4-SQLiteSchemaTablesAndTriggers", func(t *testing.T) {
		raw, err := os.ReadFile(filepath.Join(root, "host-go", "eventstore", "store.go"))
		if err != nil {
			t.Fatalf("read store.go: %v", err)
		}
		tables := extractSQLNames(string(raw), "TABLE")
		wantTables := []string{"blob", "blob_ref", "event", "input", "job", "revert", "session", "snapshot"}
		if fmt.Sprint(tables) != fmt.Sprint(wantTables) {
			t.Fatalf("SQLite tables = %v want %v", tables, wantTables)
		}
		triggers := extractSQLNames(string(raw), "TRIGGER")
		wantTriggers := []string{"event_no_delete", "event_no_update"}
		if fmt.Sprint(triggers) != fmt.Sprint(wantTriggers) {
			t.Fatalf("SQLite triggers = %v want %v", triggers, wantTriggers)
		}
	})
	t.Run("A5-NoOrphanPackages", func(t *testing.T) {
		deps := readGoInternalDeps(t, root)
		used := map[string]bool{}
		for _, imports := range deps {
			for imp := range imports {
				used[imp] = true
			}
		}
		var orphans []string
		for pkg := range deps {
			if strings.HasPrefix(pkg, "cmd/") || pkg == "." || used[pkg] {
				continue
			}
			orphans = append(orphans, pkg)
		}
		sort.Strings(orphans)
		if len(orphans) != 0 {
			t.Fatalf("orphaned (unwired) host-go packages: %v", orphans)
		}
	})
	t.Run("A6-LicenseMetadata", func(t *testing.T) {
		raw, err := os.ReadFile(filepath.Join(root, "LICENSE"))
		if err != nil || !strings.Contains(string(raw), "MITNC-1.0") {
			t.Fatalf("LICENSE must declare MITNC-1.0: %v", err)
		}
	})
	t.Run("A7-RetiredClientsStayAbsent", func(t *testing.T) {
		for _, dir := range []string{"clients/tui", "clients/cli", "clients/web-ide"} {
			if dirExists(filepath.Join(root, dir)) {
				t.Fatalf("%s must stay removed (desktop-only client strategy, ADR 0005)", dir)
			}
		}
		if !dirExists(filepath.Join(root, "clients", "desktop")) {
			t.Fatal("clients/desktop must remain the sole first-party client")
		}
	})
}
