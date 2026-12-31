package ehabi

import (
	"errors"
	"testing"
)

func TestIsWithinRoot(t *testing.T) {
	if !isWithinRoot("/ws", "/ws") {
		t.Fatal("root itself must match")
	}
	if !isWithinRoot("/ws", "/ws/src/main.go") {
		t.Fatal("child path must match")
	}
	if isWithinRoot("/ws", "/ws2/main.go") {
		t.Fatal("sibling prefix must not match")
	}
	if !isWithinRoot("/", "/tmp/a") {
		t.Fatal("filesystem root must match")
	}
}

func TestValidateSavedRuleMatrix(t *testing.T) {
	roots := []string{"/ws"}
	cases := []struct {
		name      string
		rule      SavedRule
		reqAction string
		suggested *SavedRule
		wantErr   bool
	}{
		{"valid shell prefix", SavedRule{Action: "shell", Resource: "git status *"}, "shell", &SavedRule{Action: "shell", Resource: "git status *"}, false},
		{"empty action", SavedRule{Action: "", Resource: "ls *"}, "shell", &SavedRule{Action: "", Resource: "ls *"}, true},
		{"action mismatch", SavedRule{Action: "edit", Resource: "/ws/a.go"}, "shell", &SavedRule{Action: "edit", Resource: "/ws/a.go"}, true},
		{"nil suggested", SavedRule{Action: "shell", Resource: "ls *"}, "shell", nil, true},
		{"differs from suggested", SavedRule{Action: "shell", Resource: "ls *"}, "shell", &SavedRule{Action: "shell", Resource: "pwd *"}, true},
		{"shell bare wildcard", SavedRule{Action: "shell", Resource: "*"}, "shell", &SavedRule{Action: "shell", Resource: "*"}, true},
		{"shell missing suffix", SavedRule{Action: "shell", Resource: "git status"}, "shell", &SavedRule{Action: "shell", Resource: "git status"}, true},
		{"shell forbidden metachar", SavedRule{Action: "shell", Resource: "ls;rm *"}, "shell", &SavedRule{Action: "shell", Resource: "ls;rm *"}, true},
		{"valid edit rule", SavedRule{Action: "edit", Resource: "/ws/src/*.go"}, "edit", &SavedRule{Action: "edit", Resource: "/ws/src/*.go"}, false},
		{"edit bare wildcard", SavedRule{Action: "write", Resource: "**"}, "write", &SavedRule{Action: "write", Resource: "**"}, true},
		{"edit traversal", SavedRule{Action: "edit", Resource: "/ws/../etc/passwd"}, "edit", &SavedRule{Action: "edit", Resource: "/ws/../etc/passwd"}, true},
		{"edit relative path", SavedRule{Action: "edit", Resource: "src/a.go"}, "edit", &SavedRule{Action: "edit", Resource: "src/a.go"}, true},
		{"edit outside root", SavedRule{Action: "patch", Resource: "/tmp/other.go"}, "patch", &SavedRule{Action: "patch", Resource: "/tmp/other.go"}, true},
		{"other action bare wildcard", SavedRule{Action: "mcp", Resource: "*"}, "mcp", &SavedRule{Action: "mcp", Resource: "*"}, true},
		{"other action concrete", SavedRule{Action: "mcp", Resource: "github/list"}, "mcp", &SavedRule{Action: "mcp", Resource: "github/list"}, false},
		{"valid memory rule", SavedRule{Action: "memory", Resource: memoryCapResource}, "memory", &SavedRule{Action: "memory", Resource: memoryCapResource}, false},
		{"memory arbitrary resource", SavedRule{Action: "memory", Resource: "/tmp/memory.md"}, "memory", &SavedRule{Action: "memory", Resource: "/tmp/memory.md"}, true},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			err := validateSavedRule(tc.rule, tc.reqAction, tc.suggested, roots)
			if tc.wantErr {
				if !errors.Is(err, ErrInvalidRule) {
					t.Fatalf("expected ErrInvalidRule, got %v", err)
				}
			} else if err != nil {
				t.Fatalf("expected valid rule, got %v", err)
			}
		})
	}
}
