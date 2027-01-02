package eventstore

import (
	"database/sql"
	"encoding/json"
	"errors"
	"sort"
	"strconv"
	"strings"
	"unicode/utf8"
)

const (
	// SearchDefaultLimit is used when SearchSessionMessages receives a non-positive limit.
	SearchDefaultLimit = 20
	// SearchMaxLimit caps the number of hits returned by SearchSessionMessages.
	SearchMaxLimit = 50
	// SearchMaxOffset caps pagination offsets accepted by search callers.
	SearchMaxOffset = 1000
	// SearchMaxQueryBytes is the maximum accepted query length after trimming whitespace.
	SearchMaxQueryBytes = 200
	// searchSnippetRunes bounds the plain-text snippet (excluding ellipses).
	searchSnippetRunes = 180
)

// ErrQueryTooLong is returned when a search query exceeds SearchMaxQueryBytes.
var ErrQueryTooLong = errors.New("SEARCH_QUERY_TOO_LONG")

// SessionSearchHit is one full-text message search result from the event log.
// Seq is the event sequence the hit is anchored to; it is -1 and Type/Role are
// empty when a session title matches but the session has no message events yet.
type SessionSearchHit struct {
	SessionID    string `json:"sessionId"`
	SessionTitle string `json:"sessionTitle"`
	Seq          int    `json:"seq"`
	Type         string `json:"type"`
	Role         string `json:"role,omitempty"`
	Snippet      string `json:"snippet"`
}

// SearchSessionOptions controls pagination and filtering for session search.
// Type is one of "", "all", "user", "assistant", "tool", or "title".
type SearchSessionOptions struct {
	Limit                  int
	Offset                 int
	Type                   string
	ExcludeSessionPrefixes []string
}

// SearchSessionPage is one page of session search hits.
type SearchSessionPage struct {
	Hits       []SessionSearchHit
	HasMore    bool
	NextOffset int
}

type foldedText struct {
	text   string
	origin []int // rune index in the original text for every rune in text
}

// foldForSearch lower-cases rune by rune while remembering each folded rune's
// original rune index. Per-rune folding keeps Unicode case mappings (for
// example İ) aligned with the snippet offsets in the original text.
func foldForSearch(s string) foldedText {
	var b strings.Builder
	b.Grow(len(s))
	origin := make([]int, 0, utf8.RuneCountInString(s))
	i := 0
	for _, r := range s {
		if r < utf8.RuneSelf {
			if r >= 'A' && r <= 'Z' {
				r += 'a' - 'A'
			}
			b.WriteByte(byte(r))
			origin = append(origin, i)
			i++
			continue
		}
		for _, lr := range strings.ToLower(string(r)) {
			b.WriteRune(lr)
			origin = append(origin, i)
		}
		i++
	}
	return foldedText{text: b.String(), origin: origin}
}

func isASCIIString(s string) bool {
	for i := 0; i < len(s); i++ {
		if s[i] >= utf8.RuneSelf {
			return false
		}
	}
	return true
}

// findASCIIQueryMatch locates an already lower-cased ASCII query inside text
// without allocating. It returns ok=false with fallback=true when text contains
// a non-ASCII rune whose lowercase form produces ASCII 'i' (İ, U+0130) or 'k'
// (K, U+212A) so the caller can defer to full Unicode folding without losing
// exactness.
func findASCIIQueryMatch(text, lowerQuery string) (startRune, endRune int, ok, fallback bool) {
	qLen := len(lowerQuery)
	if qLen == 0 || len(text) < qLen {
		return 0, 0, false, false
	}
	// Only İ (U+0130 -> "i\u0307") and K (U+212A -> "k") lower-case to ASCII.
	if strings.IndexByte(lowerQuery, 'i') >= 0 && strings.ContainsRune(text, '\u0130') {
		return 0, 0, false, true
	}
	if strings.IndexByte(lowerQuery, 'k') >= 0 && strings.ContainsRune(text, '\u212a') {
		return 0, 0, false, true
	}
	firstL := lowerQuery[0]
	firstU := firstL
	hasCase := firstL >= 'a' && firstL <= 'z'
	if hasCase {
		firstU = firstL - ('a' - 'A')
	}
	limit := len(text) - qLen + 1
	pos := 0
	for pos < limit {
		idx := strings.IndexByte(text[pos:limit], firstL)
		if hasCase {
			idxU := strings.IndexByte(text[pos:limit], firstU)
			if idxU >= 0 && (idx < 0 || idxU < idx) {
				idx = idxU
			}
		}
		if idx < 0 {
			return 0, 0, false, false
		}
		at := pos + idx
		match := true
		for j := 1; j < qLen; j++ {
			hc := text[at+j]
			if hc >= 'A' && hc <= 'Z' {
				hc += 'a' - 'A'
			}
			if hc != lowerQuery[j] {
				match = false
				break
			}
		}
		if match {
			start := utf8.RuneCountInString(text[:at])
			return start, start + qLen, true, false
		}
		pos = at + 1
	}
	return 0, 0, false, false
}

// findQueryMatch locates lowerQuery in text via Unicode-aware case folding and
// returns the matched rune range [start, end) in the original text.
func findQueryMatch(text, lowerQuery string) (int, int, bool) {
	if lowerQuery == "" || text == "" {
		return 0, 0, false
	}
	if isASCIIString(lowerQuery) {
		if start, end, ok, fallback := findASCIIQueryMatch(text, lowerQuery); !fallback {
			return start, end, ok
		}
	}
	// Case-neutral substring fast path (e.g. CJK) avoids building a folded
	// copy and origin map when the exact byte sequence is present.
	if !strings.ContainsAny(text, "\u0130\u212a") && !hasCaseFoldableASCII(lowerQuery) && !hasCasedNonASCII(lowerQuery) {
		idx := strings.Index(text, lowerQuery)
		if idx < 0 {
			return 0, 0, false
		}
		start := utf8.RuneCountInString(text[:idx])
		return start, start + utf8.RuneCountInString(lowerQuery), true
	}
	folded := foldForSearch(text)
	byteIdx := strings.Index(folded.text, lowerQuery)
	if byteIdx < 0 {
		return 0, 0, false
	}
	startFolded := utf8.RuneCountInString(folded.text[:byteIdx])
	matchRunes := utf8.RuneCountInString(lowerQuery)
	if startFolded < 0 || startFolded+matchRunes > len(folded.origin) {
		return 0, 0, false
	}
	start := folded.origin[startFolded]
	end := folded.origin[startFolded+matchRunes-1] + 1
	return start, end, true
}

func hasCaseFoldableASCII(s string) bool {
	for i := 0; i < len(s); i++ {
		c := s[i]
		if (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') {
			return true
		}
	}
	return false
}

func hasCasedNonASCII(s string) bool {
	for _, r := range s {
		if r < utf8.RuneSelf {
			continue
		}
		rs := string(r)
		if strings.ToLower(rs) != rs || strings.ToUpper(rs) != rs {
			return true
		}
	}
	return false
}

// buildSnippet returns at most searchSnippetRunes runes of collapsed plain text
// around [startRune, endRune), prefixed/suffixed with an ellipsis when clipped.
func buildSnippet(text string, startRune, endRune int) string {
	runes := []rune(text)
	n := len(runes)
	if startRune < 0 {
		startRune = 0
	}
	if startRune > n {
		startRune = n
	}
	if endRune < startRune {
		endRune = startRune
	}
	if endRune > n {
		endRune = n
	}
	matchLen := endRune - startRune
	var start, end int
	if matchLen >= searchSnippetRunes {
		start = startRune
		end = startRune + searchSnippetRunes
	} else {
		extra := searchSnippetRunes - matchLen
		before := extra / 2
		start = startRune - before
		end = endRune + (extra - before)
		if start < 0 {
			start = 0
		}
		if end > n {
			end = n
		}
		if end-start < searchSnippetRunes && end-start < n {
			if start == 0 {
				end = start + searchSnippetRunes
				if end > n {
					end = n
				}
			} else if end == n {
				start = end - searchSnippetRunes
				if start < 0 {
					start = 0
				}
			}
		}
	}
	if end < start {
		end = start
	}
	var b strings.Builder
	if start > 0 {
		b.WriteString("…")
	}
	b.WriteString(strings.Join(strings.Fields(string(runes[start:end])), " "))
	if end < n {
		b.WriteString("…")
	}
	return b.String()
}

func rawJSONString(raw json.RawMessage) (string, bool) {
	var s string
	if json.Unmarshal(raw, &s) != nil {
		return "", false
	}
	return s, true
}

// extractBlockText flattens message content (a string, an array of strings, or
// an array of content blocks with a text field) into plain text.
func extractBlockText(raw json.RawMessage) string {
	if len(raw) == 0 {
		return ""
	}
	if s, ok := rawJSONString(raw); ok {
		return strings.TrimSpace(s)
	}
	var items []json.RawMessage
	if json.Unmarshal(raw, &items) != nil {
		return ""
	}
	parts := make([]string, 0, len(items))
	for _, item := range items {
		if str, ok := rawJSONString(item); ok {
			if t := strings.TrimSpace(str); t != "" {
				parts = append(parts, t)
			}
			continue
		}
		var block struct {
			Type string `json:"type"`
			Text string `json:"text"`
		}
		if json.Unmarshal(item, &block) != nil {
			continue
		}
		switch block.Type {
		case "", "text", "output_text":
			if t := strings.TrimSpace(block.Text); t != "" {
				parts = append(parts, t)
			}
		}
	}
	return strings.Join(parts, "\n")
}

// messageTextFromPayload extracts human-readable text from a user/message,
// assistant/message, tool/result or tool/call payload. Embedded tool-call
// blocks inside assistant messages stay ignored because the kernel records
// executed calls as dedicated tool/call events, whose name and flattened
// arguments are searchable.
func messageTextFromPayload(eventType string, payload []byte) string {
	var data struct {
		Content      json.RawMessage `json:"content"`
		Text         string          `json:"text"`
		Message      json.RawMessage `json:"message"`
		Name         string          `json:"name"`
		ArgumentsRaw json.RawMessage `json:"argumentsRaw"`
		Arguments    json.RawMessage `json:"arguments"`
	}
	if err := json.Unmarshal(payload, &data); err != nil {
		return ""
	}
	parts := make([]string, 0, 4)
	add := func(s string) {
		if t := strings.TrimSpace(s); t != "" {
			parts = append(parts, t)
		}
	}
	switch eventType {
	case "user/message":
		add(extractBlockText(data.Content))
		add(data.Text)
	case "assistant/message", "tool/result":
		if len(data.Message) > 0 && string(data.Message) != "null" {
			if str, ok := rawJSONString(data.Message); ok {
				add(str)
			} else {
				var msg struct {
					Content json.RawMessage `json:"content"`
					Text    string          `json:"text"`
				}
				if json.Unmarshal(data.Message, &msg) == nil {
					add(extractBlockText(msg.Content))
					add(msg.Text)
				}
			}
		}
		add(extractBlockText(data.Content))
		add(data.Text)
	case "tool/call":
		add(data.Name)
		add(flattenToolArguments(data.ArgumentsRaw))
		add(flattenToolArguments(data.Arguments))
	}
	return strings.Join(parts, "\n")
}

func flattenJSONValue(value any, out *strings.Builder) {
	write := func(v string) {
		v = strings.TrimSpace(v)
		if v == "" {
			return
		}
		if out.Len() > 0 {
			out.WriteByte(' ')
		}
		out.WriteString(v)
	}
	switch typed := value.(type) {
	case string:
		write(typed)
	case float64:
		write(strconv.FormatFloat(typed, 'f', -1, 64))
	case bool:
		write(strconv.FormatBool(typed))
	case []any:
		for _, item := range typed {
			flattenJSONValue(item, out)
		}
	case map[string]any:
		keys := make([]string, 0, len(typed))
		for key := range typed {
			keys = append(keys, key)
		}
		sort.Strings(keys)
		for _, key := range keys {
			write(key)
			flattenJSONValue(typed[key], out)
		}
	}
}

// flattenToolArguments turns a tool call's JSON arguments (or a JSON-encoded
// argumentsRaw string) into plain, whitespace-collapsed text so snippets show
// commands and paths without raw JSON braces or escaped quotes.
func flattenToolArguments(raw json.RawMessage) string {
	if len(raw) == 0 || string(raw) == "null" {
		return ""
	}
	if encoded, ok := rawJSONString(raw); ok {
		trimmed := strings.TrimSpace(encoded)
		if strings.HasPrefix(trimmed, "{") || strings.HasPrefix(trimmed, "[") {
			var decoded any
			if json.Unmarshal([]byte(trimmed), &decoded) == nil {
				var out strings.Builder
				flattenJSONValue(decoded, &out)
				return out.String()
			}
		}
		return trimmed
	}
	var decoded any
	if json.Unmarshal(raw, &decoded) != nil {
		return ""
	}
	var out strings.Builder
	flattenJSONValue(decoded, &out)
	return out.String()
}

func searchRoleForType(eventType string) string {
	switch eventType {
	case "user/message":
		return "user"
	case "assistant/message":
		return "assistant"
	case "tool/result", "tool/call":
		return "tool"
	default:
		return ""
	}
}

func normalizeSearchLimit(limit int) int {
	if limit <= 0 {
		return SearchDefaultLimit
	}
	if limit > SearchMaxLimit {
		return SearchMaxLimit
	}
	return limit
}

type searchSessionInfo struct {
	id        string
	title     string
	updatedAt int64
}

// searchSessions loads stored session metadata only. Fallback titles for
// untitled sessions are resolved lazily for sessions that actually match, so
// a search over a large library does not read every session's first prompt.
func (s *Store) searchSessions() ([]searchSessionInfo, error) {
	rows, err := s.db.Query(`SELECT id, title, updated_at FROM session`)
	if err != nil {
		return nil, err
	}
	sessions := make([]searchSessionInfo, 0)
	for rows.Next() {
		var info searchSessionInfo
		if err := rows.Scan(&info.id, &info.title, &info.updatedAt); err != nil {
			_ = rows.Close()
			return nil, err
		}
		sessions = append(sessions, info)
	}
	if err := rows.Err(); err != nil {
		_ = rows.Close()
		return nil, err
	}
	if err := rows.Close(); err != nil {
		return nil, err
	}
	return sessions, nil
}

func searchDisplayTitle(s *Store, info searchSessionInfo, cache map[string]string) string {
	if title, ok := cache[info.id]; ok {
		return title
	}
	title := info.title
	if title == "" {
		title = s.firstPromptTitle(info.id)
	}
	cache[info.id] = title
	return title
}

// newestSearchableEvent returns the newest message event for a session, used to
// anchor session-title hits. ok is false when the session has no message events.
func (s *Store) newestSearchableEvent(sessionID string) (seq int, eventType string, t int64, ok bool, err error) {
	err = s.db.QueryRow(
		`SELECT seq, type, time FROM event WHERE session_id = ? AND type IN ('user/message', 'assistant/message', 'tool/result', 'tool/call') ORDER BY time DESC, seq DESC LIMIT 1`,
		sessionID,
	).Scan(&seq, &eventType, &t)
	if errors.Is(err, sql.ErrNoRows) {
		return 0, "", 0, false, nil
	}
	if err != nil {
		return 0, "", 0, false, err
	}
	return seq, eventType, t, true, nil
}

// payloadPrefilter returns a safe SQLite prefilter over payload_json for q.
// LIKE folds ASCII inline without allocating a lower-cased copy per row and
// matches case-neutral non-ASCII UTF-8 bytes verbatim without UTF-8 rune
// indexing (unlike instr()). Queries containing characters JSON may escape
// (quotes, backslash, control characters, <>&) or cased non-ASCII runes fall
// back to Go decoding so matching never produces false negatives.
func payloadPrefilter(q string) (string, string, bool) {
	hasWildcard := false
	for _, r := range q {
		if r < 0x20 || r == 0x7f || r >= utf8.RuneSelf {
			if r < 0x20 || r == 0x7f {
				return "", "", false
			}
			s := string(r)
			if strings.ToLower(s) != s || strings.ToUpper(s) != s {
				return "", "", false
			}
			continue
		}
		switch r {
		case '"', '\\', '<', '>', '&':
			return "", "", false
		case '%', '_':
			hasWildcard = true
		}
	}
	if !hasWildcard {
		return "e.payload_json LIKE ? ESCAPE '\\'", "%" + q + "%", true
	}
	var b strings.Builder
	b.Grow(len(q) + 6)
	b.WriteByte('%')
	for i := 0; i < len(q); i++ {
		c := q[i]
		if c == '%' || c == '_' {
			b.WriteByte('\\')
		}
		b.WriteByte(c)
	}
	b.WriteByte('%')
	return "e.payload_json LIKE ? ESCAPE '\\'", b.String(), true
}

type searchCandidate struct {
	hit  SessionSearchHit
	time int64
}

// SearchSessionMessages searches user/message, assistant/message, tool/result
// and tool/call (name plus flattened arguments) text plus session titles for
// query (case-insensitive substring).
// Hits are sorted newest first by event time desc, then seq desc, then session
// id asc, and cut to limit (default 20, clamped to 50). Whitespace-only queries
// return no hits; queries longer than 200 bytes return ErrQueryTooLong.
// Snippets are plain text around the match (about 160-200 characters, with
// ellipses) and never contain raw JSON payloads.
func (s *Store) SearchSessionMessages(query string, limit int) ([]SessionSearchHit, error) {
	page, err := s.SearchSessionMessagesPage(query, SearchSessionOptions{Limit: limit})
	if err != nil {
		return nil, err
	}
	return page.Hits, nil
}

// SearchSessionMessagesPage is the paginated, filterable form of
// SearchSessionMessages. Type "user" matches user/message, "assistant" matches
// assistant/message, "tool" matches tool/result and tool/call, and "title"
// matches only effective session titles; "" or "all" returns everything.
func (s *Store) SearchSessionMessagesPage(query string, opts SearchSessionOptions) (SearchSessionPage, error) {
	q := strings.TrimSpace(query)
	if q == "" {
		return SearchSessionPage{Hits: []SessionSearchHit{}}, nil
	}
	if len(q) > SearchMaxQueryBytes {
		return SearchSessionPage{}, ErrQueryTooLong
	}
	if !utf8.ValidString(q) {
		q = strings.TrimSpace(strings.ToValidUTF8(q, ""))
		if q == "" {
			return SearchSessionPage{Hits: []SessionSearchHit{}}, nil
		}
	}
	limit := normalizeSearchLimit(opts.Limit)
	offset := opts.Offset
	if offset < 0 {
		offset = 0
	}
	if offset > SearchMaxOffset {
		offset = SearchMaxOffset
	}
	filter := strings.ToLower(strings.TrimSpace(opts.Type))
	if filter == "all" {
		filter = ""
	}
	allowedTypes := map[string]bool{}
	switch filter {
	case "user":
		allowedTypes["user/message"] = true
	case "assistant":
		allowedTypes["assistant/message"] = true
	case "tool":
		allowedTypes["tool/result"] = true
		allowedTypes["tool/call"] = true
	case "title":
	case "":
	default:
		filter = ""
	}
	titleOnly := filter == "title"
	includeTitles := filter == "" || titleOnly
	if filter == "" {
		allowedTypes = nil
	}
	lowerQuery := foldForSearch(q).text
	queryRunes := utf8.RuneCountInString(lowerQuery)

	sessions, err := s.searchSessions()
	if err != nil {
		return SearchSessionPage{}, err
	}
	if len(opts.ExcludeSessionPrefixes) > 0 {
		filtered := sessions[:0]
		for _, info := range sessions {
			excluded := false
			for _, prefix := range opts.ExcludeSessionPrefixes {
				if prefix != "" && strings.HasPrefix(info.id, prefix) {
					excluded = true
					break
				}
			}
			if !excluded {
				filtered = append(filtered, info)
			}
		}
		sessions = filtered
	}
	sessionByID := make(map[string]searchSessionInfo, len(sessions))
	titleCache := make(map[string]string)
	titleHits := make([]searchCandidate, 0)
	titleMatchedSessions := 0
	for _, info := range sessions {
		sessionByID[info.id] = info
		if includeTitles {
			title := searchDisplayTitle(s, info, titleCache)
			start, _, ok := findQueryMatch(title, lowerQuery)
			if !ok {
				continue
			}
			titleMatchedSessions++
			seq, evType, evTime, hasEvent, err := s.newestSearchableEvent(info.id)
			if err != nil {
				return SearchSessionPage{}, err
			}
			if !hasEvent {
				seq = -1
				evType = ""
				evTime = info.updatedAt
			}
			titleHits = append(titleHits, searchCandidate{
				hit: SessionSearchHit{
					SessionID:    info.id,
					SessionTitle: title,
					Seq:          seq,
					Type:         evType,
					Role:         searchRoleForType(evType),
					Snippet:      buildSnippet(title, start, start+queryRunes),
				},
				time: evTime,
			})
		}
	}

	textHits := make([]searchCandidate, 0)
	if !titleOnly {
		maxTextHits := limit + offset + 1
		if filter == "" {
			maxTextHits += titleMatchedSessions
		}
		textHits, err = s.collectTextHits(lowerQuery, maxTextHits, allowedTypes)
		if err != nil {
			return SearchSessionPage{}, err
		}
	}

	byKey := make(map[string]searchCandidate, len(titleHits)+len(textHits))
	hitKey := func(h SessionSearchHit) string { return h.SessionID + "\x00" + strconv.Itoa(h.Seq) }
	for _, c := range titleHits {
		byKey[hitKey(c.hit)] = c
	}
	for _, c := range textHits {
		// When a title hit and a text hit anchor to the same event, keep the
		// richer text snippet.
		byKey[hitKey(c.hit)] = c
	}
	merged := make([]searchCandidate, 0, len(byKey))
	for _, c := range byKey {
		merged = append(merged, c)
	}
	sort.Slice(merged, func(i, j int) bool {
		if merged[i].time != merged[j].time {
			return merged[i].time > merged[j].time
		}
		if merged[i].hit.Seq != merged[j].hit.Seq {
			return merged[i].hit.Seq > merged[j].hit.Seq
		}
		return merged[i].hit.SessionID < merged[j].hit.SessionID
	})
	start := offset
	if start > len(merged) {
		start = len(merged)
	}
	end := start + limit
	if end > len(merged) {
		end = len(merged)
	}
	hits := make([]SessionSearchHit, end-start)
	for i, c := range merged[start:end] {
		hit := c.hit
		if info, ok := sessionByID[hit.SessionID]; ok {
			hit.SessionTitle = searchDisplayTitle(s, info, titleCache)
		}
		hits[i] = hit
	}
	return SearchSessionPage{Hits: hits, HasMore: len(merged) > end, NextOffset: end}, nil
}

// collectTextHits decodes candidate message payloads in newest-first order and
// returns at most maxHits exact text matches. ASCII and case-neutral Unicode
// queries are prefetched with LIKE ... ESCAPE '\' so SQLite filters inline
// without allocating lower-cased copies or decoding UTF-8 rune offsets; other
// queries scan message events so Unicode case folding and JSON escaping cannot
// hide a match.
func (s *Store) collectTextHits(lowerQuery string, maxHits int, allowedTypes map[string]bool) ([]searchCandidate, error) {
	if maxHits <= 0 {
		maxHits = SearchDefaultLimit
	}
	query := `SELECT e.session_id, e.seq, e.type, e.time, e.payload_json
		FROM event e
		WHERE e.type IN ('user/message', 'assistant/message', 'tool/result', 'tool/call')`
	var args []any
	if len(allowedTypes) > 0 {
		types := make([]string, 0, len(allowedTypes))
		for eventType := range allowedTypes {
			types = append(types, eventType)
		}
		sort.Strings(types)
		query += ` AND e.type IN (`
		for i, eventType := range types {
			if i > 0 {
				query += `, `
			}
			query += `?`
			args = append(args, eventType)
		}
		query += `)`
	}
	if expr, arg, ok := payloadPrefilter(lowerQuery); ok {
		query += ` AND ` + expr
		args = append(args, arg)
	}
	query += ` ORDER BY e.time DESC, e.seq DESC, e.session_id ASC`
	rows, err := s.db.Query(query, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	hits := make([]searchCandidate, 0, maxHits)
	var sessionID, evType, payload string
	var seq int
	var evTime int64
	dest := []any{&sessionID, &seq, &evType, &evTime, &payload}
	for rows.Next() {
		if err := rows.Scan(dest...); err != nil {
			return nil, err
		}
		text := messageTextFromPayload(evType, []byte(payload))
		start, end, ok := findQueryMatch(text, lowerQuery)
		if !ok {
			continue
		}
		hits = append(hits, searchCandidate{
			hit: SessionSearchHit{
				SessionID: sessionID,
				Seq:       seq,
				Type:      evType,
				Role:      searchRoleForType(evType),
				Snippet:   buildSnippet(text, start, end),
			},
			time: evTime,
		})
		if len(hits) >= maxHits {
			break
		}
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	return hits, nil
}
