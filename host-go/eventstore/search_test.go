package eventstore

import (
	"errors"
	"fmt"
	"strings"
	"testing"
	"unicode/utf8"
)

func openSearchTestStore(t *testing.T) *Store {
	t.Helper()
	s, err := Open(":memory:")
	if err != nil {
		t.Fatalf("Open: %v", err)
	}
	t.Cleanup(func() { _ = s.Close() })
	return s
}

func mustOpenSearchSession(t *testing.T, s *Store, id, title string) {
	t.Helper()
	if _, err := s.OpenSession(id, []string{"/tmp"}, "real"); err != nil {
		t.Fatalf("OpenSession %s: %v", id, err)
	}
	if title != "" {
		if err := s.SetSessionTitle(id, title); err != nil {
			t.Fatalf("SetSessionTitle %s: %v", id, err)
		}
	}
}

func mustAppendSearchEvents(t *testing.T, s *Store, sessionID string, inputs ...EventInput) {
	t.Helper()
	if _, err := s.Append(sessionID, inputs); err != nil {
		t.Fatalf("Append %s: %v", sessionID, err)
	}
}

func TestSearchSessionMessagesMatchesTextTypesAndOrdersNewestFirst(t *testing.T) {
	s := openSearchTestStore(t)
	mustOpenSearchSession(t, s, "ses_a", "Alpha planning")
	mustOpenSearchSession(t, s, "ses_b", "Beta notes")

	mustAppendSearchEvents(t, s, "ses_a",
		EventInput{Type: "user/message", Time: 1000, Data: map[string]any{
			"content": []any{map[string]any{"type": "text", "text": "Hello World from the alpha session"}},
		}},
		EventInput{Type: "assistant/message", Time: 1100, Data: map[string]any{
			"message": map[string]any{"role": "assistant", "content": []any{
				map[string]any{"type": "text", "text": "Here is the answer about GARDENING"},
				map[string]any{"type": "tool-call", "name": "read", "argumentsRaw": `{"path":"needle.txt"}`},
			}},
		}},
		EventInput{Type: "tool/result", Time: 1200, Data: map[string]any{
			"message": map[string]any{"role": "tool-result", "content": []any{
				map[string]any{"type": "text", "text": "grep result: found 42 TUILES\nsecond line"},
			}},
		}},
	)
	mustAppendSearchEvents(t, s, "ses_b",
		EventInput{Type: "user/message", Time: 2000, Data: map[string]any{
			"content": []any{map[string]any{"type": "text", "text": "second session mentions gardening too"}},
		}},
		EventInput{Type: "assistant/message", Time: 2100, Data: map[string]any{
			"message": map[string]any{"role": "assistant", "content": "plain string answer about gardening"},
		}},
		EventInput{Type: "assistant/message", Time: 2200, Data: map[string]any{
			"message": map[string]any{"role": "assistant", "content": []any{"first string block", "gardening in a string array"}},
		}},
	)

	hits, err := s.SearchSessionMessages("gardening", 20)
	if err != nil {
		t.Fatalf("SearchSessionMessages: %v", err)
	}
	if len(hits) != 4 {
		t.Fatalf("expected 4 hits, got %d: %+v", len(hits), hits)
	}
	want := []struct {
		sessionID string
		seq       int
		typ       string
		role      string
		title     string
	}{
		{"ses_b", 2, "assistant/message", "assistant", "Beta notes"},
		{"ses_b", 1, "assistant/message", "assistant", "Beta notes"},
		{"ses_b", 0, "user/message", "user", "Beta notes"},
		{"ses_a", 1, "assistant/message", "assistant", "Alpha planning"},
	}
	for i, w := range want {
		h := hits[i]
		if h.SessionID != w.sessionID || h.Seq != w.seq || h.Type != w.typ || h.Role != w.role || h.SessionTitle != w.title {
			t.Errorf("hit[%d] = %+v, want %+v", i, h, w)
		}
		if !strings.Contains(strings.ToLower(h.Snippet), "gardening") {
			t.Errorf("hit[%d] snippet %q should contain match", i, h.Snippet)
		}
		if strings.Contains(h.Snippet, "{\"") || strings.Contains(h.Snippet, "payload") {
			t.Errorf("hit[%d] snippet leaks raw JSON: %q", i, h.Snippet)
		}
	}

	// Case-insensitive search returns the same hits in the same order.
	upper, err := s.SearchSessionMessages("GARDENING", 20)
	if err != nil || len(upper) != len(hits) {
		t.Fatalf("uppercase search: hits=%d err=%v", len(upper), err)
	}
	for i := range hits {
		if upper[i].SessionID != hits[i].SessionID || upper[i].Seq != hits[i].Seq {
			t.Errorf("uppercase hit[%d] = %+v, want %+v", i, upper[i], hits[i])
		}
	}

	// Tool result text is searchable and returned as plain text.
	toolHits, err := s.SearchSessionMessages("tuiles", 20)
	if err != nil || len(toolHits) != 1 {
		t.Fatalf("tool result search: hits=%+v err=%v", toolHits, err)
	}
	th := toolHits[0]
	if th.SessionID != "ses_a" || th.Seq != 2 || th.Type != "tool/result" || th.Role != "tool" {
		t.Errorf("tool hit = %+v", th)
	}
	if !strings.Contains(th.Snippet, "TUILES") || strings.Contains(th.Snippet, "\n") {
		t.Errorf("tool snippet should be plain collapsed text with match: %q", th.Snippet)
	}
	if toolLineHits, err := s.SearchSessionMessages("second line", 20); err != nil || len(toolLineHits) != 1 {
		t.Errorf("collapsed newline text should still match with a space: hits=%+v err=%v", toolLineHits, err)
	}

	// Embedded tool-call blocks inside assistant messages stay ignored; executed
	// calls are recorded as dedicated tool/call events and covered separately.
	if argHits, err := s.SearchSessionMessages("needle", 20); err != nil || len(argHits) != 0 {
		t.Errorf("tool-call argumentsRaw must not match message search: hits=%+v err=%v", argHits, err)
	}

	// data.text fallback works for user and assistant messages.
	mustAppendSearchEvents(t, s, "ses_a",
		EventInput{Type: "user/message", Time: 1300, Data: map[string]any{"text": "telegram style prompt"}},
		EventInput{Type: "assistant/message", Time: 1400, Data: map[string]any{"text": "summary style reply"}},
	)
	if textHits, err := s.SearchSessionMessages("telegram style", 20); err != nil || len(textHits) != 1 || textHits[0].Seq != 3 || textHits[0].Role != "user" {
		t.Errorf("user data.text search: hits=%+v err=%v", textHits, err)
	}
	if textHits, err := s.SearchSessionMessages("summary style", 20); err != nil || len(textHits) != 1 || textHits[0].Seq != 4 || textHits[0].Role != "assistant" {
		t.Errorf("assistant data.text search: hits=%+v err=%v", textHits, err)
	}
}

func TestSearchSessionMessagesMatchesTitlesAndPromptTitleFallback(t *testing.T) {
	s := openSearchTestStore(t)
	mustOpenSearchSession(t, s, "ses_title", "")
	if err := s.SetSessionTitle("ses_title", "Rust ownership deep dive"); err != nil {
		t.Fatalf("SetSessionTitle: %v", err)
	}
	mustAppendSearchEvents(t, s, "ses_title",
		EventInput{Type: "user/message", Time: 500, Data: map[string]any{"text": "unrelated prompt"}},
		EventInput{Type: "assistant/message", Time: 600, Data: map[string]any{"message": map[string]any{"content": []any{map[string]any{"type": "text", "text": "unrelated answer"}}}}},
	)

	hits, err := s.SearchSessionMessages("OWNERSHIP", 20)
	if err != nil {
		t.Fatalf("title search: %v", err)
	}
	if len(hits) != 1 {
		t.Fatalf("expected 1 title hit, got %d: %+v", len(hits), hits)
	}
	h := hits[0]
	if h.SessionID != "ses_title" || h.SessionTitle != "Rust ownership deep dive" {
		t.Errorf("title hit identity = %+v", h)
	}
	if h.Seq != 1 || h.Type != "assistant/message" || h.Role != "assistant" {
		t.Errorf("title hit should anchor to newest message event: %+v", h)
	}
	if !strings.Contains(strings.ToLower(h.Snippet), "ownership") || strings.Contains(h.Snippet, "{\"") {
		t.Errorf("title snippet = %q", h.Snippet)
	}

	// A session whose title matches but has no message events still yields a title hit.
	mustOpenSearchSession(t, s, "ses_empty", "Empty titled session")
	emptyHits, err := s.SearchSessionMessages("titled", 20)
	if err != nil || len(emptyHits) != 1 {
		t.Fatalf("empty title hit: hits=%+v err=%v", emptyHits, err)
	}
	if emptyHits[0].SessionID != "ses_empty" || emptyHits[0].Seq != -1 || emptyHits[0].Type != "" || emptyHits[0].Role != "" {
		t.Errorf("empty title hit = %+v", emptyHits[0])
	}
	if emptyHits[0].SessionTitle != "Empty titled session" || !strings.Contains(emptyHits[0].Snippet, "titled") {
		t.Errorf("empty title hit snippet/title = %+v", emptyHits[0])
	}

	// Sessions without a stored title fall back to their first prompt as the title.
	mustOpenSearchSession(t, s, "ses_fallback", "")
	mustAppendSearchEvents(t, s, "ses_fallback",
		EventInput{Type: "user/message", Time: 700, Data: map[string]any{"content": []any{map[string]any{"type": "text", "text": "Fallback title from prompt"}}}},
	)
	fbHits, err := s.SearchSessionMessages("Fallback title", 20)
	if err != nil || len(fbHits) != 1 {
		t.Fatalf("fallback title search: hits=%+v err=%v", fbHits, err)
	}
	if fbHits[0].SessionID != "ses_fallback" || fbHits[0].SessionTitle != "Fallback title from prompt" || fbHits[0].Snippet != "Fallback title from prompt" {
		t.Errorf("fallback title hit = %+v", fbHits[0])
	}
}

func TestSearchSessionMessagesUnicodeAndSnippetBounds(t *testing.T) {
	s := openSearchTestStore(t)
	mustOpenSearchSession(t, s, "ses_zh", "中文标题：部署流程")
	mustAppendSearchEvents(t, s, "ses_zh",
		EventInput{Type: "user/message", Time: 100, Data: map[string]any{"content": []any{map[string]any{"type": "text", "text": "我们需要修复登录页面的错误，然后重新部署。"}}}},
		EventInput{Type: "assistant/message", Time: 200, Data: map[string]any{"message": map[string]any{"content": []any{map[string]any{"type": "text", "text": "Äpfel und Öl sind gesund"}}}}},
	)

	hits, err := s.SearchSessionMessages("登录页面", 20)
	if err != nil || len(hits) != 1 {
		t.Fatalf("CJK search: hits=%+v err=%v", hits, err)
	}
	if hits[0].SessionID != "ses_zh" || hits[0].Seq != 0 || !strings.Contains(hits[0].Snippet, "登录页面") {
		t.Errorf("CJK hit = %+v", hits[0])
	}
	if strings.Contains(hits[0].Snippet, "unrelated") || strings.Contains(hits[0].Snippet, "{\"") {
		t.Errorf("CJK snippet should be plain text: %q", hits[0].Snippet)
	}

	// Upper-case non-ASCII text must match a lower-case non-ASCII query (SQLite lower() alone only folds ASCII).
	umlaut, err := s.SearchSessionMessages("äpfel", 20)
	if err != nil || len(umlaut) != 1 || umlaut[0].SessionID != "ses_zh" || umlaut[0].Seq != 1 {
		t.Fatalf("unicode case-insensitive search: hits=%+v err=%v", umlaut, err)
	}
	if !strings.Contains(umlaut[0].Snippet, "Äpfel") {
		t.Errorf("unicode snippet = %q", umlaut[0].Snippet)
	}

	// Title match with CJK text.
	titleHits, err := s.SearchSessionMessages("部署流程", 20)
	if err != nil || len(titleHits) == 0 || titleHits[0].SessionID != "ses_zh" || titleHits[0].SessionTitle != "中文标题：部署流程" {
		t.Fatalf("CJK title search: hits=%+v err=%v", titleHits, err)
	}

	// Long messages produce a bounded snippet centred on the match with ellipses.
	mustOpenSearchSession(t, s, "ses_long", "Long")
	long := strings.Repeat("甲", 220) + " needle " + strings.Repeat("乙", 220)
	mustAppendSearchEvents(t, s, "ses_long",
		EventInput{Type: "tool/result", Time: 300, Data: map[string]any{"message": map[string]any{"content": []any{map[string]any{"type": "text", "text": long}}}}},
	)
	longHits, err := s.SearchSessionMessages("needle", 5)
	if err != nil || len(longHits) != 1 {
		t.Fatalf("long snippet search: hits=%+v err=%v", longHits, err)
	}
	snip := longHits[0].Snippet
	if !strings.HasPrefix(snip, "…") || !strings.HasSuffix(snip, "…") {
		t.Errorf("long snippet should have ellipses on both sides: %q", snip)
	}
	if !strings.Contains(snip, "needle") {
		t.Errorf("long snippet missing match: %q", snip)
	}
	if n := utf8.RuneCountInString(snip); n > 184 {
		t.Errorf("long snippet has %d runes, want <= 184: %q", n, snip)
	}

	// Newlines, tabs and repeated spaces collapse to single spaces in snippets.
	mustAppendSearchEvents(t, s, "ses_long",
		EventInput{Type: "user/message", Time: 400, Data: map[string]any{"text": "line1\n\n\tneedle   line2"}},
	)
	wsHits, err := s.SearchSessionMessages("needle", 5)
	if err != nil || len(wsHits) != 2 {
		t.Fatalf("whitespace snippet search: hits=%+v err=%v", wsHits, err)
	}
	if wsHits[0].Seq != 1 || wsHits[0].Snippet != "line1 needle line2" {
		t.Errorf("whitespace snippet = %q, want %q", wsHits[0].Snippet, "line1 needle line2")
	}
}

func TestSearchSessionMessagesMixedCJKASCIIPrefilter(t *testing.T) {
	s := openSearchTestStore(t)
	mustOpenSearchSession(t, s, "ses_mix", "Mix")
	mustAppendSearchEvents(t, s, "ses_mix",
		EventInput{Type: "assistant/message", Time: 100, Data: map[string]any{
			"message": map[string]any{"content": []any{map[string]any{"type": "text", "text": "部署 Redis 集群完成"}}},
		}},
	)
	hits, err := s.SearchSessionMessages("部署 redis", 20)
	if err != nil || len(hits) != 1 || hits[0].Seq != 0 {
		t.Fatalf("mixed CJK/ASCII search: hits=%+v err=%v", hits, err)
	}
	if !strings.Contains(hits[0].Snippet, "Redis") {
		t.Fatalf("mixed search snippet = %q", hits[0].Snippet)
	}
}

func seedSearchBenchmark(b *testing.B, sessions, eventsPerSession int) *Store {
	b.Helper()
	s, err := Open(":memory:")
	if err != nil {
		b.Fatal(err)
	}
	base := strings.Repeat("lorem ipsum dolor sit amet ", 40)
	for si := 0; si < sessions; si++ {
		sid := fmt.Sprintf("ses_search_bench_%02d", si)
		if _, err := s.OpenSession(sid, []string{"/tmp"}, "real"); err != nil {
			b.Fatal(err)
		}
		inputs := make([]EventInput, eventsPerSession)
		for ei := range inputs {
			text := base + " filler"
			if si%10 == 9 && ei%50 == 0 {
				text = base + " needle 部署"
			}
			inputs[ei] = EventInput{
				Type: "assistant/message",
				Time: int64(si*100000 + ei),
				Data: map[string]any{
					"message": map[string]any{
						"content": []any{map[string]any{"type": "text", "text": text}},
					},
				},
			}
		}
		if _, err := s.Append(sid, inputs); err != nil {
			b.Fatal(err)
		}
	}
	return s
}

func BenchmarkSearchSessionMessagesPage(b *testing.B) {
	s := seedSearchBenchmark(b, 10, 200)
	defer s.Close()
	for _, tc := range []struct {
		name  string
		query string
	}{
		{"ascii", "needle"},
		{"cjk", "部署"},
	} {
		b.Run(tc.name, func(b *testing.B) {
			b.ReportAllocs()
			b.ResetTimer()
			for i := 0; i < b.N; i++ {
				if _, err := s.SearchSessionMessagesPage(tc.query, SearchSessionOptions{Limit: 20}); err != nil {
					b.Fatal(err)
				}
			}
		})
	}
}

func BenchmarkSearchSessionMessagesPageManySessions(b *testing.B) {
	s := seedSearchBenchmark(b, 200, 10)
	defer s.Close()
	for _, tc := range []struct {
		name  string
		query string
	}{
		{"ascii", "needle"},
		{"cjk", "部署"},
	} {
		b.Run(tc.name, func(b *testing.B) {
			b.ReportAllocs()
			b.ResetTimer()
			for i := 0; i < b.N; i++ {
				if _, err := s.SearchSessionMessagesPage(tc.query, SearchSessionOptions{Limit: 20}); err != nil {
					b.Fatal(err)
				}
			}
		})
	}
}

func TestSearchSessionMessagesLimitClampAndTieBreak(t *testing.T) {
	s := openSearchTestStore(t)
	mustOpenSearchSession(t, s, "ses_many", "Many")
	inputs := make([]EventInput, 0, 60)
	for i := 0; i < 60; i++ {
		inputs = append(inputs, EventInput{
			Type: "user/message",
			Time: int64(1000 + i),
			Data: map[string]any{"text": fmt.Sprintf("needle message %02d", i)},
		})
	}
	mustAppendSearchEvents(t, s, "ses_many", inputs...)

	defaultHits, err := s.SearchSessionMessages("needle", 0)
	if err != nil || len(defaultHits) != 20 {
		t.Fatalf("limit 0 should default to 20, got %d err=%v", len(defaultHits), err)
	}
	if defaultHits[0].Seq != 59 || defaultHits[len(defaultHits)-1].Seq != 40 {
		t.Errorf("default hits should be newest first: first=%d last=%d", defaultHits[0].Seq, defaultHits[len(defaultHits)-1].Seq)
	}
	for i := 1; i < len(defaultHits); i++ {
		if defaultHits[i].Seq >= defaultHits[i-1].Seq {
			t.Errorf("hits not sorted newest first at %d: %d after %d", i, defaultHits[i].Seq, defaultHits[i-1].Seq)
		}
	}

	negativeHits, err := s.SearchSessionMessages("needle", -5)
	if err != nil || len(negativeHits) != 20 {
		t.Errorf("negative limit should default to 20, got %d err=%v", len(negativeHits), err)
	}
	fiveHits, err := s.SearchSessionMessages("needle", 5)
	if err != nil || len(fiveHits) != 5 || fiveHits[0].Seq != 59 || fiveHits[4].Seq != 55 {
		t.Errorf("limit 5: %+v err=%v", fiveHits, err)
	}
	clampedHits, err := s.SearchSessionMessages("needle", 500)
	if err != nil || len(clampedHits) != 50 {
		t.Fatalf("limit > 50 should clamp to 50, got %d err=%v", len(clampedHits), err)
	}
	if clampedHits[0].Seq != 59 || clampedHits[49].Seq != 10 {
		t.Errorf("clamped hits should be 50 newest: first=%d last=%d", clampedHits[0].Seq, clampedHits[49].Seq)
	}
	oneHit, err := s.SearchSessionMessages("needle", 1)
	if err != nil || len(oneHit) != 1 || oneHit[0].Seq != 59 {
		t.Errorf("limit 1: %+v err=%v", oneHit, err)
	}

	// Equal timestamps break ties by seq desc, then sessionId asc.
	mustOpenSearchSession(t, s, "ses_tie_a", "Tie A")
	mustOpenSearchSession(t, s, "ses_tie_b", "Tie B")
	for _, sid := range []string{"ses_tie_a", "ses_tie_b"} {
		mustAppendSearchEvents(t, s, sid,
			EventInput{Type: "user/message", Time: 99999, Data: map[string]any{"text": "tiebreak"}},
			EventInput{Type: "user/message", Time: 99999, Data: map[string]any{"text": "tiebreak"}},
		)
	}
	tieHits, err := s.SearchSessionMessages("tiebreak", 10)
	if err != nil || len(tieHits) != 4 {
		t.Fatalf("tiebreak hits: %+v err=%v", tieHits, err)
	}
	wantTie := []struct {
		sid string
		seq int
	}{{"ses_tie_a", 1}, {"ses_tie_b", 1}, {"ses_tie_a", 0}, {"ses_tie_b", 0}}
	for i, w := range wantTie {
		if tieHits[i].SessionID != w.sid || tieHits[i].Seq != w.seq {
			t.Errorf("tie hit[%d] = %s/%d, want %s/%d", i, tieHits[i].SessionID, tieHits[i].Seq, w.sid, w.seq)
		}
	}
}

func TestSearchSessionMessagesTreatsWildcardsAndJSONSpecialCharsAsLiterals(t *testing.T) {
	s := openSearchTestStore(t)
	mustOpenSearchSession(t, s, "ses_lit", "Literals")
	mustAppendSearchEvents(t, s, "ses_lit",
		EventInput{Type: "user/message", Time: 1, Data: map[string]any{"text": "progress is 100% done"}},
		EventInput{Type: "user/message", Time: 2, Data: map[string]any{"text": "progress is 100X done"}},
		EventInput{Type: "user/message", Time: 3, Data: map[string]any{"text": "file_name is report"}},
		EventInput{Type: "user/message", Time: 4, Data: map[string]any{"text": "fileName is report"}},
		EventInput{Type: "user/message", Time: 5, Data: map[string]any{"text": `C:\Users\test\notes.txt`}},
		EventInput{Type: "user/message", Time: 6, Data: map[string]any{"text": `quote: "hello" and <tag> & more`}},
		EventInput{Type: "tool/call", Time: 7, Data: map[string]any{"name": "shell", "argumentsRaw": `{"command":"echo secretword in args"}`}},
		EventInput{Type: "system/message", Time: 8, Data: map[string]any{"text": "secretword system"}},
	)

	for _, tc := range []struct {
		query string
		want  int
	}{
		{"%", 1},
		{"_", 1},
		{"100%", 1},
		{"file_name", 1},
		{`"hello"`, 1},
		{"<tag>", 1},
		{"& more", 1},
		{`C:\Users`, 1},
		{"secretword", 1},
		{"  progress  ", 2},
	} {
		hits, err := s.SearchSessionMessages(tc.query, 20)
		if err != nil {
			t.Fatalf("search %q: %v", tc.query, err)
		}
		if len(hits) != tc.want {
			t.Errorf("search %q = %d hits (%+v), want %d", tc.query, len(hits), hits, tc.want)
		}
		for _, h := range hits {
			if strings.Contains(h.Snippet, "{\"") || strings.Contains(h.Snippet, "payload_json") {
				t.Errorf("search %q snippet leaks raw JSON: %q", tc.query, h.Snippet)
			}
		}
	}

	// Empty or whitespace-only queries return no hits and no error.
	for _, q := range []string{"", "   ", "\n\t"} {
		hits, err := s.SearchSessionMessages(q, 20)
		if err != nil || len(hits) != 0 {
			t.Errorf("search %q: hits=%+v err=%v, want empty", q, hits, err)
		}
	}

	// Queries over 200 bytes are rejected; exactly 200 bytes is accepted.
	if _, err := s.SearchSessionMessages(strings.Repeat("a", 201), 20); !errors.Is(err, ErrQueryTooLong) {
		t.Errorf("oversized query error = %v, want ErrQueryTooLong", err)
	}
	if hits, err := s.SearchSessionMessages(strings.Repeat("a", 200), 20); err != nil || len(hits) != 0 {
		t.Errorf("200-byte query: hits=%+v err=%v", hits, err)
	}
}

func TestSearchSessionMessagesMatchesToolCallsByNameAndArguments(t *testing.T) {
	s := openSearchTestStore(t)
	mustOpenSearchSession(t, s, "ses_tool", "Tool trace")
	mustAppendSearchEvents(t, s, "ses_tool",
		EventInput{Type: "tool/call", Time: 1000, Data: map[string]any{
			"turn":         1,
			"step":         2,
			"callId":       "c1",
			"name":         "shell",
			"argumentsRaw": `{"command":"npm run test:e2e -- --grep checkout"}`,
		}},
		EventInput{Type: "tool/call", Time: 1100, Data: map[string]any{
			"turn":         1,
			"step":         3,
			"callId":       "c2",
			"name":         "read",
			"argumentsRaw": `{"path":"src/cart/checkout.ts","limit":120}`,
		}},
		EventInput{Type: "tool/call", Time: 1200, Data: map[string]any{
			"turn":      1,
			"step":      4,
			"callId":    "c3",
			"name":      "edit",
			"arguments": map[string]any{"path": "src/cart/checkout.ts", "newText": "retryIdempotent"},
		}},
	)

	hits, err := s.SearchSessionMessages("checkout.ts", 20)
	if err != nil {
		t.Fatalf("search tool arguments: %v", err)
	}
	if len(hits) != 2 || hits[0].Type != "tool/call" || hits[0].Role != "tool" {
		t.Fatalf("expected two tool/call hits, got %+v", hits)
	}
	for _, h := range hits {
		if strings.Contains(h.Snippet, "{\"") || strings.Contains(h.Snippet, "argumentsRaw") {
			t.Fatalf("tool/call snippet leaks raw JSON: %q", h.Snippet)
		}
		if !strings.Contains(h.Snippet, "checkout.ts") {
			t.Fatalf("tool/call snippet missing path: %q", h.Snippet)
		}
	}
	cmdHits, err := s.SearchSessionMessages("test:e2e", 20)
	if err != nil || len(cmdHits) != 1 || !strings.Contains(cmdHits[0].Snippet, "npm run test:e2e") {
		t.Fatalf("shell command search = %+v err=%v", cmdHits, err)
	}
	nameHits, err := s.SearchSessionMessages("shell", 20)
	if err != nil || len(nameHits) != 1 || nameHits[0].Seq != 0 {
		t.Fatalf("tool name search = %+v err=%v", nameHits, err)
	}
	editHits, err := s.SearchSessionMessages("retryIdempotent", 20)
	if err != nil || len(editHits) != 1 || editHits[0].Seq != 2 {
		t.Fatalf("structured arguments search = %+v err=%v", editHits, err)
	}
}

func TestSearchSessionMessagesPagePaginationAndTypeFilters(t *testing.T) {
	s := openSearchTestStore(t)
	mustOpenSearchSession(t, s, "ses_filter", "Deploy needle notes")
	mustAppendSearchEvents(t, s, "ses_filter",
		EventInput{Type: "user/message", Time: 1000, Data: map[string]any{"text": "needle u0"}},
		EventInput{Type: "assistant/message", Time: 1100, Data: map[string]any{
			"message": map[string]any{"role": "assistant", "content": []any{map[string]any{"type": "text", "text": "needle a1"}}},
		}},
		EventInput{Type: "tool/call", Time: 1200, Data: map[string]any{
			"name": "shell", "argumentsRaw": `{"command":"echo needle"}`,
		}},
		EventInput{Type: "tool/result", Time: 1300, Data: map[string]any{
			"message": map[string]any{"role": "tool-result", "content": []any{map[string]any{"type": "text", "text": "needle t3"}}},
		}},
		EventInput{Type: "user/message", Time: 1400, Data: map[string]any{"text": "needle u4"}},
		EventInput{Type: "assistant/message", Time: 1500, Data: map[string]any{
			"message": map[string]any{"role": "assistant", "content": []any{map[string]any{"type": "text", "text": "needle a5"}}},
		}},
	)

	var all []SessionSearchHit
	for offset := 0; ; {
		page, err := s.SearchSessionMessagesPage("needle", SearchSessionOptions{Limit: 2, Offset: offset})
		if err != nil {
			t.Fatalf("page offset=%d: %v", offset, err)
		}
		all = append(all, page.Hits...)
		if page.NextOffset != offset+len(page.Hits) {
			t.Fatalf("nextOffset = %d, want %d", page.NextOffset, offset+len(page.Hits))
		}
		if !page.HasMore {
			break
		}
		offset = page.NextOffset
	}
	if len(all) != 6 {
		t.Fatalf("paged hits = %d, want 6: %+v", len(all), all)
	}
	seen := map[string]bool{}
	for i, hit := range all {
		key := fmt.Sprintf("%s/%d", hit.SessionID, hit.Seq)
		if seen[key] {
			t.Fatalf("duplicate hit across pages: %s", key)
		}
		seen[key] = true
		if i > 0 && hit.Seq >= all[i-1].Seq {
			t.Fatalf("hits not newest-first: %+v", all)
		}
	}

	for _, tc := range []struct {
		kind string
		seqs []int
	}{
		{"user", []int{4, 0}},
		{"assistant", []int{5, 1}},
		{"tool", []int{3, 2}},
	} {
		page, err := s.SearchSessionMessagesPage("needle", SearchSessionOptions{Limit: 20, Type: tc.kind})
		if err != nil {
			t.Fatalf("filter %s: %v", tc.kind, err)
		}
		if len(page.Hits) != len(tc.seqs) {
			t.Fatalf("filter %s hits = %+v, want seqs %v", tc.kind, page.Hits, tc.seqs)
		}
		for i, seq := range tc.seqs {
			if page.Hits[i].Seq != seq {
				t.Fatalf("filter %s hit[%d] seq = %d, want %d", tc.kind, i, page.Hits[i].Seq, seq)
			}
		}
	}

	titlePage, err := s.SearchSessionMessagesPage("needle", SearchSessionOptions{Limit: 20, Type: "title"})
	if err != nil {
		t.Fatalf("title filter: %v", err)
	}
	if len(titlePage.Hits) != 1 || titlePage.Hits[0].Snippet != "Deploy needle notes" || !strings.Contains(titlePage.Hits[0].Type, "assistant") {
		t.Fatalf("title filter hits = %+v", titlePage.Hits)
	}

	empty, err := s.SearchSessionMessagesPage("needle", SearchSessionOptions{Limit: 20, Offset: 999})
	if err != nil || len(empty.Hits) != 0 || empty.HasMore || empty.NextOffset != 6 {
		t.Fatalf("offset past end = %+v err=%v", empty, err)
	}
}

func TestSearchPrefilterLIKEEscapingAndUnicodeEdgeCases(t *testing.T) {
	s, err := Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	if _, err := s.OpenSession("ses_like", []string{"/tmp"}, "real"); err != nil {
		t.Fatal(err)
	}
	if err := s.SetSessionTitle("ses_like", "Wildcard test"); err != nil {
		t.Fatal(err)
	}
	if _, err := s.Append("ses_like", []EventInput{
		{Type: "user/message", Time: 100, Data: map[string]any{"content": "progress 100% done foo_bar"}},
		{Type: "user/message", Time: 200, Data: map[string]any{"content": "progress 1000 done fooxbar"}},
		{Type: "assistant/message", Time: 300, Data: map[string]any{"text": "部署API ready"}},
		{Type: "assistant/message", Time: 400, Data: map[string]any{"text": "İstanbul temperature 300K"}},
	}); err != nil {
		t.Fatal(err)
	}
	for _, tc := range []struct {
		query string
		want  []int
	}{
		{"100%", []int{0}},
		{"foo_bar", []int{0}},
		{"部署api", []int{2}},
		{"部署API", []int{2}},
	} {
		hits, err := s.SearchSessionMessages(tc.query, 10)
		if err != nil {
			t.Fatalf("search %q: %v", tc.query, err)
		}
		if len(hits) != len(tc.want) {
			t.Fatalf("search %q hits=%+v want seqs=%v", tc.query, hits, tc.want)
		}
		for i, seq := range tc.want {
			if hits[i].Seq != seq {
				t.Fatalf("search %q hit[%d].Seq=%d want %d", tc.query, i, hits[i].Seq, seq)
			}
		}
	}
	if start, end, ok := findQueryMatch("İstanbul", "i"); !ok || start != 0 || end != 1 {
		t.Fatalf("findQueryMatch Turkish I = (%d,%d,%v)", start, end, ok)
	}
	if start, end, ok := findQueryMatch("300K", "k"); !ok || start != 3 || end != 4 {
		t.Fatalf("findQueryMatch Kelvin sign = (%d,%d,%v)", start, end, ok)
	}
}

func BenchmarkSearchSessionMessagesPageLargeHistory(b *testing.B) {
	s, err := Open(":memory:")
	if err != nil {
		b.Fatal(err)
	}
	defer s.Close()
	const sid = "ses_search_large"
	if _, err := s.OpenSession(sid, []string{"/tmp"}, "real"); err != nil {
		b.Fatal(err)
	}
	base := strings.Repeat("lorem ipsum dolor sit amet ", 32)
	const total = 10000
	inputs := make([]EventInput, 0, total)
	for i := 0; i < total; i++ {
		text := base + " filler"
		if i%100 == 0 {
			text = base + " needle 部署"
		}
		inputs = append(inputs, EventInput{
			Type: "assistant/message",
			Time: int64(1000 + i),
			Data: map[string]any{
				"message": map[string]any{
					"content": []any{map[string]any{"type": "text", "text": text}},
				},
			},
		})
	}
	if _, err := s.Append(sid, inputs); err != nil {
		b.Fatal(err)
	}
	for _, tc := range []struct {
		name  string
		query string
	}{
		{"ascii", "needle"},
		{"cjk", "部署"},
	} {
		b.Run(tc.name, func(b *testing.B) {
			b.ReportAllocs()
			b.ResetTimer()
			for i := 0; i < b.N; i++ {
				if _, err := s.SearchSessionMessagesPage(tc.query, SearchSessionOptions{Limit: 20}); err != nil {
					b.Fatal(err)
				}
			}
		})
	}
}
