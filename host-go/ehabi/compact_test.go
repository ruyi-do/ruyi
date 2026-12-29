package ehabi

import (
	"strings"
	"testing"
	"unicode/utf8"
)

func TestBuildMechanicalSummaryPreservesUTF8AndCapsLength(t *testing.T) {
	cjk := strings.Repeat("你好世界", 100) // 400 runes, 1200 bytes
	got := buildMechanicalSummary([]string{"   ", "line1\nline2", cjk})
	if !utf8.ValidString(got) {
		t.Fatalf("summary must remain valid UTF-8, got %q", got)
	}
	if !strings.Contains(got, "- line1 line2") {
		t.Fatalf("expected newline collapsed, got %q", got)
	}
	if !strings.Contains(got, "...") {
		t.Fatalf("expected long CJK line truncated with ellipsis, got %q", got)
	}

	many := make([]string, 30)
	for i := range many {
		many[i] = strings.Repeat("x", 250)
	}
	capped := buildMechanicalSummary(many)
	if len(capped) > 4500 {
		t.Fatalf("expected summary bounded near 4000 bytes, got %d", len(capped))
	}
}
