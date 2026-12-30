package ehabi

import (
	"context"
	"encoding/json"
	"fmt"
	"net"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"
	"time"

	"ruyi.local/host/capability"
)

const webSearchHTMLFixture = `<html><body>
<div class="result results_links results_links_deep web-result">
  <div class="links_main links_deep result__body">
    <h2 class="result__title">
      <a rel="nofollow" class="result__a" href="//duckduckgo.com/l/?uddg=https%3A%2F%2Fexample.com%2Falpha%3Fx%3D1%26y%3D2&amp;rut=abc">Alpha &amp; Beta</a>
    </h2>
    <a class="result__snippet" href="//duckduckgo.com/l/?uddg=https%3A%2F%2Fexample.com%2Falpha%3Fx%3D1%26y%3D2">First <b>snippet</b> text</a>
  </div>
</div>
<div class="result results_links">
  <h2 class="result__title"><a class="result__a" href="https://second.example/page">Second Result</a></h2>
  <div class="result__snippet">Second snippet &amp; more</div>
</div>
<div class="result results_links">
  <h2 class="result__title"><a class="result__a" href="/l/?uddg=https%3A%2F%2Fthird.example%2Fpath">Third</a></h2>
  <a class="result__snippet">Third snippet</a>
</div>
</body></html>`

type webSearchResponse struct {
	OK        bool              `json:"ok"`
	Query     string            `json:"query"`
	Results   []webSearchResult `json:"results"`
	Content   string            `json:"content"`
	Count     int               `json:"count"`
	Simulated bool              `json:"simulated"`
	Truncated bool              `json:"truncated"`
	Error     *struct {
		Code    string `json:"code"`
		Message string `json:"message"`
	} `json:"error"`
}

func decodeWebSearchResponse(t *testing.T, m map[string]any) webSearchResponse {
	t.Helper()
	raw, err := json.Marshal(m)
	if err != nil {
		t.Fatalf("marshal response: %v", err)
	}
	var out webSearchResponse
	if err := json.Unmarshal(raw, &out); err != nil {
		t.Fatalf("unmarshal response: %v", err)
	}
	return out
}

func newNetSearchToken(sessionID, digest, capID, query string) *capability.Token {
	now := time.Now().UnixMilli()
	return &capability.Token{
		CapID: capID, SessionID: sessionID, Turn: 1, Step: 1,
		EffectKind: "NetFetch", Ops: []string{"search"}, Resources: []string{"search:" + query},
		Write: true, Preset: "build", PolicyDigest: digest, IssuedAt: now, ExpiresAt: now + 60000,
	}
}

func buildWebSearchRequest(t *testing.T, id int, query string, maxResults *int, tok *capability.Token) []byte {
	t.Helper()
	params := map[string]any{"op": "websearch", "query": query, "callId": "call_search"}
	if maxResults != nil {
		params["maxResults"] = *maxResults
	}
	if tok != nil {
		params["token"] = tok
	}
	raw, err := json.Marshal(map[string]any{"jsonrpc": "2.0", "id": id, "method": "fs.read", "params": params})
	if err != nil {
		t.Fatalf("marshal request: %v", err)
	}
	return raw
}

func newWebSearchTestServer(t *testing.T, handler http.Handler, mode string, enabled bool, fixtures *FixtureStore) (*Server, *httptest.Server, *int) {
	t.Helper()
	hits := 0
	wrapped := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		hits++
		handler.ServeHTTP(w, r)
	})
	httpSrv := httptest.NewServer(wrapped)
	t.Cleanup(httpSrv.Close)
	parsed, err := url.Parse(httpSrv.URL)
	if err != nil {
		t.Fatalf("parse httptest url: %v", err)
	}
	srv := NewServer(Options{
		WorkspaceRoots:  []string{t.TempDir()},
		Mode:            mode,
		Fixtures:        fixtures,
		WebfetchEnabled: enabled,
	})
	srv.webSearchEndpoint = "http://public.test:" + parsed.Port() + "/search?q={query}"
	srv.webFetchResolver = publicFetchResolver()
	srv.webFetchDial = func(ctx context.Context, network, _ string) (net.Conn, error) {
		return (&net.Dialer{Timeout: 2 * time.Second}).DialContext(ctx, network, parsed.Host)
	}
	return srv, httpSrv, &hits
}

func webSearchResultMap(t *testing.T, srv *Server, raw []byte) map[string]any {
	t.Helper()
	resp := srv.Handle(context.Background(), raw)
	m, ok := resp.Result.(map[string]any)
	if !ok {
		t.Fatalf("unexpected response: %+v", resp)
	}
	return m
}

func intPtr(v int) *int { return &v }

func TestWebSearchHandlerParsesResultsAndCaps(t *testing.T) {
	var lastQuery string
	handler := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		lastQuery = r.URL.Query().Get("q")
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		_, _ = w.Write([]byte(webSearchHTMLFixture))
	})
	srv, _, hits := newWebSearchTestServer(t, handler, ModeReal, true, NewFixtureStore())
	sessionID := "ses_search_parse"
	digest := initWebFetchTestSession(t, srv, sessionID)

	req := buildWebSearchRequest(t, 2, "golang net/http?", nil, newNetSearchToken(sessionID, digest, "cap_search_default", "golang net/http?"))
	res := decodeWebSearchResponse(t, webSearchResultMap(t, srv, req))
	if !res.OK || res.Count != 3 || len(res.Results) != 3 {
		t.Fatalf("unexpected search result: %+v", res)
	}
	if lastQuery != "golang net/http?" {
		t.Fatalf("endpoint received q=%q, want encoded query decoded to %q", lastQuery, "golang net/http?")
	}
	if res.Query != "golang net/http?" {
		t.Fatalf("query echo = %q", res.Query)
	}
	want := []webSearchResult{
		{Title: "Alpha & Beta", URL: "https://example.com/alpha?x=1&y=2", Snippet: "First snippet text"},
		{Title: "Second Result", URL: "https://second.example/page", Snippet: "Second snippet & more"},
		{Title: "Third", URL: "https://third.example/path", Snippet: "Third snippet"},
	}
	for i := range want {
		if res.Results[i] != want[i] {
			t.Errorf("result[%d] = %+v, want %+v", i, res.Results[i], want[i])
		}
	}
	wantContent := "1. Alpha & Beta\n   https://example.com/alpha?x=1&y=2\n   First snippet text\n" +
		"2. Second Result\n   https://second.example/page\n   Second snippet & more\n" +
		"3. Third\n   https://third.example/path\n   Third snippet"
	if res.Content != wantContent {
		t.Errorf("content = %q, want %q", res.Content, wantContent)
	}

	// Leading/trailing whitespace is trimmed for the query, token resource, and response.
	trimmed := decodeWebSearchResponse(t, webSearchResultMap(t, srv,
		buildWebSearchRequest(t, 3, "  golang  ", nil, newNetSearchToken(sessionID, digest, "cap_search_trim", "golang"))))
	if !trimmed.OK || trimmed.Query != "golang" || lastQuery != "golang" {
		t.Fatalf("trimmed query not applied: %+v last=%q", trimmed, lastQuery)
	}

	// maxResults caps the parsed result list and formatted content.
	capped := decodeWebSearchResponse(t, webSearchResultMap(t, srv,
		buildWebSearchRequest(t, 4, "golang", intPtr(1), newNetSearchToken(sessionID, digest, "cap_search_one", "golang"))))
	if !capped.OK || capped.Count != 1 || len(capped.Results) != 1 || strings.Contains(capped.Content, "Second Result") {
		t.Fatalf("maxResults=1 not respected: %+v", capped)
	}
	ten := decodeWebSearchResponse(t, webSearchResultMap(t, srv,
		buildWebSearchRequest(t, 5, "golang", intPtr(10), newNetSearchToken(sessionID, digest, "cap_search_ten", "golang"))))
	if !ten.OK || ten.Count != 3 {
		t.Fatalf("maxResults=10 unexpected: %+v", ten)
	}
	if *hits != 4 {
		t.Fatalf("endpoint hits = %d, want 4", *hits)
	}
}

func TestWebSearchHandlerInvalidArgs(t *testing.T) {
	handler := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		_, _ = w.Write([]byte(webSearchHTMLFixture))
	})
	srv, _, hits := newWebSearchTestServer(t, handler, ModeReal, true, NewFixtureStore())
	sessionID := "ses_search_args"
	digest := initWebFetchTestSession(t, srv, sessionID)

	cases := []struct {
		name  string
		query string
		max   *int
		token string
	}{
		{name: "empty query", query: "", token: ""},
		{name: "blank query", query: "   ", token: "   "},
		{name: "too long", query: strings.Repeat("a", MaxWebSearchQueryBytes+1), token: strings.Repeat("a", MaxWebSearchQueryBytes+1)},
		{name: "zero max", query: "ok", max: intPtr(0), token: "ok"},
		{name: "too many max", query: "ok", max: intPtr(11), token: "ok"},
	}
	for i, tc := range cases {
		req := buildWebSearchRequest(t, 10+i, tc.query, tc.max, newNetSearchToken(sessionID, digest, fmt.Sprintf("cap_bad_%d", i), tc.token))
		res := decodeWebSearchResponse(t, webSearchResultMap(t, srv, req))
		if res.OK || res.Error == nil || res.Error.Code != "INVALID_ARGS" {
			t.Errorf("%s: expected INVALID_ARGS, got %+v", tc.name, res)
		}
	}
	// Non-integer maxResults is rejected too.
	badType := mustJSON(t, map[string]any{
		"jsonrpc": "2.0", "id": 30, "method": "fs.read",
		"params": map[string]any{"op": "websearch", "query": "ok", "maxResults": "5",
			"token": newNetSearchToken(sessionID, digest, "cap_bad_type", "ok")},
	})
	if res := decodeWebSearchResponse(t, webSearchResultMap(t, srv, badType)); res.OK || res.Error == nil || res.Error.Code != "INVALID_ARGS" {
		t.Fatalf("expected INVALID_ARGS for string maxResults, got %+v", res)
	}
	if *hits != 0 {
		t.Fatalf("invalid args reached the network: hits=%d", *hits)
	}

	// Exactly 512 bytes is still allowed.
	limit := strings.Repeat("a", MaxWebSearchQueryBytes)
	res := decodeWebSearchResponse(t, webSearchResultMap(t, srv,
		buildWebSearchRequest(t, 31, limit, nil, newNetSearchToken(sessionID, digest, "cap_search_512", limit))))
	if !res.OK || res.Query != limit {
		t.Fatalf("512-byte query rejected: ok=%v err=%+v", res.OK, res.Error)
	}
}

func TestWebSearchHandlerTokenAndEnableGate(t *testing.T) {
	handler := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		_, _ = w.Write([]byte(webSearchHTMLFixture))
	})
	sessionID := "ses_search_gate"

	disabled, _, disabledHits := newWebSearchTestServer(t, handler, ModeReal, false, NewFixtureStore())
	disabledDigest := initWebFetchTestSession(t, disabled, sessionID)
	gateReq := buildWebSearchRequest(t, 2, "query", nil, newNetSearchToken(sessionID, disabledDigest, "cap_search_dis", "query"))
	if res := decodeWebSearchResponse(t, webSearchResultMap(t, disabled, gateReq)); res.OK || res.Error == nil || res.Error.Code != "WEBFETCH_DISABLED" {
		t.Fatalf("expected WEBFETCH_DISABLED, got %+v", res)
	}
	if *disabledHits != 0 {
		t.Fatalf("disabled websearch reached network: hits=%d", *disabledHits)
	}

	srv, _, hits := newWebSearchTestServer(t, handler, ModeReal, true, NewFixtureStore())
	digest := initWebFetchTestSession(t, srv, sessionID)

	// Missing token.
	if res := decodeWebSearchResponse(t, webSearchResultMap(t, srv, buildWebSearchRequest(t, 3, "query", nil, nil))); res.OK || res.Error == nil || res.Error.Code != "CAPABILITY_DENIED" {
		t.Fatalf("expected CAPABILITY_DENIED without token, got %+v", res)
	}

	// Valid single-use token succeeds once, then replay is denied.
	validReq := buildWebSearchRequest(t, 4, "query", nil, newNetSearchToken(sessionID, digest, "cap_search_ok", "query"))
	if res := decodeWebSearchResponse(t, webSearchResultMap(t, srv, validReq)); !res.OK {
		t.Fatalf("valid token failed: %+v", res)
	}
	if res := decodeWebSearchResponse(t, webSearchResultMap(t, srv, validReq)); res.OK || res.Error == nil || res.Error.Code != "CAPABILITY_DENIED" {
		t.Fatalf("expected CAPABILITY_DENIED on token replay, got %+v", res)
	}

	// Wrong resource.
	wrongResource := buildWebSearchRequest(t, 5, "query", nil, newNetSearchToken(sessionID, digest, "cap_search_wrongres", "other"))
	if res := decodeWebSearchResponse(t, webSearchResultMap(t, srv, wrongResource)); res.OK || res.Error == nil || res.Error.Code != "CAPABILITY_DENIED" {
		t.Fatalf("expected CAPABILITY_DENIED for wrong resource, got %+v", res)
	}

	// Wrong op.
	wrongOp := newNetSearchToken(sessionID, digest, "cap_search_wrongop", "query")
	wrongOp.Ops = []string{"fetch"}
	if res := decodeWebSearchResponse(t, webSearchResultMap(t, srv, buildWebSearchRequest(t, 6, "query", nil, wrongOp))); res.OK || res.Error == nil || res.Error.Code != "CAPABILITY_DENIED" {
		t.Fatalf("expected CAPABILITY_DENIED for wrong op, got %+v", res)
	}

	// Wrong effect kind.
	wrongKind := newNetSearchToken(sessionID, digest, "cap_search_wrongkind", "query")
	wrongKind.EffectKind = "FsRead"
	wrongKind.Write = false
	if res := decodeWebSearchResponse(t, webSearchResultMap(t, srv, buildWebSearchRequest(t, 7, "query", nil, wrongKind))); res.OK || res.Error == nil || res.Error.Code != "CAPABILITY_DENIED" {
		t.Fatalf("expected CAPABILITY_DENIED for wrong effect kind, got %+v", res)
	}
	if *hits != 1 {
		t.Fatalf("only the one valid search should hit the endpoint, hits=%d", *hits)
	}
}

func TestWebSearchHandlerDryRunAndReplay(t *testing.T) {
	handler := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		_, _ = w.Write([]byte(webSearchHTMLFixture))
	})
	sessionID := "ses_search_modes"
	fixtures := NewFixtureStore()
	dry, _, dryHits := newWebSearchTestServer(t, handler, ModeDryRun, true, fixtures)
	digest := initWebFetchTestSession(t, dry, sessionID)
	req := buildWebSearchRequest(t, 2, "dry run query", nil, newNetSearchToken(sessionID, digest, "cap_search_dry", "dry run query"))
	res := decodeWebSearchResponse(t, webSearchResultMap(t, dry, req))
	if !res.OK || !res.Simulated || res.Count != 0 || len(res.Results) != 0 || !strings.Contains(res.Content, "simulated websearch") {
		t.Fatalf("dry-run should simulate with empty results, got %+v", res)
	}
	if *dryHits != 0 {
		t.Fatalf("dry-run hit the network: %d", *dryHits)
	}
	// DryRun still verifies the token.
	bad := buildWebSearchRequest(t, 3, "dry run query", nil, newNetSearchToken(sessionID, digest, "cap_search_dry_bad", "other"))
	if r := decodeWebSearchResponse(t, webSearchResultMap(t, dry, bad)); r.OK || r.Error == nil || r.Error.Code != "CAPABILITY_DENIED" {
		t.Fatalf("dry-run must verify token, got %+v", r)
	}

	rep, _, repHits := newWebSearchTestServer(t, handler, ModeReplay, true, fixtures)
	initWebFetchTestSession(t, rep, sessionID)
	replayed := decodeWebSearchResponse(t, webSearchResultMap(t, rep, req))
	if !replayed.OK || !replayed.Simulated || *repHits != 0 {
		t.Fatalf("replay should use dry-run fixture, got %+v hits=%d", replayed, *repHits)
	}
	missing := buildWebSearchRequest(t, 4, "different", nil, newNetSearchToken(sessionID, digest, "cap_search_rep_miss", "different"))
	if r := decodeWebSearchResponse(t, webSearchResultMap(t, rep, missing)); r.OK || r.Error == nil || r.Error.Code != "REPLAY_MISMATCH" {
		t.Fatalf("expected REPLAY_MISMATCH, got %+v", r)
	}

	// A Real search records its fixture and Replay serves it without network.
	realFixtures := NewFixtureStore()
	realSrv, _, realHits := newWebSearchTestServer(t, handler, ModeReal, true, realFixtures)
	realDigest := initWebFetchTestSession(t, realSrv, "ses_search_record")
	realReq := buildWebSearchRequest(t, 5, "record me", intPtr(2), newNetSearchToken("ses_search_record", realDigest, "cap_search_record", "record me"))
	recorded := decodeWebSearchResponse(t, webSearchResultMap(t, realSrv, realReq))
	if !recorded.OK || recorded.Count != 2 || *realHits != 1 {
		t.Fatalf("real recording failed: %+v hits=%d", recorded, *realHits)
	}
	replaySrv, _, replayHits := newWebSearchTestServer(t, handler, ModeReplay, true, realFixtures)
	initWebFetchTestSession(t, replaySrv, "ses_search_record")
	again := decodeWebSearchResponse(t, webSearchResultMap(t, replaySrv, realReq))
	if !again.OK || again.Count != 2 || len(again.Results) != 2 || *replayHits != 0 {
		t.Fatalf("replay of real fixture failed: %+v hits=%d", again, *replayHits)
	}
}

func TestWebSearchHandlerEmptyUnparseableAndFailures(t *testing.T) {
	sessionID := "ses_search_failures"
	for _, tc := range []struct{ name, body string }{
		{name: "empty page", body: "<html><body></body></html>"},
		{name: "no results", body: "<html><body><p>nothing here</p></body></html>"},
		{name: "unparseable", body: "not html at all <<< &&&"},
	} {
		t.Run(tc.name, func(t *testing.T) {
			handler := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				w.Header().Set("Content-Type", "text/html; charset=utf-8")
				_, _ = w.Write([]byte(tc.body))
			})
			srv, _, hits := newWebSearchTestServer(t, handler, ModeReal, true, NewFixtureStore())
			digest := initWebFetchTestSession(t, srv, sessionID)
			res := decodeWebSearchResponse(t, webSearchResultMap(t, srv,
				buildWebSearchRequest(t, 2, "query", nil, newNetSearchToken(sessionID, digest, "cap_search_empty", "query"))))
			if !res.OK || res.Count != 0 || len(res.Results) != 0 || res.Content != "No results found." || *hits != 1 {
				t.Fatalf("expected ok with empty results, got %+v hits=%d", res, *hits)
			}
		})
	}

	t.Run("http error status", func(t *testing.T) {
		handler := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			http.Error(w, "upstream down", http.StatusServiceUnavailable)
		})
		srv, _, _ := newWebSearchTestServer(t, handler, ModeReal, true, NewFixtureStore())
		digest := initWebFetchTestSession(t, srv, sessionID)
		res := decodeWebSearchResponse(t, webSearchResultMap(t, srv,
			buildWebSearchRequest(t, 3, "query", nil, newNetSearchToken(sessionID, digest, "cap_search_503", "query"))))
		if res.OK || res.Error == nil || res.Error.Code != "SEARCH_FAILED" || !strings.Contains(res.Error.Message, "503") {
			t.Fatalf("expected SEARCH_FAILED for non-2xx, got %+v", res)
		}
	})

	t.Run("invalid endpoint template", func(t *testing.T) {
		hits := 0
		handler := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			hits++
			w.Header().Set("Content-Type", "text/html; charset=utf-8")
			_, _ = w.Write([]byte(webSearchHTMLFixture))
		})
		srv, _, _ := newWebSearchTestServer(t, handler, ModeReal, true, NewFixtureStore())
		srv.webSearchEndpoint = "http://public.test/search"
		digest := initWebFetchTestSession(t, srv, sessionID)
		res := decodeWebSearchResponse(t, webSearchResultMap(t, srv,
			buildWebSearchRequest(t, 4, "query", nil, newNetSearchToken(sessionID, digest, "cap_search_badtpl", "query"))))
		if res.OK || res.Error == nil || res.Error.Code != "SEARCH_FAILED" || hits != 0 {
			t.Fatalf("expected SEARCH_FAILED without network for bad template, got %+v hits=%d", res, hits)
		}
	})

	t.Run("response size cap", func(t *testing.T) {
		body := webSearchHTMLFixture + strings.Repeat("x", MaxWebSearchBytes+128)
		handler := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			w.Header().Set("Content-Type", "text/html; charset=utf-8")
			_, _ = w.Write([]byte(body))
		})
		srv, _, _ := newWebSearchTestServer(t, handler, ModeReal, true, NewFixtureStore())
		digest := initWebFetchTestSession(t, srv, sessionID)
		res := decodeWebSearchResponse(t, webSearchResultMap(t, srv,
			buildWebSearchRequest(t, 5, "query", nil, newNetSearchToken(sessionID, digest, "cap_search_big", "query"))))
		if !res.OK || !res.Truncated || res.Count != 3 || len(res.Content) > 4096 {
			t.Fatalf("expected truncated parsed results, got ok=%v truncated=%v count=%d contentLen=%d", res.OK, res.Truncated, res.Count, len(res.Content))
		}
	})

	t.Run("ssrf boundary", func(t *testing.T) {
		handler := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			w.Header().Set("Content-Type", "text/html; charset=utf-8")
			_, _ = w.Write([]byte(webSearchHTMLFixture))
		})
		srv, _, _ := newWebSearchTestServer(t, handler, ModeReal, true, NewFixtureStore())
		dialed := false
		srv.webFetchResolver = stubFetchResolver{ips: []net.IPAddr{{IP: net.ParseIP("127.0.0.1")}}}
		srv.webFetchDial = func(context.Context, string, string) (net.Conn, error) {
			dialed = true
			return nil, fmt.Errorf("dial must not run")
		}
		digest := initWebFetchTestSession(t, srv, sessionID)
		res := decodeWebSearchResponse(t, webSearchResultMap(t, srv,
			buildWebSearchRequest(t, 6, "query", nil, newNetSearchToken(sessionID, digest, "cap_search_ssrf", "query"))))
		if res.OK || res.Error == nil || res.Error.Code != "SEARCH_FAILED" || dialed {
			t.Fatalf("expected SEARCH_FAILED without dial for blocked host, got %+v dialed=%v", res, dialed)
		}
	})
}

func TestWebSearchURLAndParserHeuristics(t *testing.T) {
	if got, err := webSearchURL("", "a b"); err != nil || got != "https://html.duckduckgo.com/html/?q=a+b" {
		t.Fatalf("default endpoint = %q err=%v", got, err)
	}
	if got, err := webSearchURL("https://search.example/find?q={query}&limit={query}", "x/y"); err != nil || !strings.Contains(got, "q=x%2Fy") || strings.Count(got, "x%2Fy") != 2 {
		t.Fatalf("custom endpoint = %q err=%v", got, err)
	}
	if _, err := webSearchURL("https://search.example/find", "x"); err == nil {
		t.Fatal("template without {query} must be rejected")
	}
	cases := map[string]string{
		"//duckduckgo.com/l/?uddg=https%3A%2F%2Fexample.com%2Fa%3Fb%3D1%26c%3D2": "https://example.com/a?b=1&c=2",
		"https://duckduckgo.com/l/?uddg=https%3A%2F%2Fexample.com%2F":            "https://example.com/",
		"/l/?uddg=https%3A%2F%2Fexample.com%2Fx":                                 "https://example.com/x",
		"https://direct.example/a?x=1&amp;y=2":                                   "https://direct.example/a?x=1&y=2",
		"javascript:alert(1)":                                                    "",
		"//duckduckgo.com/l/?uddg=javascript%3Aalert(1)":                         "",
		"//duckduckgo.com/l/":                                                    "",
	}
	for raw, want := range cases {
		if got := resolveWebSearchResultURL(raw); got != want {
			t.Errorf("resolveWebSearchResultURL(%q) = %q, want %q", raw, got, want)
		}
	}
	htmlText := `<a class="result__a" href='https://a.example/'>A <b>Title</b></a><div class="result__snippet">Snippet <i>one</i></div>
<a class="result__a" href="javascript:alert(1)">Bad</a><div class="result__snippet">skip</div>
<a class="result__a" href="https://b.example/">B</a><div class="result__snippet">  two &amp; three </div>`
	parsed := parseWebSearchResults(htmlText, 5)
	if len(parsed) != 2 || parsed[0].Title != "A Title" || parsed[0].Snippet != "Snippet one" || parsed[1].URL != "https://b.example/" || parsed[1].Snippet != "two & three" {
		t.Fatalf("unexpected parsed results: %+v", parsed)
	}
}

func TestWebSearchSavedRuleValidation(t *testing.T) {
	suggested := SavedRule{Action: "websearch", Resource: "websearch"}
	if err := validateSavedRule(suggested, "websearch", &suggested, nil); err != nil {
		t.Fatalf("valid websearch rule rejected: %v", err)
	}
	other := SavedRule{Action: "websearch", Resource: "https://example.com/*"}
	if err := validateSavedRule(other, "websearch", &suggested, nil); err == nil {
		t.Fatal("websearch savedRule with non-websearch resource accepted")
	}
	if err := validateSavedRule(suggested, "webfetch", &suggested, nil); err == nil {
		t.Fatal("websearch savedRule accepted for webfetch action")
	}
}
