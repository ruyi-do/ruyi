package ehabi

import (
	"compress/gzip"
	"context"
	"errors"
	"net"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"
	"time"
)

type stubFetchResolver struct {
	ips  []net.IPAddr
	err  error
	host map[string][]net.IPAddr
}

func (r stubFetchResolver) LookupIPAddr(_ context.Context, host string) ([]net.IPAddr, error) {
	if r.err != nil {
		return nil, r.err
	}
	if r.host != nil {
		if ips, ok := r.host[host]; ok {
			return ips, nil
		}
	}
	return r.ips, nil
}

func publicFetchResolver() stubFetchResolver {
	return stubFetchResolver{ips: []net.IPAddr{{IP: net.ParseIP("93.184.216.34")}}}
}

func newFetchTestClient(t *testing.T, handler http.Handler, resolver webFetchResolver) (*webFetchClient, string) {
	t.Helper()
	srv := httptest.NewServer(handler)
	t.Cleanup(srv.Close)
	parsed, err := url.Parse(srv.URL)
	if err != nil {
		t.Fatalf("parse test server url: %v", err)
	}
	client := newWebFetchClient(resolver, func(ctx context.Context, network, _ string) (net.Conn, error) {
		return (&net.Dialer{Timeout: 2 * time.Second}).DialContext(ctx, network, parsed.Host)
	})
	client.timeout = 2 * time.Second
	client.maxBytes = 4096
	return client, "http://public.test:" + parsed.Port()
}

func requireWebFetchCode(t *testing.T, err error, want string) {
	t.Helper()
	if err == nil {
		t.Fatalf("expected error %s, got nil", want)
	}
	var wfe *webFetchError
	if !errors.As(err, &wfe) {
		t.Fatalf("expected webFetchError %s, got %T: %v", want, err, err)
	}
	if wfe.Code != want {
		t.Fatalf("expected code %s, got %s (%v)", want, wfe.Code, err)
	}
}

func TestCanonicalFetchURL(t *testing.T) {
	valid := map[string]string{
		"HTTP://Example.COM:80":                 "http://example.com/",
		"https://Example.com:443/a?b=1#frag":    "https://example.com/a?b=1",
		"http://example.com:8080/x/../y%20z":    "http://example.com:8080/x/../y%20z",
		"https://example.com/path?q=a%2Fb":      "https://example.com/path?q=a%2Fb",
		"http://[2001:4860:4860::8888]:80/test": "http://[2001:4860:4860::8888]/test",
	}
	for raw, want := range valid {
		got, _, err := canonicalFetchURL(raw)
		if err != nil {
			t.Errorf("canonicalFetchURL(%q) error: %v", raw, err)
			continue
		}
		if got != want {
			t.Errorf("canonicalFetchURL(%q) = %q, want %q", raw, got, want)
		}
	}
	invalid := []string{
		"", "example.com", "ftp://example.com/", "file:///etc/passwd", "javascript:alert(1)",
		"http://user:example@example.com/", "http://example.com./", "http://localhost./",
		"http://[fe80::1%25eth0]/", "http://example.com/a b", "http://example.com/" + strings.Repeat("a", MaxWebFetchURLBytes),
	}
	for _, raw := range invalid {
		if _, _, err := canonicalFetchURL(raw); err == nil {
			t.Errorf("canonicalFetchURL(%q) expected error", raw)
		}
	}
}

func TestWebFetchBlocksNonPublicHosts(t *testing.T) {
	blocked := []string{
		"127.0.0.1", "::1", "10.0.0.1", "172.16.0.1", "192.168.1.1", "169.254.169.254",
		"100.64.0.1", "fc00::1", "fe80::1", "::ffff:127.0.0.1", "0.0.0.1", "192.0.2.10",
		"198.51.100.10", "203.0.113.10", "240.0.0.1", "2001:db8::1",
	}
	for _, addr := range blocked {
		resolver := stubFetchResolver{ips: []net.IPAddr{{IP: net.ParseIP(addr)}}}
		dialed := false
		client := newWebFetchClient(resolver, func(context.Context, string, string) (net.Conn, error) {
			dialed = true
			return nil, errors.New("dial must not run")
		})
		_, err := client.fetch(context.Background(), "http://public.test/")
		requireWebFetchCode(t, err, "BLOCKED_HOST")
		if dialed {
			t.Errorf("blocked address %s still dialed", addr)
		}
	}
}

func TestWebFetchRejectsObfuscatedAndMixedHosts(t *testing.T) {
	cases := []struct {
		url   string
		code  string
		hosts map[string][]net.IPAddr
	}{
		{url: "http://127.0.0.1/", code: "BLOCKED_HOST"},
		{url: "http://localhost/", code: "BLOCKED_HOST"},
		{url: "http://2130706433/", code: "BLOCKED_HOST", hosts: map[string][]net.IPAddr{"2130706433": {{IP: net.ParseIP("127.0.0.1")}}}},
		{url: "http://0x7f000001/", code: "BLOCKED_HOST", hosts: map[string][]net.IPAddr{"0x7f000001": {{IP: net.ParseIP("127.0.0.1")}}}},
		{url: "http://0177.0.0.1/", code: "BLOCKED_HOST", hosts: map[string][]net.IPAddr{"0177.0.0.1": {{IP: net.ParseIP("127.0.0.1")}}}},
		{url: "http://[::ffff:127.0.0.1]/", code: "BLOCKED_HOST"},
		{url: "http://[fe80::1%25eth0]/", code: "INVALID_URL"},
		{url: "http://localhost./", code: "INVALID_URL"},
		{url: "http://mixed.test/", code: "BLOCKED_HOST", hosts: map[string][]net.IPAddr{"mixed.test": {{IP: net.ParseIP("93.184.216.34")}, {IP: net.ParseIP("10.0.0.1")}}}},
	}
	for _, tc := range cases {
		resolver := stubFetchResolver{ips: []net.IPAddr{{IP: net.ParseIP("127.0.0.1")}}, host: tc.hosts}
		client := newWebFetchClient(resolver, func(context.Context, string, string) (net.Conn, error) {
			t.Fatalf("dial must not run for %s", tc.url)
			return nil, nil
		})
		_, err := client.fetch(context.Background(), tc.url)
		requireWebFetchCode(t, err, tc.code)
	}
}

func TestWebFetchFetchesAndExtractsHTML(t *testing.T) {
	mux := http.NewServeMux()
	mux.HandleFunc("/page", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		_, _ = w.Write([]byte(`<!doctype html><html><head><title>Demo &amp; Test</title><style>.x{color:red}</style><script>alert("secret")</script></head><body><!-- hidden --><h1>Hello &amp; World</h1><p>One <b>two</b></p><noscript>Turn JS on</noscript></body></html>`))
	})
	client, base := newFetchTestClient(t, mux, publicFetchResolver())
	res, err := client.fetch(context.Background(), base+"/page#frag")
	if err != nil {
		t.Fatalf("fetch: %v", err)
	}
	if res.URL != base+"/page" {
		t.Errorf("final URL = %q, want %q", res.URL, base+"/page")
	}
	if res.Status != 200 || res.ContentType != "text/html" {
		t.Errorf("status/contentType = %d/%q", res.Status, res.ContentType)
	}
	for _, want := range []string{"Demo & Test", "Hello & World", "One two"} {
		if !strings.Contains(res.Content, want) {
			t.Errorf("content missing %q: %q", want, res.Content)
		}
	}
	for _, secret := range []string{"alert", ".x{color:red}", "hidden", "Turn JS on"} {
		if strings.Contains(res.Content, secret) {
			t.Errorf("content leaked %q: %q", secret, res.Content)
		}
	}
}

func TestWebFetchRejectsUnsupportedContentType(t *testing.T) {
	mux := http.NewServeMux()
	mux.HandleFunc("/bin", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/octet-stream")
		_, _ = w.Write([]byte{0x00, 0x01, 0x02})
	})
	client, base := newFetchTestClient(t, mux, publicFetchResolver())
	_, err := client.fetch(context.Background(), base+"/bin")
	requireWebFetchCode(t, err, "UNSUPPORTED_CONTENT_TYPE")
}

func TestWebFetchSameOriginRedirectAllowed(t *testing.T) {
	mux := http.NewServeMux()
	mux.HandleFunc("/a", func(w http.ResponseWriter, r *http.Request) { http.Redirect(w, r, "/b", http.StatusFound) })
	mux.HandleFunc("/b", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "text/plain; charset=utf-8")
		_, _ = w.Write([]byte("final body"))
	})
	client, base := newFetchTestClient(t, mux, publicFetchResolver())
	res, err := client.fetch(context.Background(), base+"/a")
	if err != nil {
		t.Fatalf("fetch: %v", err)
	}
	if res.Content != "final body" || res.URL != base+"/b" {
		t.Fatalf("unexpected result: %+v", res)
	}
}

func TestWebFetchCrossOriginRedirectRejected(t *testing.T) {
	var otherHits int
	other := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		otherHits++
		_, _ = w.Write([]byte("secret"))
	}))
	defer other.Close()
	mux := http.NewServeMux()
	mux.HandleFunc("/a", func(w http.ResponseWriter, r *http.Request) {
		http.Redirect(w, r, other.URL+"/secret", http.StatusFound)
	})
	client, base := newFetchTestClient(t, mux, publicFetchResolver())
	_, err := client.fetch(context.Background(), base+"/a")
	requireWebFetchCode(t, err, "REDIRECT_NOT_ALLOWED")
	if otherHits != 0 {
		t.Fatalf("cross-origin redirect target was requested %d times", otherHits)
	}
}

func TestWebFetchRedirectLoopRejected(t *testing.T) {
	mux := http.NewServeMux()
	mux.HandleFunc("/loop", func(w http.ResponseWriter, r *http.Request) { http.Redirect(w, r, "/loop", http.StatusFound) })
	client, base := newFetchTestClient(t, mux, publicFetchResolver())
	_, err := client.fetch(context.Background(), base+"/loop")
	requireWebFetchCode(t, err, "REDIRECT_NOT_ALLOWED")
}

func TestWebFetchTimeout(t *testing.T) {
	mux := http.NewServeMux()
	mux.HandleFunc("/slow", func(w http.ResponseWriter, r *http.Request) {
		time.Sleep(200 * time.Millisecond)
		w.Header().Set("Content-Type", "text/plain")
		_, _ = w.Write([]byte("late"))
	})
	client, base := newFetchTestClient(t, mux, publicFetchResolver())
	client.timeout = 40 * time.Millisecond
	_, err := client.fetch(context.Background(), base+"/slow")
	requireWebFetchCode(t, err, "WEBFETCH_TIMEOUT")
}

func TestWebFetchTruncatesAndHandlesGzip(t *testing.T) {
	mux := http.NewServeMux()
	mux.HandleFunc("/big", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "text/plain")
		_, _ = w.Write([]byte(strings.Repeat("a", 10000)))
	})
	mux.HandleFunc("/gzip", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "text/plain")
		w.Header().Set("Content-Encoding", "gzip")
		gz := gzip.NewWriter(w)
		_, _ = gz.Write([]byte(strings.Repeat("b", 10000)))
		_ = gz.Close()
	})
	client, base := newFetchTestClient(t, mux, publicFetchResolver())
	client.maxBytes = 1024
	for _, path := range []string{"/big", "/gzip"} {
		res, err := client.fetch(context.Background(), base+path)
		if err != nil {
			t.Fatalf("fetch %s: %v", path, err)
		}
		if !res.Truncated {
			t.Errorf("%s: expected truncated=true", path)
		}
		if len(res.Content) != 1024 {
			t.Errorf("%s: content length = %d, want 1024", path, len(res.Content))
		}
	}
}

func TestExtractHTMLTextMalformedInput(t *testing.T) {
	cases := []string{"", "<", "<div", "<!-- unclosed", "<script>never closed", "<p>text &amp; more</p>", "<DIV class='a>b'>Hi</DIV>"}
	for _, input := range cases {
		_ = extractHTMLText(input)
	}
	if got := extractHTMLText("<div class='a>b'>Hi &amp; bye</div>"); got != "Hi & bye" {
		t.Errorf("quoted attribute extraction = %q", got)
	}
	if got := extractHTMLText("<P>  Hello&nbsp;&nbsp;世界  </P>\n\n  <div>\tfoo\r\nbar</div><SCRIPT>x()</SCRIPT>"); got != "Hello 世界\nfoo\nbar" {
		t.Errorf("whitespace/entity collapse = %q", got)
	}
}

func TestWebFetchBlocksMetadataHostByName(t *testing.T) {
	if err := validateWebFetchHost(context.Background(), publicFetchResolver(), "metadata.google.internal"); err == nil {
		t.Fatal("expected metadata.google.internal host blocked even if resolver returns public IP")
	}
	if err := validateWebFetchSavedRule("http://metadata.google.internal/*"); err == nil {
		t.Fatal("expected metadata.google.internal savedRule rejected")
	}
}

func BenchmarkExtractHTMLText1MiB(b *testing.B) {
	unit := []byte("<html><body><h1>Demo</h1><p>Hello &amp; world with some text.</p><script>ignored()</script></body></html>")
	input := make([]byte, 0, 1<<20)
	for len(input) < 1<<20 {
		input = append(input, unit...)
	}
	input = input[:1<<20]
	b.ReportAllocs()
	b.SetBytes(int64(len(input)))
	b.ResetTimer()
	for i := 0; i < b.N; i++ {
		_ = extractHTMLText(string(input))
	}
}
