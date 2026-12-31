package ehabi

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"html"
	"net/url"
	"regexp"
	"strings"
	"time"

	"ruyi.local/host/capability"
)

const (
	DefaultWebSearchEndpoint  = "https://html.duckduckgo.com/html/?q={query}"
	MaxWebSearchQueryBytes    = 512
	DefaultWebSearchResults   = 5
	MaxWebSearchResults       = 10
	MaxWebSearchBytes         = 1 << 20
	webSearchTimeout          = 20 * time.Second
	webSearchSimulatedContent = "simulated websearch: no network request was made for "
)

type webSearchResult struct {
	Title   string `json:"title"`
	URL     string `json:"url"`
	Snippet string `json:"snippet"`
}

type webSearchParams struct {
	Op         string            `json:"op"`
	Query      string            `json:"query"`
	MaxResults *int              `json:"maxResults"`
	CallID     string            `json:"callId"`
	Token      *capability.Token `json:"token"`
}

var (
	webSearchAnchorOpenRe = regexp.MustCompile(`(?is)<a\b[^>]*>`)
	webSearchHrefRe       = regexp.MustCompile(`(?is)\bhref\s*=\s*(?:"([^"]*)"|'([^']*)')`)
	webSearchClassRe      = regexp.MustCompile(`(?is)\bclass\s*=\s*(?:"([^"]*)"|'([^']*)')`)
	webSearchCloseARe     = regexp.MustCompile(`(?is)</a\s*>`)
	webSearchCloseDivRe   = regexp.MustCompile(`(?is)</div\s*>`)
	webSearchTagRe        = regexp.MustCompile(`(?s)<[^>]*>`)
)

func webSearchURL(template, query string) (string, error) {
	template = strings.TrimSpace(template)
	if template == "" {
		template = DefaultWebSearchEndpoint
	}
	if !strings.Contains(template, "{query}") {
		return "", fmt.Errorf("webSearchEndpoint must contain {query}")
	}
	return strings.ReplaceAll(template, "{query}", url.QueryEscape(query)), nil
}

func webSearchAttr(re *regexp.Regexp, tag string) string {
	m := re.FindStringSubmatch(tag)
	if len(m) == 0 {
		return ""
	}
	if m[1] != "" {
		return m[1]
	}
	if len(m) > 2 {
		return m[2]
	}
	return ""
}

func webSearchHasClass(classAttr, want string) bool {
	for _, token := range strings.Fields(classAttr) {
		if token == want {
			return true
		}
	}
	return false
}

func webSearchTagName(tag string) string {
	s := strings.TrimSpace(strings.TrimPrefix(tag, "<"))
	i := 0
	for i < len(s) {
		c := s[i]
		if (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '-' {
			i++
			continue
		}
		break
	}
	return strings.ToLower(s[:i])
}

func cleanWebSearchText(raw string) string {
	text := webSearchTagRe.ReplaceAllString(raw, " ")
	text = html.UnescapeString(text)
	return strings.Join(strings.Fields(text), " ")
}

func resolveWebSearchResultURL(raw string) string {
	raw = strings.TrimSpace(html.UnescapeString(raw))
	if raw == "" {
		return ""
	}
	if strings.HasPrefix(raw, "//") {
		raw = "https:" + raw
	} else if strings.HasPrefix(raw, "/") {
		raw = "https://duckduckgo.com" + raw
	}
	u, err := url.Parse(raw)
	if err != nil {
		return ""
	}
	scheme := strings.ToLower(u.Scheme)
	if scheme != "http" && scheme != "https" || u.Host == "" {
		return ""
	}
	host := strings.ToLower(u.Hostname())
	if host == "duckduckgo.com" || strings.HasSuffix(host, ".duckduckgo.com") {
		if u.Path == "/l/" || u.Path == "/l" {
			target := strings.TrimSpace(u.Query().Get("uddg"))
			if target == "" {
				return ""
			}
			tu, err := url.Parse(target)
			if err != nil {
				return ""
			}
			ts := strings.ToLower(tu.Scheme)
			if (ts != "http" && ts != "https") || tu.Host == "" {
				return ""
			}
			return tu.String()
		}
	}
	return u.String()
}

func findWebSearchSnippet(htmlText string, start, limit int) string {
	if start < 0 || limit <= start || limit > len(htmlText) {
		return ""
	}
	region := htmlText[start:limit]
	idx := strings.Index(region, "result__snippet")
	for idx >= 0 {
		classPos := start + idx
		lt := strings.LastIndex(htmlText[start:classPos], "<")
		if lt < 0 {
			return ""
		}
		openStart := start + lt
		gtRel := strings.Index(htmlText[classPos:limit], ">")
		if gtRel < 0 {
			return ""
		}
		openEnd := classPos + gtRel
		tag := htmlText[openStart : openEnd+1]
		if webSearchHasClass(webSearchAttr(webSearchClassRe, tag), "result__snippet") {
			name := webSearchTagName(tag)
			closeStart := -1
			switch name {
			case "a":
				if loc := webSearchCloseARe.FindStringIndex(htmlText[openEnd+1 : limit]); loc != nil {
					closeStart = openEnd + 1 + loc[0]
				}
			case "div":
				if loc := webSearchCloseDivRe.FindStringIndex(htmlText[openEnd+1 : limit]); loc != nil {
					closeStart = openEnd + 1 + loc[0]
				}
			}
			if closeStart < 0 {
				closeStart = limit
			}
			return cleanWebSearchText(htmlText[openEnd+1 : closeStart])
		}
		next := strings.Index(region[idx+1:], "result__snippet")
		if next < 0 {
			return ""
		}
		idx = idx + 1 + next
	}
	return ""
}

func parseWebSearchResults(htmlText string, maxResults int) []webSearchResult {
	results := make([]webSearchResult, 0)
	if maxResults <= 0 {
		return results
	}
	locs := webSearchAnchorOpenRe.FindAllStringIndex(htmlText, -1)
	type anchor struct {
		openStart int
		openEnd   int
		href      string
	}
	anchors := make([]anchor, 0)
	for _, loc := range locs {
		tag := htmlText[loc[0]:loc[1]]
		if !webSearchHasClass(webSearchAttr(webSearchClassRe, tag), "result__a") {
			continue
		}
		href := html.UnescapeString(webSearchAttr(webSearchHrefRe, tag))
		anchors = append(anchors, anchor{openStart: loc[0], openEnd: loc[1], href: href})
	}
	for i, a := range anchors {
		if len(results) >= maxResults {
			break
		}
		limit := len(htmlText)
		if i+1 < len(anchors) {
			limit = anchors[i+1].openStart
		}
		closeLoc := webSearchCloseARe.FindStringIndex(htmlText[a.openEnd:limit])
		if closeLoc == nil {
			continue
		}
		titleEnd := a.openEnd + closeLoc[0]
		title := cleanWebSearchText(htmlText[a.openEnd:titleEnd])
		if title == "" {
			continue
		}
		link := resolveWebSearchResultURL(a.href)
		if link == "" {
			continue
		}
		snippet := findWebSearchSnippet(htmlText, a.openEnd+closeLoc[1], limit)
		results = append(results, webSearchResult{Title: title, URL: link, Snippet: snippet})
	}
	return results
}

func formatWebSearchResults(results []webSearchResult) string {
	if len(results) == 0 {
		return "No results found."
	}
	var b strings.Builder
	for i, r := range results {
		fmt.Fprintf(&b, "%d. %s\n   %s\n", i+1, r.Title, r.URL)
		if r.Snippet != "" {
			fmt.Fprintf(&b, "   %s\n", r.Snippet)
		}
	}
	return strings.TrimRight(b.String(), "\n")
}

func (s *Server) handleWebSearch(id json.RawMessage, rawParams json.RawMessage, sessionID, key string) *rpcResponse {
	fail := func(code, message string) *rpcResponse {
		return okResp(id, map[string]any{"ok": false, "error": map[string]string{"code": code, "message": message}})
	}
	if s.mode == ModeReplay {
		if rec, ok := s.fixtures.GetEffect(key); ok {
			return okResp(id, rec)
		}
		return okResp(id, map[string]any{"ok": false, "error": map[string]string{"code": "REPLAY_MISMATCH", "message": "no recorded fs.read websearch outcome"}})
	}
	if !s.webfetchEnabled {
		return fail("WEBFETCH_DISABLED", "websearch is disabled; set enableWebfetch: true in ruyi.json or start ruyi-host with --enable-webfetch")
	}
	var p webSearchParams
	if err := json.Unmarshal(rawParams, &p); err != nil {
		return fail("INVALID_ARGS", "websearch requires query and optional maxResults")
	}
	query := strings.TrimSpace(p.Query)
	if query == "" || len(query) > MaxWebSearchQueryBytes {
		return fail("INVALID_ARGS", "websearch requires a non-empty query of at most 512 bytes")
	}
	maxResults := DefaultWebSearchResults
	if p.MaxResults != nil {
		if *p.MaxResults < 1 || *p.MaxResults > MaxWebSearchResults {
			return fail("INVALID_ARGS", "websearch maxResults must be between 1 and 10")
		}
		maxResults = *p.MaxResults
	}
	digest, _, _, _ := s.foldedPolicy(sessionID)
	if err := s.verifier.VerifyAndConsume(capability.Expectation{
		SessionID: sessionID, EffectKind: "NetFetch", Op: "search", Resource: "search:" + query, Write: true, PolicyDigest: digest,
	}, p.Token); err != nil {
		return fail("CAPABILITY_DENIED", capabilityErrorMessage(err))
	}
	if s.mode == ModeDryRun {
		res := map[string]any{
			"ok": true, "simulated": true, "query": query,
			"results": []webSearchResult{}, "count": 0,
			"content": webSearchSimulatedContent + query,
		}
		s.fixtures.RecordEffect(key, res)
		return okResp(id, res)
	}
	endpoint, err := webSearchURL(s.webSearchEndpoint, query)
	if err != nil {
		return fail("SEARCH_FAILED", err.Error())
	}
	client := newWebFetchClient(s.webFetchResolver, s.webFetchDial)
	client.maxBytes = MaxWebSearchBytes
	client.timeout = webSearchTimeout
	result, err := client.fetchHTML(context.Background(), endpoint)
	if err != nil {
		var wfe *webFetchError
		if errors.As(err, &wfe) {
			return fail("SEARCH_FAILED", wfe.Message)
		}
		return fail("SEARCH_FAILED", err.Error())
	}
	if result.Status < 200 || result.Status >= 300 {
		return fail("SEARCH_FAILED", fmt.Sprintf("search endpoint returned status %d", result.Status))
	}
	results := parseWebSearchResults(result.Content, maxResults)
	res := map[string]any{
		"ok": true, "query": query, "results": results, "count": len(results),
		"content": formatWebSearchResults(results),
	}
	if result.Truncated {
		res["truncated"] = true
	}
	s.fixtures.RecordEffect(key, res)
	return okResp(id, res)
}
