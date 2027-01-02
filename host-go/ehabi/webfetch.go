package ehabi

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"html"
	"io"
	"mime"
	"net"
	"net/http"
	"net/netip"
	"net/url"
	"strings"
	"time"
	"unicode"
	"unicode/utf8"

	"ruyi.local/host/capability"
)

const (
	MaxWebFetchURLBytes  = 2048
	MaxWebFetchBytes     = 1 << 20
	MaxWebFetchRedirects = 3
	webFetchTimeout      = 20 * time.Second
)

type webFetchError struct {
	Code    string
	Message string
}

func (e *webFetchError) Error() string {
	return e.Code + ": " + e.Message
}

func newWebFetchError(code, format string, args ...any) error {
	return &webFetchError{Code: code, Message: fmt.Sprintf(format, args...)}
}

type webFetchResolver interface {
	LookupIPAddr(ctx context.Context, host string) ([]net.IPAddr, error)
}

type webFetchDialFunc func(ctx context.Context, network, addr string) (net.Conn, error)

type webFetchResult struct {
	URL         string
	Status      int
	ContentType string
	Content     string
	Size        int
	Truncated   bool
}

type webFetchClient struct {
	resolver webFetchResolver
	dial     webFetchDialFunc
	timeout  time.Duration
	maxBytes int64
}

func newWebFetchClient(resolver webFetchResolver, dial webFetchDialFunc) *webFetchClient {
	if resolver == nil {
		resolver = net.DefaultResolver
	}
	if dial == nil {
		dial = safeWebFetchDialer(resolver, &net.Dialer{Timeout: 10 * time.Second})
	}
	return &webFetchClient{
		resolver: resolver,
		dial:     dial,
		timeout:  webFetchTimeout,
		maxBytes: MaxWebFetchBytes,
	}
}

var blockedWebFetchPrefixes = []netip.Prefix{
	netip.MustParsePrefix("0.0.0.0/8"),
	netip.MustParsePrefix("100.64.0.0/10"),
	netip.MustParsePrefix("192.0.0.0/24"),
	netip.MustParsePrefix("192.0.2.0/24"),
	netip.MustParsePrefix("198.18.0.0/15"),
	netip.MustParsePrefix("198.51.100.0/24"),
	netip.MustParsePrefix("203.0.113.0/24"),
	netip.MustParsePrefix("240.0.0.0/4"),
	netip.MustParsePrefix("2001:db8::/32"),
}

func isBlockedWebFetchIP(addr netip.Addr) bool {
	if !addr.IsValid() {
		return true
	}
	addr = addr.Unmap()
	if addr.IsLoopback() || addr.IsPrivate() || addr.IsLinkLocalUnicast() || addr.IsLinkLocalMulticast() ||
		addr.IsMulticast() || addr.IsUnspecified() || addr.IsInterfaceLocalMulticast() {
		return true
	}
	for _, prefix := range blockedWebFetchPrefixes {
		if prefix.Contains(addr) {
			return true
		}
	}
	return false
}

func canonicalFetchURL(raw string) (string, *url.URL, error) {
	raw = strings.TrimSpace(raw)
	if raw == "" || len(raw) > MaxWebFetchURLBytes {
		return "", nil, newWebFetchError("INVALID_URL", "url is empty or exceeds %d bytes", MaxWebFetchURLBytes)
	}
	if strings.ContainsAny(raw, " \t\r\n") {
		return "", nil, newWebFetchError("INVALID_URL", "url must not contain raw whitespace")
	}
	u, err := url.Parse(raw)
	if err != nil {
		return "", nil, newWebFetchError("INVALID_URL", "cannot parse url")
	}
	if u.Opaque != "" || u.Scheme == "" || u.Host == "" {
		return "", nil, newWebFetchError("INVALID_URL", "url must be absolute")
	}
	scheme := strings.ToLower(u.Scheme)
	if scheme != "http" && scheme != "https" {
		return "", nil, newWebFetchError("INVALID_URL", "only http and https are allowed")
	}
	if u.User != nil {
		return "", nil, newWebFetchError("INVALID_URL", "url must not contain userinfo")
	}
	host := strings.ToLower(u.Hostname())
	if host == "" || strings.HasSuffix(host, ".") {
		return "", nil, newWebFetchError("INVALID_URL", "url host is invalid")
	}
	if strings.Contains(host, "%") {
		return "", nil, newWebFetchError("INVALID_URL", "url host must not contain a zone")
	}
	if strings.Contains(host, ":") {
		if _, err := netip.ParseAddr(host); err != nil {
			return "", nil, newWebFetchError("INVALID_URL", "invalid IPv6 host")
		}
	}
	port := u.Port()
	if (scheme == "http" && port == "80") || (scheme == "https" && port == "443") {
		port = ""
	}
	hostPort := host
	if strings.Contains(host, ":") {
		hostPort = "[" + host + "]"
	}
	if port != "" {
		hostPort = net.JoinHostPort(host, port)
	}
	path := u.EscapedPath()
	if path == "" {
		path = "/"
	}
	if !strings.HasPrefix(path, "/") {
		return "", nil, newWebFetchError("INVALID_URL", "url path is invalid")
	}
	canonical := scheme + "://" + hostPort + path
	if u.RawQuery != "" {
		canonical += "?" + u.RawQuery
	}
	if strings.ContainsAny(canonical, " \t\r\n") {
		return "", nil, newWebFetchError("INVALID_URL", "url must not contain raw whitespace")
	}
	return canonical, &url.URL{Scheme: scheme, Host: hostPort, Path: path, RawQuery: u.RawQuery}, nil
}

func originOf(u *url.URL) string {
	scheme := strings.ToLower(u.Scheme)
	host := strings.ToLower(u.Hostname())
	port := u.Port()
	if (scheme == "http" && port == "80") || (scheme == "https" && port == "443") {
		port = ""
	}
	if strings.Contains(host, ":") {
		host = "[" + host + "]"
	}
	if port != "" {
		return scheme + "://" + net.JoinHostPort(strings.Trim(host, "[]"), port)
	}
	return scheme + "://" + host
}

func isBlockedWebFetchHostname(host string) bool {
	return host == "" ||
		host == "localhost" ||
		host == "metadata.google.internal" ||
		strings.HasSuffix(host, ".localhost") ||
		strings.HasSuffix(host, ".local")
}

func validateWebFetchHost(ctx context.Context, resolver webFetchResolver, host string) error {
	host = strings.ToLower(host)
	if isBlockedWebFetchHostname(host) {
		return newWebFetchError("BLOCKED_HOST", "host %q is not a public host", host)
	}
	if ip, err := netip.ParseAddr(host); err == nil {
		if ip.Zone() != "" {
			return newWebFetchError("BLOCKED_HOST", "host %q must not contain a zone", host)
		}
		ip = ip.Unmap()
		if isBlockedWebFetchIP(ip) {
			return newWebFetchError("BLOCKED_HOST", "host %q resolves to a blocked address", host)
		}
		return nil
	}
	if resolver == nil {
		resolver = net.DefaultResolver
	}
	addrs, err := resolver.LookupIPAddr(ctx, host)
	if err != nil || len(addrs) == 0 {
		return newWebFetchError("BLOCKED_HOST", "host %q did not resolve", host)
	}
	for _, addr := range addrs {
		if addr.Zone != "" {
			return newWebFetchError("BLOCKED_HOST", "host %q resolved with a zone", host)
		}
		ip, ok := netip.AddrFromSlice(addr.IP)
		if !ok {
			return newWebFetchError("BLOCKED_HOST", "host %q returned an invalid address", host)
		}
		ip = ip.Unmap()
		if isBlockedWebFetchIP(ip) {
			return newWebFetchError("BLOCKED_HOST", "host %q resolves to blocked address %s", host, ip)
		}
	}
	return nil
}

func validateWebFetchSavedRule(resource string) error {
	if !strings.HasSuffix(resource, "/*") || strings.Count(resource, "*") != 1 {
		return fmt.Errorf("webfetch savedRule must be scheme://host[:port]/*")
	}
	base := strings.TrimSuffix(resource, "*")
	if strings.ContainsAny(base, "?#") {
		return fmt.Errorf("webfetch savedRule must not contain query or fragment")
	}
	canonical, u, err := canonicalFetchURL(base)
	if err != nil || canonical != base || u.Path != "/" || u.RawQuery != "" {
		return fmt.Errorf("webfetch savedRule must be a normalized origin pattern")
	}
	host := strings.ToLower(u.Hostname())
	if isBlockedWebFetchHostname(host) {
		return fmt.Errorf("webfetch savedRule host is not public")
	}
	if ip, err := netip.ParseAddr(host); err == nil {
		if ip.Zone() != "" || isBlockedWebFetchIP(ip.Unmap()) {
			return fmt.Errorf("webfetch savedRule host is not public")
		}
	}
	return nil
}

func safeWebFetchDialer(resolver webFetchResolver, dialer *net.Dialer) webFetchDialFunc {
	if resolver == nil {
		resolver = net.DefaultResolver
	}
	if dialer == nil {
		dialer = &net.Dialer{Timeout: 10 * time.Second}
	}
	return func(ctx context.Context, network, addr string) (net.Conn, error) {
		host, port, err := net.SplitHostPort(addr)
		if err != nil {
			return nil, newWebFetchError("INVALID_URL", "invalid dial address")
		}
		host = strings.ToLower(host)
		var ips []netip.Addr
		if ip, err := netip.ParseAddr(host); err == nil {
			if ip.Zone() != "" {
				return nil, newWebFetchError("BLOCKED_HOST", "dial host must not contain a zone")
			}
			ip = ip.Unmap()
			if isBlockedWebFetchIP(ip) {
				return nil, newWebFetchError("BLOCKED_HOST", "dial address %s is blocked", ip)
			}
			ips = append(ips, ip)
		} else {
			if err := validateWebFetchHost(ctx, resolver, host); err != nil {
				return nil, err
			}
			addrs, err := resolver.LookupIPAddr(ctx, host)
			if err != nil || len(addrs) == 0 {
				return nil, newWebFetchError("BLOCKED_HOST", "host %q did not resolve", host)
			}
			for _, addr := range addrs {
				if addr.Zone != "" {
					return nil, newWebFetchError("BLOCKED_HOST", "host %q resolved with a zone", host)
				}
				ip, ok := netip.AddrFromSlice(addr.IP)
				if !ok {
					return nil, newWebFetchError("BLOCKED_HOST", "host %q returned an invalid address", host)
				}
				ip = ip.Unmap()
				if isBlockedWebFetchIP(ip) {
					return nil, newWebFetchError("BLOCKED_HOST", "host %q resolves to blocked address %s", host, ip)
				}
				ips = append(ips, ip)
			}
		}
		var lastErr error
		for _, ip := range ips {
			conn, err := dialer.DialContext(ctx, network, net.JoinHostPort(ip.String(), port))
			if err == nil {
				return conn, nil
			}
			lastErr = err
		}
		if lastErr == nil {
			lastErr = errors.New("no address available")
		}
		return nil, newWebFetchError("WEBFETCH_FAILED", "dial failed: %v", lastErr)
	}
}

func allowedWebFetchContentType(header string) (string, bool) {
	mediaType, _, err := mime.ParseMediaType(header)
	if err != nil {
		return "", false
	}
	mediaType = strings.ToLower(mediaType)
	switch {
	case strings.HasPrefix(mediaType, "text/"):
		return mediaType, true
	case mediaType == "application/json", mediaType == "application/xml", mediaType == "application/javascript", mediaType == "application/ecmascript":
		return mediaType, true
	case strings.HasSuffix(mediaType, "+xml"):
		return mediaType, true
	default:
		return "", false
	}
}

func isWebFetchTimeout(err error) bool {
	if errors.Is(err, context.DeadlineExceeded) {
		return true
	}
	var netErr net.Error
	return errors.As(err, &netErr) && netErr.Timeout()
}

func (c *webFetchClient) newHTTPClient(resolver webFetchResolver, first *url.URL, timeout time.Duration) *http.Client {
	dial := c.dial
	if dial == nil {
		dial = safeWebFetchDialer(resolver, &net.Dialer{Timeout: 10 * time.Second})
	}
	transport := &http.Transport{
		Proxy:                 nil,
		DialContext:           func(ctx context.Context, network, addr string) (net.Conn, error) { return dial(ctx, network, addr) },
		TLSHandshakeTimeout:   10 * time.Second,
		ResponseHeaderTimeout: timeout,
		DisableKeepAlives:     true,
		ForceAttemptHTTP2:     false,
	}
	firstOrigin := originOf(first)
	return &http.Client{
		Transport: transport,
		Timeout:   timeout,
		CheckRedirect: func(req *http.Request, via []*http.Request) error {
			if len(via) > MaxWebFetchRedirects {
				return newWebFetchError("REDIRECT_NOT_ALLOWED", "too many redirects")
			}
			canonical, u, err := canonicalFetchURL(req.URL.String())
			if err != nil {
				return newWebFetchError("REDIRECT_NOT_ALLOWED", "invalid redirect target")
			}
			if originOf(u) != firstOrigin {
				return newWebFetchError("REDIRECT_NOT_ALLOWED", "cross-origin redirect to %s", canonical)
			}
			if err := validateWebFetchHost(req.Context(), resolver, u.Hostname()); err != nil {
				return newWebFetchError("REDIRECT_NOT_ALLOWED", "redirect target blocked")
			}
			return nil
		},
	}
}

func (c *webFetchClient) fetch(ctx context.Context, rawURL string) (webFetchResult, error) {
	return c.fetchWith(ctx, rawURL, true)
}

// fetchHTML fetches a URL and returns the raw body without extracting HTML text.
// It shares the same URL/host validation, timeout, redirect, and byte-cap rules as fetch.
func (c *webFetchClient) fetchHTML(ctx context.Context, rawURL string) (webFetchResult, error) {
	return c.fetchWith(ctx, rawURL, false)
}

func (c *webFetchClient) fetchWith(ctx context.Context, rawURL string, extractHTML bool) (webFetchResult, error) {
	resolver := c.resolver
	if resolver == nil {
		resolver = net.DefaultResolver
	}
	timeout := c.timeout
	if timeout <= 0 {
		timeout = webFetchTimeout
	}
	maxBytes := c.maxBytes
	if maxBytes <= 0 {
		maxBytes = MaxWebFetchBytes
	}
	canonical, first, err := canonicalFetchURL(rawURL)
	if err != nil {
		return webFetchResult{}, err
	}
	if err := validateWebFetchHost(ctx, resolver, first.Hostname()); err != nil {
		return webFetchResult{}, err
	}
	client := c.newHTTPClient(resolver, first, timeout)
	reqCtx, cancel := context.WithTimeout(ctx, timeout)
	defer cancel()
	req, err := http.NewRequestWithContext(reqCtx, http.MethodGet, canonical, nil)
	if err != nil {
		return webFetchResult{}, newWebFetchError("INVALID_URL", "cannot build request")
	}
	req.Header.Set("User-Agent", "ruyi-webfetch/1.0")
	req.Header.Set("Accept", "text/html,text/plain,application/json,application/xml,application/xhtml+xml;q=0.9,*/*;q=0.1")
	resp, err := client.Do(req)
	if err != nil {
		var wfe *webFetchError
		if errors.As(err, &wfe) {
			return webFetchResult{}, wfe
		}
		if isWebFetchTimeout(err) {
			return webFetchResult{}, newWebFetchError("WEBFETCH_TIMEOUT", "request timed out after %s", timeout)
		}
		return webFetchResult{}, newWebFetchError("WEBFETCH_FAILED", "request failed: %v", err)
	}
	defer resp.Body.Close()
	mediaType, ok := allowedWebFetchContentType(resp.Header.Get("Content-Type"))
	if !ok {
		return webFetchResult{}, newWebFetchError("UNSUPPORTED_CONTENT_TYPE", "content type %q is not textual", resp.Header.Get("Content-Type"))
	}
	body, err := io.ReadAll(io.LimitReader(resp.Body, maxBytes+1))
	if err != nil {
		if isWebFetchTimeout(err) {
			return webFetchResult{}, newWebFetchError("WEBFETCH_TIMEOUT", "response timed out after %s", timeout)
		}
		return webFetchResult{}, newWebFetchError("WEBFETCH_FAILED", "read failed: %v", err)
	}
	truncated := int64(len(body)) > maxBytes
	if truncated {
		body = body[:maxBytes]
	}
	text := string(body)
	if extractHTML && (mediaType == "text/html" || mediaType == "application/xhtml+xml") {
		text = extractHTMLText(text)
	} else {
		text = strings.ToValidUTF8(text, "\uFFFD")
	}
	finalURL := canonical
	if resp.Request != nil && resp.Request.URL != nil {
		if canonicalFinal, _, err := canonicalFetchURL(resp.Request.URL.String()); err == nil {
			finalURL = canonicalFinal
		}
	}
	return webFetchResult{
		URL:         finalURL,
		Status:      resp.StatusCode,
		ContentType: mediaType,
		Content:     text,
		Size:        len(body),
		Truncated:   truncated,
	}, nil
}

type webFetchParams struct {
	Op     string            `json:"op"`
	URL    string            `json:"url"`
	CallID string            `json:"callId"`
	Token  *capability.Token `json:"token"`
}

func (s *Server) handleWebFetch(id json.RawMessage, rawParams json.RawMessage, sessionID, key string) *rpcResponse {
	fail := func(code, message string) *rpcResponse {
		return okResp(id, map[string]any{"ok": false, "error": map[string]string{"code": code, "message": message}})
	}
	if s.mode == ModeReplay {
		if rec, ok := s.fixtures.GetEffect(key); ok {
			return okResp(id, rec)
		}
		return okResp(id, map[string]any{"ok": false, "error": map[string]string{"code": "REPLAY_MISMATCH", "message": "no recorded fs.read webfetch outcome"}})
	}
	if !s.webfetchEnabled {
		return fail("WEBFETCH_DISABLED", "webfetch is disabled; set enableWebfetch: true in ruyi.json or start ruyi-host with --enable-webfetch")
	}
	var p webFetchParams
	if err := json.Unmarshal(rawParams, &p); err != nil || p.URL == "" {
		return fail("INVALID_ARGS", "webfetch requires url")
	}
	canonical, _, err := canonicalFetchURL(p.URL)
	if err != nil {
		var wfe *webFetchError
		if errors.As(err, &wfe) {
			return fail(wfe.Code, wfe.Message)
		}
		return fail("INVALID_URL", err.Error())
	}
	digest, _, _, _ := s.foldedPolicy(sessionID)
	if err := s.verifier.VerifyAndConsume(capability.Expectation{
		SessionID: sessionID, EffectKind: "NetFetch", Op: "fetch", Resource: canonical, Write: true, PolicyDigest: digest,
	}, p.Token); err != nil {
		return fail("CAPABILITY_DENIED", capabilityErrorMessage(err))
	}
	if s.mode == ModeDryRun {
		res := map[string]any{
			"ok": true, "simulated": true, "url": canonical, "status": 0,
			"contentType": "", "content": "", "size": 0, "truncated": false,
		}
		s.fixtures.RecordEffect(key, res)
		return okResp(id, res)
	}
	client := newWebFetchClient(s.webFetchResolver, s.webFetchDial)
	result, err := client.fetch(context.Background(), canonical)
	if err != nil {
		var wfe *webFetchError
		if errors.As(err, &wfe) {
			return fail(wfe.Code, wfe.Message)
		}
		return fail("WEBFETCH_FAILED", err.Error())
	}
	res := map[string]any{
		"ok": true, "url": result.URL, "status": result.Status, "contentType": result.ContentType,
		"content": result.Content, "size": result.Size,
	}
	if result.Truncated {
		res["truncated"] = true
	}
	if s.blobs != nil {
		sr := MaybeSpill(s.blobs, result.Content, "webfetch")
		res["content"] = sr.Content
		if sr.Spilled {
			res["spilled"] = true
			res["blobHash"] = sr.BlobHash
		}
	}
	s.fixtures.RecordEffect(key, res)
	return okResp(id, res)
}

func asciiLowerByte(b byte) byte {
	if b >= 'A' && b <= 'Z' {
		return b + ('a' - 'A')
	}
	return b
}

func isHTMLSpace(b byte) bool {
	return b == ' ' || b == '\t' || b == '\n' || b == '\r' || b == '\f'
}

func findTagEnd(s string, start int) int {
	var quote byte
	for i := start; i < len(s); i++ {
		c := s[i]
		if quote != 0 {
			if c == quote {
				quote = 0
			}
			continue
		}
		if c == '\'' || c == '"' {
			quote = c
			continue
		}
		if c == '>' {
			return i
		}
	}
	return -1
}

func tagName(s string) string {
	i := 0
	for i < len(s) && isHTMLSpace(s[i]) {
		i++
	}
	start := i
	hasUpper := false
	for i < len(s) {
		c := s[i]
		if isHTMLSpace(c) || c == '/' || c == '>' {
			break
		}
		if c >= 'A' && c <= 'Z' {
			hasUpper = true
		}
		i++
	}
	if start == i {
		return ""
	}
	if !hasUpper {
		return s[start:i]
	}
	var b strings.Builder
	b.Grow(i - start)
	for j := start; j < i; j++ {
		b.WriteByte(asciiLowerByte(s[j]))
	}
	return b.String()
}

func skipRawElement(s string, pos int, name string) int {
	for i := pos; i < len(s); {
		rel := strings.IndexByte(s[i:], '<')
		if rel < 0 {
			return len(s)
		}
		i += rel
		if i+1 >= len(s) || s[i+1] != '/' {
			i++
			continue
		}
		j := i + 2
		k := 0
		for k < len(name) && j+k < len(s) && asciiLowerByte(s[j+k]) == name[k] {
			k++
		}
		if k != len(name) {
			i++
			continue
		}
		after := j + len(name)
		if after < len(s) && !isHTMLSpace(s[after]) && s[after] != '>' {
			i++
			continue
		}
		gt := strings.IndexByte(s[after:], '>')
		if gt < 0 {
			return len(s)
		}
		return after + gt + 1
	}
	return len(s)
}

func isHTMLBlockTag(name string) bool {
	switch name {
	case "p", "div", "br", "li", "tr", "td", "th", "table", "section", "article", "header", "footer",
		"h1", "h2", "h3", "h4", "h5", "h6", "pre", "blockquote", "ul", "ol", "hr", "title":
		return true
	}
	return false
}

func collapseHTMLWhitespace(s string) string {
	var out strings.Builder
	out.Grow(len(s))
	lineHasContent := false
	pendingSpace := false
	hasOutput := false
	for i := 0; i < len(s); {
		c := s[i]
		if c == '\n' {
			lineHasContent = false
			pendingSpace = false
			i++
			continue
		}
		if c < utf8.RuneSelf {
			if c == ' ' || c == '\t' || c == '\r' || c == '\f' || c == '\v' {
				if lineHasContent {
					pendingSpace = true
				}
				i++
				continue
			}
			if !lineHasContent && hasOutput {
				out.WriteByte('\n')
			} else if pendingSpace {
				out.WriteByte(' ')
			}
			out.WriteByte(c)
			lineHasContent = true
			pendingSpace = false
			hasOutput = true
			i++
			continue
		}
		r, size := utf8.DecodeRuneInString(s[i:])
		if unicode.IsSpace(r) {
			if lineHasContent {
				pendingSpace = true
			}
			i += size
			continue
		}
		if !lineHasContent && hasOutput {
			out.WriteByte('\n')
		} else if pendingSpace {
			out.WriteByte(' ')
		}
		out.WriteString(s[i : i+size])
		lineHasContent = true
		pendingSpace = false
		hasOutput = true
		i += size
	}
	return out.String()
}

func extractHTMLText(input string) string {
	var b strings.Builder
	b.Grow(len(input)/2 + 1)
	i := 0
	for i < len(input) {
		if input[i] != '<' {
			next := strings.IndexByte(input[i:], '<')
			if next < 0 {
				b.WriteString(input[i:])
				break
			}
			b.WriteString(input[i : i+next])
			i += next
			continue
		}
		if strings.HasPrefix(input[i:], "<!--") {
			end := strings.Index(input[i+4:], "-->")
			if end < 0 {
				break
			}
			i += 4 + end + 3
			continue
		}
		end := findTagEnd(input, i+1)
		if end < 0 {
			break
		}
		tag := strings.TrimSpace(input[i+1 : end])
		i = end + 1
		if tag == "" {
			continue
		}
		closing := strings.HasPrefix(tag, "/")
		body := tag
		if closing {
			body = tag[1:]
		}
		name := tagName(body)
		if name == "" {
			continue
		}
		if !closing && (name == "script" || name == "style" || name == "noscript" || name == "template") {
			i = skipRawElement(input, i, name)
			continue
		}
		if isHTMLBlockTag(name) {
			b.WriteByte('\n')
		}
	}
	text := b.String()
	if strings.IndexByte(text, '&') >= 0 {
		text = html.UnescapeString(text)
	}
	return collapseHTMLWhitespace(text)
}
