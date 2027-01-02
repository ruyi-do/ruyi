package eventstore

import (
	"crypto/rand"
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"strings"
	"sync"
	"time"

	_ "modernc.org/sqlite"
)

const SessionFormatVersion = 1

var (
	ErrSessionExists   = errors.New("SESSION_EXISTS")
	ErrSessionNotFound = errors.New("SESSION_NOT_FOUND")
	ErrInputNotFound   = errors.New("INPUT_NOT_FOUND")
)

// SchemaSQL preserves the table & trigger layout of the archived Node reference host
// (archive/ts-host) so existing session databases remain readable by the Go host.
const SchemaSQL = `
CREATE TABLE IF NOT EXISTS session (
  id TEXT PRIMARY KEY,
  format_version INTEGER NOT NULL,
  header_json TEXT NOT NULL,
  workspace_roots_json TEXT NOT NULL,
  parent_id TEXT,
  archived_at INTEGER,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  title TEXT NOT NULL DEFAULT ''
);

CREATE TABLE IF NOT EXISTS event (
  session_id TEXT NOT NULL,
  seq INTEGER NOT NULL,
  type TEXT NOT NULL,
  time INTEGER NOT NULL,
  payload_json TEXT NOT NULL,
  ignorable INTEGER NOT NULL DEFAULT 0,
  surface_op_json TEXT,
  source_event_seqs_json TEXT,
  PRIMARY KEY (session_id, seq)
);

CREATE TABLE IF NOT EXISTS input (
  session_id TEXT NOT NULL,
  input_id TEXT PRIMARY KEY,
  delivery TEXT NOT NULL,
  kind TEXT NOT NULL,
  idempotency_key TEXT NOT NULL,
  content_json TEXT NOT NULL,
  source_json TEXT,
  status TEXT NOT NULL,
  admitted_at INTEGER NOT NULL,
  admitted_seq INTEGER,
  promoted_seq INTEGER,
  reason TEXT,
  UNIQUE (session_id, idempotency_key)
);

CREATE TABLE IF NOT EXISTS blob (
  hash TEXT PRIMARY KEY,
  size INTEGER NOT NULL,
  kind TEXT NOT NULL,
  created_at INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS blob_ref (
  hash TEXT NOT NULL,
  session_id TEXT NOT NULL,
  seq INTEGER NOT NULL,
  PRIMARY KEY (hash, session_id, seq)
);

CREATE INDEX IF NOT EXISTS idx_blob_ref_session ON blob_ref (session_id);

CREATE TABLE IF NOT EXISTS snapshot (
  id TEXT PRIMARY KEY,
  session_id TEXT NOT NULL,
  turn INTEGER NOT NULL,
  step INTEGER NOT NULL,
  phase TEXT NOT NULL,
  repo_oid TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS revert (
  session_id TEXT NOT NULL,
  target_seq INTEGER NOT NULL,
  snapshot_id TEXT NOT NULL,
  status TEXT NOT NULL,
  redo_snapshot_id TEXT,
  PRIMARY KEY (session_id, target_seq)
);

CREATE TABLE IF NOT EXISTS job (
  job_id TEXT PRIMARY KEY,
  session_id TEXT NOT NULL,
  call_id TEXT NOT NULL,
  kind TEXT NOT NULL,
  pid INTEGER,
  pgid INTEGER,
  status TEXT NOT NULL,
  started_at INTEGER NOT NULL,
  ended_at INTEGER,
  exit_code INTEGER,
  output_blob TEXT
);

CREATE INDEX IF NOT EXISTS idx_event_session_type_seq ON event (session_id, type, seq);
CREATE INDEX IF NOT EXISTS idx_input_session_status_admitted ON input (session_id, status, admitted_at);
CREATE INDEX IF NOT EXISTS idx_snapshot_session ON snapshot (session_id);
CREATE INDEX IF NOT EXISTS idx_job_session_status ON job (session_id, status);

CREATE TRIGGER IF NOT EXISTS event_no_update
BEFORE UPDATE ON event
BEGIN
  SELECT RAISE(ABORT, 'event log is append-only');
END;

CREATE TRIGGER IF NOT EXISTS event_no_delete
BEFORE DELETE ON event
BEGIN
  SELECT RAISE(ABORT, 'event log is append-only');
END;
`

type SessionSummary struct {
	SessionID      string   `json:"sessionId"`
	FormatVersion  int      `json:"formatVersion"`
	Mode           string   `json:"mode,omitempty"`
	Title          string   `json:"title,omitempty"`
	WorkspaceRoots []string `json:"workspaceRoots"`
	ParentID       *string  `json:"parentId,omitempty"`
	ArchivedAt     *int64   `json:"archivedAt,omitempty"`
	CreatedAt      int64    `json:"createdAt"`
	UpdatedAt      int64    `json:"updatedAt"`
}

type Event struct {
	Seq             int             `json:"seq"`
	Time            int64           `json:"time"`
	Type            string          `json:"type"`
	Data            json.RawMessage `json:"data"`
	Ignorable       bool            `json:"ignorable,omitempty"`
	SurfaceOp       json.RawMessage `json:"surfaceOp,omitempty"`
	SourceEventSeqs json.RawMessage `json:"sourceEventSeqs,omitempty"`
}

type EventInput struct {
	Type            string          `json:"type"`
	Data            any             `json:"data"`
	Time            int64           `json:"time,omitempty"`
	Ignorable       bool            `json:"ignorable,omitempty"`
	SurfaceOp       json.RawMessage `json:"surfaceOp,omitempty"`
	SourceEventSeqs json.RawMessage `json:"sourceEventSeqs,omitempty"`
}

type InputRecord struct {
	InputID        string          `json:"inputId"`
	SessionID      string          `json:"sessionId"`
	Delivery       string          `json:"delivery"`
	Kind           string          `json:"kind"`
	IdempotencyKey string          `json:"idempotencyKey"`
	Content        json.RawMessage `json:"content"`
	Source         json.RawMessage `json:"source,omitempty"`
	Status         string          `json:"status"`
	AdmittedAt     int64           `json:"admittedAt"`
	AdmittedSeq    *int            `json:"admittedSeq,omitempty"`
	PromotedSeq    *int            `json:"promotedSeq,omitempty"`
	Reason         *string         `json:"reason,omitempty"`
}

type Listener func(sessionID string, ev Event)

type Store struct {
	db        *sql.DB
	mu        sync.RWMutex
	listeners map[int]Listener
	nextSubID int
}

func randomID(prefix string) string {
	var b [8]byte
	_, _ = rand.Read(b[:])
	return prefix + "_" + hex.EncodeToString(b[:])
}

// Open opens a pure-Go SQLite EventStore (pass ":memory:" for ephemeral storage).
func Open(dsn string) (*Store, error) {
	if dsn == "" {
		dsn = ":memory:"
	}
	db, err := sql.Open("sqlite", dsn)
	if err != nil {
		return nil, err
	}
	// Single writer connection guarantees deterministic seq ordering and zero SQLITE_BUSY races.
	db.SetMaxOpenConns(1)
	// Apply WAL best-effort (:memory: does not support WAL) while always enforcing core pragmas.
	_, _ = db.Exec(`PRAGMA journal_mode=WAL;`)
	for _, pragma := range []string{
		`PRAGMA foreign_keys=ON;`,
		`PRAGMA busy_timeout=5000;`,
		`PRAGMA temp_store=MEMORY;`,
		`PRAGMA cache_size=-16000;`,
	} {
		if _, err := db.Exec(pragma); err != nil {
			_ = db.Close()
			return nil, err
		}
	}
	if _, err := db.Exec(SchemaSQL); err != nil {
		_ = db.Close()
		return nil, err
	}
	// One-time forward migration for pre-redo revert tables; duplicate-column errors are ignored.
	_, _ = db.Exec(`ALTER TABLE revert ADD COLUMN redo_snapshot_id TEXT`)
	_, _ = db.Exec(`ALTER TABLE session ADD COLUMN title TEXT NOT NULL DEFAULT ''`)
	return &Store{
		db:        db,
		listeners: map[int]Listener{},
	}, nil
}

func (s *Store) Close() error {
	return s.db.Close()
}

// DB exposes the underlying *sql.DB for advanced invariant tests (e.g. verifying triggers).
func (s *Store) DB() *sql.DB {
	return s.db
}

func (s *Store) OnEvent(fn Listener) func() {
	s.mu.Lock()
	id := s.nextSubID
	s.nextSubID++
	s.listeners[id] = fn
	s.mu.Unlock()
	return func() {
		s.mu.Lock()
		delete(s.listeners, id)
		s.mu.Unlock()
	}
}

func (s *Store) emit(sessionID string, ev Event) {
	s.mu.RLock()
	subs := make([]Listener, 0, len(s.listeners))
	for _, fn := range s.listeners {
		subs = append(subs, fn)
	}
	s.mu.RUnlock()
	for _, fn := range subs {
		fn(sessionID, ev)
	}
}

func (s *Store) OpenSession(sessionID string, workspaceRoots []string, mode string) (SessionSummary, error) {
	if sessionID == "" {
		sessionID = randomID("ses")
	}
	if workspaceRoots == nil {
		workspaceRoots = []string{}
	}
	if mode == "" {
		mode = "real"
	}
	rootsJSON, err := json.Marshal(workspaceRoots)
	if err != nil {
		return SessionSummary{}, err
	}
	headerJSON, err := json.Marshal(map[string]any{"mode": mode})
	if err != nil {
		return SessionSummary{}, err
	}
	now := time.Now().UnixMilli()
	_, err = s.db.Exec(
		`INSERT INTO session (id, format_version, header_json, workspace_roots_json, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?)`,
		sessionID, SessionFormatVersion, string(headerJSON), string(rootsJSON), now, now,
	)
	if err != nil {
		if strings.Contains(err.Error(), "UNIQUE constraint failed") {
			return SessionSummary{}, fmt.Errorf("%w: %v", ErrSessionExists, err)
		}
		return SessionSummary{}, err
	}
	return SessionSummary{
		SessionID:      sessionID,
		FormatVersion:  SessionFormatVersion,
		Mode:           mode,
		WorkspaceRoots: workspaceRoots,
		CreatedAt:      now,
		UpdatedAt:      now,
	}, nil
}

func parseSessionMode(headerJSON string) string {
	var hdr struct {
		Mode string `json:"mode"`
	}
	if json.Unmarshal([]byte(headerJSON), &hdr) == nil && hdr.Mode != "" {
		return hdr.Mode
	}
	return "real"
}

func truncateTitle(raw string) string {
	trimmed := strings.TrimSpace(strings.ReplaceAll(strings.ReplaceAll(raw, "\r", " "), "\n", " "))
	if trimmed == "" {
		return ""
	}
	runes := []rune(trimmed)
	if len(runes) > 72 {
		return string(runes[:71]) + "…"
	}
	return trimmed
}

func extractTextFromContent(raw json.RawMessage) string {
	var s string
	if json.Unmarshal(raw, &s) == nil {
		return truncateTitle(s)
	}
	var blocks []struct {
		Type string `json:"type"`
		Text string `json:"text"`
	}
	if json.Unmarshal(raw, &blocks) == nil {
		for _, b := range blocks {
			if strings.TrimSpace(b.Text) != "" {
				return truncateTitle(b.Text)
			}
		}
	}
	return ""
}

func (s *Store) firstPromptTitle(sessionID string) string {
	var payload string
	err := s.db.QueryRow(
		`SELECT payload_json FROM event WHERE session_id = ? AND type = 'user/message' ORDER BY seq ASC LIMIT 1`,
		sessionID,
	).Scan(&payload)
	if err == nil {
		var data struct {
			Content json.RawMessage `json:"content"`
		}
		if json.Unmarshal([]byte(payload), &data) == nil {
			if t := extractTextFromContent(data.Content); t != "" {
				return t
			}
		}
	}
	var contentJSON string
	err = s.db.QueryRow(
		`SELECT content_json FROM input WHERE session_id = ? AND kind = 'prompt' ORDER BY admitted_at ASC LIMIT 1`,
		sessionID,
	).Scan(&contentJSON)
	if err == nil {
		var data struct {
			Text string `json:"text"`
		}
		if json.Unmarshal([]byte(contentJSON), &data) == nil {
			return truncateTitle(data.Text)
		}
	}
	return ""
}

func (s *Store) GetSession(sessionID string) (SessionSummary, bool, error) {
	var out SessionSummary
	var headerJSON string
	var rootsJSON string
	var parent sql.NullString
	var archived sql.NullInt64
	err := s.db.QueryRow(
		`SELECT id, format_version, header_json, workspace_roots_json, parent_id, archived_at, created_at, updated_at, title FROM session WHERE id = ?`,
		sessionID,
	).Scan(&out.SessionID, &out.FormatVersion, &headerJSON, &rootsJSON, &parent, &archived, &out.CreatedAt, &out.UpdatedAt, &out.Title)
	if errors.Is(err, sql.ErrNoRows) {
		return SessionSummary{}, false, nil
	}
	if err != nil {
		return SessionSummary{}, false, err
	}
	out.Mode = parseSessionMode(headerJSON)
	if out.Title == "" {
		out.Title = s.firstPromptTitle(out.SessionID)
	}
	_ = json.Unmarshal([]byte(rootsJSON), &out.WorkspaceRoots)
	if parent.Valid {
		v := parent.String
		out.ParentID = &v
	}
	if archived.Valid {
		v := archived.Int64
		out.ArchivedAt = &v
	}
	return out, true, nil
}

func (s *Store) ListSessions(includeArchived bool) ([]SessionSummary, error) {
	q := `SELECT s.id, s.format_version, s.header_json, s.workspace_roots_json, s.parent_id, s.archived_at, s.created_at, s.updated_at, s.title,
		CASE WHEN s.title = '' THEN (
			SELECT e.payload_json FROM event e
			WHERE e.session_id = s.id AND e.type = 'user/message'
			ORDER BY e.seq ASC LIMIT 1
		) ELSE '' END,
		CASE WHEN s.title = '' THEN (
			SELECT i.content_json FROM input i
			WHERE i.session_id = s.id AND i.kind = 'prompt'
			ORDER BY i.admitted_at ASC LIMIT 1
		) ELSE '' END
	FROM session s`
	if !includeArchived {
		q += ` WHERE s.archived_at IS NULL`
	}
	q += ` ORDER BY s.created_at ASC`
	rows, err := s.db.Query(q)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []SessionSummary{}
	for rows.Next() {
		var item SessionSummary
		var headerJSON string
		var rootsJSON string
		var parent sql.NullString
		var archived sql.NullInt64
		var firstEventPayload, firstInputContent sql.NullString
		if err := rows.Scan(&item.SessionID, &item.FormatVersion, &headerJSON, &rootsJSON, &parent, &archived, &item.CreatedAt, &item.UpdatedAt, &item.Title, &firstEventPayload, &firstInputContent); err != nil {
			return nil, err
		}
		item.Mode = parseSessionMode(headerJSON)
		if item.Title == "" {
			if firstEventPayload.Valid && firstEventPayload.String != "" {
				var data struct {
					Content json.RawMessage `json:"content"`
				}
				if json.Unmarshal([]byte(firstEventPayload.String), &data) == nil {
					item.Title = extractTextFromContent(data.Content)
				}
			}
			if item.Title == "" && firstInputContent.Valid && firstInputContent.String != "" {
				var data struct {
					Text string `json:"text"`
				}
				if json.Unmarshal([]byte(firstInputContent.String), &data) == nil {
					item.Title = truncateTitle(data.Text)
				}
			}
		}
		_ = json.Unmarshal([]byte(rootsJSON), &item.WorkspaceRoots)
		if parent.Valid {
			v := parent.String
			item.ParentID = &v
		}
		if archived.Valid {
			v := archived.Int64
			item.ArchivedAt = &v
		}
		out = append(out, item)
	}
	return out, rows.Err()
}

func (s *Store) SetSessionTitle(sessionID, title string) error {
	res, err := s.db.Exec(`UPDATE session SET title = ?, updated_at = ? WHERE id = ?`, title, time.Now().UnixMilli(), sessionID)
	if err != nil {
		return err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return ErrSessionNotFound
	}
	return nil
}

// RenameSession atomically updates the session title and appends a
// session/renamed event in a single SQLite transaction.
func (s *Store) RenameSession(sessionID, title string) (Event, error) {
	tx, err := s.db.Begin()
	if err != nil {
		return Event{}, err
	}
	defer func() { _ = tx.Rollback() }()

	now := time.Now().UnixMilli()
	res, err := tx.Exec(`UPDATE session SET title = ?, updated_at = ? WHERE id = ?`, title, now, sessionID)
	if err != nil {
		return Event{}, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return Event{}, ErrSessionNotFound
	}
	var nextSeq int
	if err := tx.QueryRow(`SELECT COALESCE(MAX(seq) + 1, 0) FROM event WHERE session_id = ?`, sessionID).Scan(&nextSeq); err != nil {
		return Event{}, err
	}
	dataBytes, err := json.Marshal(map[string]any{"title": title})
	if err != nil {
		return Event{}, err
	}
	if _, err := tx.Exec(
		`INSERT INTO event (session_id, seq, type, time, payload_json, ignorable, surface_op_json, source_event_seqs_json) VALUES (?, ?, ?, ?, ?, 0, NULL, NULL)`,
		sessionID, nextSeq, "session/renamed", now, string(dataBytes),
	); err != nil {
		return Event{}, err
	}
	if err := tx.Commit(); err != nil {
		return Event{}, err
	}
	ev := Event{
		Seq:  nextSeq,
		Time: now,
		Type: "session/renamed",
		Data: json.RawMessage(dataBytes),
	}
	s.emit(sessionID, ev)
	return ev, nil
}

func (s *Store) SetSessionTitleIfEmpty(sessionID, title string) (bool, error) {
	res, err := s.db.Exec(`UPDATE session SET title = ? WHERE id = ? AND (title IS NULL OR title = '')`, title, sessionID)
	if err != nil {
		return false, err
	}
	n, _ := res.RowsAffected()
	return n > 0, nil
}

func (s *Store) MaxEventSeq(sessionID string) (int, error) {
	var seq int
	err := s.db.QueryRow(`SELECT COALESCE(MAX(seq), -1) FROM event WHERE session_id = ?`, sessionID).Scan(&seq)
	return seq, err
}

// GetSessionSummaryMeta fetches a session's effective title, updatedAt, and
// maximum event sequence in a single SQLite query for incremental summary caching.
func (s *Store) GetSessionSummaryMeta(sessionID string) (title string, updatedAt int64, maxSeq int, ok bool, err error) {
	err = s.db.QueryRow(
		`SELECT s.title, s.updated_at, COALESCE((SELECT MAX(seq) FROM event WHERE session_id = s.id), -1)
		 FROM session s WHERE s.id = ?`,
		sessionID,
	).Scan(&title, &updatedAt, &maxSeq)
	if errors.Is(err, sql.ErrNoRows) {
		return "", 0, -1, false, nil
	}
	if err != nil {
		return "", 0, -1, false, err
	}
	if title == "" {
		title = s.firstPromptTitle(sessionID)
	}
	return title, updatedAt, maxSeq, true, nil
}

func (s *Store) GetInput(sessionID, inputID string) (InputRecord, bool, error) {
	var r InputRecord
	var content string
	var source sql.NullString
	var admSeq, promSeq sql.NullInt64
	var reason sql.NullString
	err := s.db.QueryRow(
		`SELECT input_id, session_id, delivery, kind, idempotency_key, content_json, source_json, status, admitted_at, admitted_seq, promoted_seq, reason FROM input WHERE session_id = ? AND input_id = ?`,
		sessionID, inputID,
	).Scan(&r.InputID, &r.SessionID, &r.Delivery, &r.Kind, &r.IdempotencyKey, &content, &source, &r.Status, &r.AdmittedAt, &admSeq, &promSeq, &reason)
	if errors.Is(err, sql.ErrNoRows) {
		return InputRecord{}, false, nil
	}
	if err != nil {
		return InputRecord{}, false, err
	}
	r.Content = json.RawMessage(content)
	if source.Valid && source.String != "" {
		r.Source = json.RawMessage(source.String)
	}
	if admSeq.Valid {
		v := int(admSeq.Int64)
		r.AdmittedSeq = &v
	}
	if promSeq.Valid {
		v := int(promSeq.Int64)
		r.PromotedSeq = &v
	}
	if reason.Valid {
		v := reason.String
		r.Reason = &v
	}
	return r, true, nil
}

func (s *Store) ArchiveSession(sessionID string, archived bool) error {
	var val any
	now := time.Now().UnixMilli()
	if archived {
		val = now
	}
	res, err := s.db.Exec(`UPDATE session SET archived_at = ?, updated_at = ? WHERE id = ?`, val, now, sessionID)
	if err != nil {
		return err
	}
	n, _ := res.RowsAffected()
	if n == 0 {
		return ErrSessionNotFound
	}
	return nil
}

// SetSessionParent records the parent session id for forked sessions.
func (s *Store) SetSessionParent(sessionID, parentID string) error {
	res, err := s.db.Exec(`UPDATE session SET parent_id = ?, updated_at = ? WHERE id = ?`, parentID, time.Now().UnixMilli(), sessionID)
	if err != nil {
		return err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return ErrSessionNotFound
	}
	return nil
}

// DeleteSession removes a session and all related rows atomically, restoring the append-only trigger.
func (s *Store) DeleteSession(sessionID string) error {
	tx, err := s.db.Begin()
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback() }()

	var exists int
	if err := tx.QueryRow(`SELECT 1 FROM session WHERE id = ?`, sessionID).Scan(&exists); err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return ErrSessionNotFound
		}
		return err
	}
	if _, err := tx.Exec(`DROP TRIGGER IF EXISTS event_no_delete`); err != nil {
		return err
	}
	for _, stmt := range []string{
		`DELETE FROM event WHERE session_id = ?`,
		`DELETE FROM input WHERE session_id = ?`,
		`DELETE FROM blob_ref WHERE session_id = ?`,
		`DELETE FROM snapshot WHERE session_id = ?`,
		`DELETE FROM revert WHERE session_id = ?`,
		`DELETE FROM job WHERE session_id = ?`,
		`DELETE FROM session WHERE id = ?`,
	} {
		if _, err := tx.Exec(stmt, sessionID); err != nil {
			return err
		}
	}
	if _, err := tx.Exec(`
CREATE TRIGGER IF NOT EXISTS event_no_delete
BEFORE DELETE ON event
BEGIN
  SELECT RAISE(ABORT, 'event log is append-only');
END;`); err != nil {
		return err
	}
	return tx.Commit()
}

func (s *Store) Append(sessionID string, inputs []EventInput) ([]Event, error) {
	if len(inputs) == 0 {
		return nil, nil
	}
	tx, err := s.db.Begin()
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback() }()

	var sessionExists int
	if err := tx.QueryRow(`SELECT 1 FROM session WHERE id = ?`, sessionID).Scan(&sessionExists); err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return nil, ErrSessionNotFound
		}
		return nil, err
	}
	var nextSeq int
	if err := tx.QueryRow(`SELECT COALESCE(MAX(seq) + 1, 0) FROM event WHERE session_id = ?`, sessionID).Scan(&nextSeq); err != nil {
		return nil, err
	}
	now := time.Now().UnixMilli()
	appended := make([]Event, 0, len(inputs))
	insertStmt, err := tx.Prepare(
		`INSERT INTO event (session_id, seq, type, time, payload_json, ignorable, surface_op_json, source_event_seqs_json) VALUES (?, ?, ?, ?, ?, ?, ?, ?)`,
	)
	if err != nil {
		return nil, err
	}
	defer func() { _ = insertStmt.Close() }()
	var promoteStmt *sql.Stmt
	for _, in := range inputs {
		ts := in.Time
		if ts == 0 {
			ts = now
		}
		dataBytes, err := json.Marshal(in.Data)
		if err != nil {
			return nil, err
		}
		if len(dataBytes) == 0 || string(dataBytes) == "null" {
			dataBytes = []byte("{}")
		}
		surfaceOp, err := compactRawJSON(in.SurfaceOp)
		if err != nil {
			return nil, fmt.Errorf("surfaceOp: %w", err)
		}
		sourceSeqs, err := compactRawJSON(in.SourceEventSeqs)
		if err != nil {
			return nil, fmt.Errorf("sourceEventSeqs: %w", err)
		}
		if _, err := insertStmt.Exec(
			sessionID, nextSeq, in.Type, ts, string(dataBytes), boolToInt(in.Ignorable), nullableJSON(surfaceOp), nullableJSON(sourceSeqs),
		); err != nil {
			return nil, err
		}
		if in.Type == "user/message" || in.Type == "control/applied" {
			var meta struct {
				InputID string `json:"inputId"`
			}
			if json.Unmarshal(dataBytes, &meta) == nil && meta.InputID != "" {
				if promoteStmt == nil {
					promoteStmt, err = tx.Prepare(
						`UPDATE input SET status = 'promoted', promoted_seq = ? WHERE session_id = ? AND input_id = ? AND status = 'admitted'`,
					)
					if err != nil {
						return nil, err
					}
					defer func() { _ = promoteStmt.Close() }()
				}
				if _, err := promoteStmt.Exec(nextSeq, sessionID, meta.InputID); err != nil {
					return nil, err
				}
			}
		}
		appended = append(appended, Event{
			Seq:             nextSeq,
			Time:            ts,
			Type:            in.Type,
			Data:            json.RawMessage(dataBytes),
			Ignorable:       in.Ignorable,
			SurfaceOp:       surfaceOp,
			SourceEventSeqs: sourceSeqs,
		})
		nextSeq++
	}
	if _, err := tx.Exec(`UPDATE session SET updated_at = ? WHERE id = ?`, now, sessionID); err != nil {
		return nil, err
	}
	if err := tx.Commit(); err != nil {
		return nil, err
	}
	for _, ev := range appended {
		s.emit(sessionID, ev)
	}
	return appended, nil
}

// rawJSONArena packs many small JSON strings into bounded chunks so scanEvents
// avoids one heap allocation per column while keeping each slice full-capped
// (off:end:end) and limiting worst-case retention if a caller keeps one row.
// Single-row tail reads bypass the arena entirely so they pay zero slack bytes.
type rawJSONArena struct {
	buf   []byte
	count int
}

func (a *rawJSONArena) copy(s string) json.RawMessage {
	const (
		minChunkSize = 16 << 10
		maxChunkSize = 64 << 10
		maxArenaItem = 16 << 10
	)
	n := len(s)
	if n == 0 {
		return nil
	}
	a.count++
	if a.count <= 2 || n > maxArenaItem {
		return json.RawMessage(s)
	}
	if len(a.buf)+n > cap(a.buf) {
		chunkSize := minChunkSize
		if a.count > 16 {
			chunkSize = maxChunkSize
		}
		a.buf = make([]byte, 0, chunkSize)
	}
	start := len(a.buf)
	a.buf = append(a.buf, s...)
	end := len(a.buf)
	return json.RawMessage(a.buf[start:end:end])
}

func scanEvents(rows *sql.Rows) ([]Event, error) {
	out := []Event{}
	// Hoist scan targets outside the loop so database/sql pointers do not
	// allocate a fresh heap slot per row.
	var seq int
	var evTime int64
	var evType, payload string
	var surfaceOp, sourceSeqs sql.NullString
	var ignorable int
	var arena rawJSONArena
	dest := []any{&seq, &evTime, &evType, &payload, &ignorable, &surfaceOp, &sourceSeqs}
	for rows.Next() {
		if err := rows.Scan(dest...); err != nil {
			return nil, err
		}
		ev := Event{
			Seq:       seq,
			Time:      evTime,
			Type:      evType,
			Data:      arena.copy(payload),
			Ignorable: ignorable != 0,
		}
		if surfaceOp.Valid && surfaceOp.String != "" {
			ev.SurfaceOp = arena.copy(surfaceOp.String)
		}
		if sourceSeqs.Valid && sourceSeqs.String != "" {
			ev.SourceEventSeqs = arena.copy(sourceSeqs.String)
		}
		out = append(out, ev)
	}
	return out, rows.Err()
}

// RawEvent carries one event row directly from SQLite using immutable strings
// so streaming callers (such as SSE replay) avoid copying JSON payloads into
// json.RawMessage byte slices or materializing the full event log in memory.
type RawEvent struct {
	Seq             int
	Time            int64
	Type            string
	Data            string
	Ignorable       bool
	SurfaceOp       string
	SourceEventSeqs string
}

// ForEachEventAfter streams events with seq > afterSeq in ascending seq order
// without materializing a slice or copying JSON payloads.
func (s *Store) ForEachEventAfter(sessionID string, afterSeq int, fn func(RawEvent) error) error {
	rows, err := s.db.Query(
		`SELECT seq, time, type, payload_json, ignorable, surface_op_json, source_event_seqs_json FROM event WHERE session_id = ? AND seq > ? ORDER BY seq ASC`,
		sessionID, afterSeq,
	)
	if err != nil {
		return err
	}
	defer rows.Close()
	var ev RawEvent
	var surfaceOp, sourceSeqs sql.NullString
	var ignorable int
	dest := []any{&ev.Seq, &ev.Time, &ev.Type, &ev.Data, &ignorable, &surfaceOp, &sourceSeqs}
	for rows.Next() {
		if err := rows.Scan(dest...); err != nil {
			return err
		}
		ev.Ignorable = ignorable != 0
		if surfaceOp.Valid {
			ev.SurfaceOp = surfaceOp.String
		} else {
			ev.SurfaceOp = ""
		}
		if sourceSeqs.Valid {
			ev.SourceEventSeqs = sourceSeqs.String
		} else {
			ev.SourceEventSeqs = ""
		}
		if err := fn(ev); err != nil {
			return err
		}
	}
	return rows.Err()
}

func (s *Store) ReadAfter(sessionID string, afterSeq int) ([]Event, error) {
	rows, err := s.db.Query(
		`SELECT seq, time, type, payload_json, ignorable, surface_op_json, source_event_seqs_json FROM event WHERE session_id = ? AND seq > ? ORDER BY seq ASC`,
		sessionID, afterSeq,
	)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	return scanEvents(rows)
}

// ReadPage reads a bounded slice of events in ascending seq order.
// When beforeSeq >= 0, it selects the latest events with afterSeq < seq < beforeSeq.
// When limit <= 0, all matching events are returned and hasMore is false.
func (s *Store) ReadPage(sessionID string, afterSeq, beforeSeq, limit int) ([]Event, bool, error) {
	const cols = `SELECT seq, time, type, payload_json, ignorable, surface_op_json, source_event_seqs_json FROM event`
	var rows *sql.Rows
	var err error
	desc := beforeSeq >= 0
	if desc {
		if limit > 0 {
			rows, err = s.db.Query(cols+` WHERE session_id = ? AND seq > ? AND seq < ? ORDER BY seq DESC LIMIT ?`, sessionID, afterSeq, beforeSeq, limit+1)
		} else {
			rows, err = s.db.Query(cols+` WHERE session_id = ? AND seq > ? AND seq < ? ORDER BY seq DESC`, sessionID, afterSeq, beforeSeq)
		}
	} else {
		if limit > 0 {
			rows, err = s.db.Query(cols+` WHERE session_id = ? AND seq > ? ORDER BY seq ASC LIMIT ?`, sessionID, afterSeq, limit+1)
		} else {
			rows, err = s.db.Query(cols+` WHERE session_id = ? AND seq > ? ORDER BY seq ASC`, sessionID, afterSeq)
		}
	}
	if err != nil {
		return nil, false, err
	}
	defer rows.Close()
	out, err := scanEvents(rows)
	if err != nil {
		return nil, false, err
	}
	hasMore := false
	if limit > 0 && len(out) > limit {
		hasMore = true
		out = out[:limit]
	}
	if desc {
		for i, j := 0, len(out)-1; i < j; i, j = i+1, j-1 {
			out[i], out[j] = out[j], out[i]
		}
	}
	return out, hasMore, nil
}

// ReadTail returns the newest limit events for sessionID in ascending seq
// order. hasOlder is true when events with smaller seq exist before the
// returned window.
func (s *Store) ReadTail(sessionID string, limit int) ([]Event, bool, error) {
	if limit <= 0 {
		return []Event{}, false, nil
	}
	const cols = `SELECT seq, time, type, payload_json, ignorable, surface_op_json, source_event_seqs_json FROM event`
	rows, err := s.db.Query(
		cols+` WHERE session_id = ? ORDER BY seq DESC LIMIT ?`,
		sessionID, limit+1,
	)
	if err != nil {
		return nil, false, err
	}
	defer rows.Close()
	out, err := scanEvents(rows)
	if err != nil {
		return nil, false, err
	}
	hasOlder := false
	if len(out) > limit {
		hasOlder = true
		out = out[:limit]
	}
	for i, j := 0, len(out)-1; i < j; i, j = i+1, j-1 {
		out[i], out[j] = out[j], out[i]
	}
	return out, hasOlder, nil
}

// LatestFsObservedHash returns the most recent contentHash recorded by fs/observed for path in sessionID.
func (s *Store) LatestFsObservedHash(sessionID, path string) (string, bool, error) {
	var hash string
	err := s.db.QueryRow(
		`SELECT json_extract(payload_json, '$.contentHash')
		 FROM event
		 WHERE session_id = ? AND type = 'fs/observed'
		   AND json_valid(payload_json)
		   AND json_extract(payload_json, '$.path') = ?
		   AND json_extract(payload_json, '$.contentHash') != ''
		 ORDER BY seq DESC LIMIT 1`,
		sessionID, path,
	).Scan(&hash)
	if errors.Is(err, sql.ErrNoRows) {
		return "", false, nil
	}
	if err != nil {
		return "", false, err
	}
	return hash, true, nil
}

func boolToInt(v bool) int {
	if v {
		return 1
	}
	return 0
}

func compactRawJSON(raw json.RawMessage) (json.RawMessage, error) {
	trimmed := strings.TrimSpace(string(raw))
	if trimmed == "" || trimmed == "null" {
		return nil, nil
	}
	b := []byte(trimmed)
	if !json.Valid(b) {
		return nil, errors.New("INVALID_EVENT_METADATA_JSON")
	}
	return json.RawMessage(b), nil
}

func nullableJSON(raw json.RawMessage) any {
	if len(raw) == 0 {
		return nil
	}
	return string(raw)
}

// AdmitInput admits a session input without a source descriptor.
// Existing callers keep their behavior; use AdmitInputWithSource to persist one.
func (s *Store) AdmitInput(sessionID, delivery, kind, idempotencyKey string, content any) (InputRecord, bool, error) {
	return s.AdmitInputWithSource(sessionID, delivery, kind, idempotencyKey, content, nil)
}

// AdmitInputWithSource admits a session input and persists the optional source
// descriptor in source_json. A duplicate idempotency key returns the existing
// record (including its original source) with dup=true.
func (s *Store) AdmitInputWithSource(sessionID, delivery, kind, idempotencyKey string, content any, source any) (InputRecord, bool, error) {
	return s.AppendAndAdmitInputWithSource(sessionID, nil, delivery, kind, idempotencyKey, content, source)
}

// AppendAndAdmitInputWithSource atomically appends extraEvents immediately
// before the input/admitted event and inserts the input record in a single
// SQLite transaction. On duplicate idempotency key, neither extraEvents nor a
// new input record is written.
func (s *Store) AppendAndAdmitInputWithSource(sessionID string, extraEvents []EventInput, delivery, kind, idempotencyKey string, content any, source any) (InputRecord, bool, error) {
	tx, err := s.db.Begin()
	if err != nil {
		return InputRecord{}, false, err
	}
	defer func() { _ = tx.Rollback() }()

	// Verify session exists and check idempotency key atomically inside tx.
	var exists int
	if err := tx.QueryRow(`SELECT 1 FROM session WHERE id = ?`, sessionID).Scan(&exists); err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return InputRecord{}, false, ErrSessionNotFound
		}
		return InputRecord{}, false, err
	}
	if delivery == "" {
		delivery = "steer"
	}
	if kind == "" {
		kind = "prompt"
	}
	explicitIdempotencyKey := idempotencyKey != ""
	if idempotencyKey == "" {
		idempotencyKey = randomID("idem")
	}
	contentBytes, err := json.Marshal(content)
	if err != nil {
		return InputRecord{}, false, err
	}
	sourceJSON := ""
	if source != nil {
		sourceBytes, err := json.Marshal(source)
		if err != nil {
			return InputRecord{}, false, err
		}
		if trimmed := strings.TrimSpace(string(sourceBytes)); trimmed != "" && trimmed != "null" {
			sourceJSON = trimmed
		}
	}
	var existing InputRecord
	var existingContent string
	var existingSource sql.NullString
	var admSeq, promSeq sql.NullInt64
	var reason sql.NullString
	err = tx.QueryRow(
		`SELECT input_id, session_id, delivery, kind, idempotency_key, content_json, source_json, status, admitted_at, admitted_seq, promoted_seq, reason FROM input WHERE session_id = ? AND idempotency_key = ?`,
		sessionID, idempotencyKey,
	).Scan(&existing.InputID, &existing.SessionID, &existing.Delivery, &existing.Kind, &existing.IdempotencyKey, &existingContent, &existingSource, &existing.Status, &existing.AdmittedAt, &admSeq, &promSeq, &reason)
	if err == nil {
		existing.Content = json.RawMessage(existingContent)
		if existingSource.Valid && existingSource.String != "" {
			existing.Source = json.RawMessage(existingSource.String)
		}
		if admSeq.Valid {
			v := int(admSeq.Int64)
			existing.AdmittedSeq = &v
		}
		if promSeq.Valid {
			v := int(promSeq.Int64)
			existing.PromotedSeq = &v
		}
		if reason.Valid {
			v := reason.String
			existing.Reason = &v
		}
		return existing, true, nil
	}
	if !errors.Is(err, sql.ErrNoRows) {
		return InputRecord{}, false, err
	}

	var seq int
	if err := tx.QueryRow(`SELECT COALESCE(MAX(seq) + 1, 0) FROM event WHERE session_id = ?`, sessionID).Scan(&seq); err != nil {
		return InputRecord{}, false, err
	}
	now := time.Now().UnixMilli()
	emitted := make([]Event, 0, len(extraEvents)+1)
	for _, ev := range extraEvents {
		dataBytes, err := json.Marshal(ev.Data)
		if err != nil {
			return InputRecord{}, false, err
		}
		evTime := ev.Time
		if evTime == 0 {
			evTime = now
		}
		ign := 0
		if ev.Ignorable {
			ign = 1
		}
		var surfaceOpArg any
		if len(ev.SurfaceOp) > 0 {
			surfaceOpArg = string(ev.SurfaceOp)
		}
		var srcSeqsArg any
		if len(ev.SourceEventSeqs) > 0 {
			if b, err := json.Marshal(ev.SourceEventSeqs); err == nil {
				srcSeqsArg = string(b)
			}
		}
		if _, err := tx.Exec(
			`INSERT INTO event (session_id, seq, type, time, payload_json, ignorable, surface_op_json, source_event_seqs_json) VALUES (?, ?, ?, ?, ?, ?, ?, ?)`,
			sessionID, seq, ev.Type, evTime, string(dataBytes), ign, surfaceOpArg, srcSeqsArg,
		); err != nil {
			return InputRecord{}, false, err
		}
		emitted = append(emitted, Event{
			Seq:             seq,
			Time:            evTime,
			Type:            ev.Type,
			Data:            json.RawMessage(dataBytes),
			Ignorable:       ev.Ignorable,
			SurfaceOp:       ev.SurfaceOp,
			SourceEventSeqs: ev.SourceEventSeqs,
		})
		seq++
	}
	inputID := ""
	if explicitIdempotencyKey {
		// Derive a stable input id from (session, idempotency key) so Replay
		// reproduces the model-visible user message source and request hash.
		sum := sha256.Sum256([]byte(sessionID + "\x00" + idempotencyKey))
		inputID = "inp_" + hex.EncodeToString(sum[:8])
	} else {
		inputID = randomID("inp")
	}
	evPayload, err := json.Marshal(map[string]any{
		"inputId":  inputID,
		"delivery": delivery,
		"kind":     kind,
		"content":  content,
	})
	if err != nil {
		return InputRecord{}, false, err
	}
	if _, err := tx.Exec(
		`INSERT INTO event (session_id, seq, type, time, payload_json) VALUES (?, ?, 'input/admitted', ?, ?)`,
		sessionID, seq, now, string(evPayload),
	); err != nil {
		return InputRecord{}, false, err
	}
	var sourceArg any
	if sourceJSON != "" {
		sourceArg = sourceJSON
	}
	if _, err := tx.Exec(
		`INSERT INTO input (session_id, input_id, delivery, kind, idempotency_key, content_json, source_json, status, admitted_at, admitted_seq) VALUES (?, ?, ?, ?, ?, ?, ?, 'admitted', ?, ?)`,
		sessionID, inputID, delivery, kind, idempotencyKey, string(contentBytes), sourceArg, now, seq,
	); err != nil {
		return InputRecord{}, false, err
	}
	if _, err := tx.Exec(`UPDATE session SET updated_at = ? WHERE id = ?`, now, sessionID); err != nil {
		return InputRecord{}, false, err
	}
	if err := tx.Commit(); err != nil {
		return InputRecord{}, false, err
	}
	for _, ev := range emitted {
		s.emit(sessionID, ev)
	}
	s.emit(sessionID, Event{
		Seq:  seq,
		Time: now,
		Type: "input/admitted",
		Data: json.RawMessage(evPayload),
	})
	var returnedSource json.RawMessage
	if sourceJSON != "" {
		returnedSource = json.RawMessage(sourceJSON)
	}
	return InputRecord{
		InputID:        inputID,
		SessionID:      sessionID,
		Delivery:       delivery,
		Kind:           kind,
		IdempotencyKey: idempotencyKey,
		Content:        json.RawMessage(contentBytes),
		Source:         returnedSource,
		Status:         "admitted",
		AdmittedAt:     now,
		AdmittedSeq:    &seq,
	}, false, nil
}

func (s *Store) ListInputs(sessionID, status string) ([]InputRecord, error) {
	q := `SELECT input_id, session_id, delivery, kind, idempotency_key, content_json, source_json, status, admitted_at, admitted_seq, promoted_seq, reason FROM input WHERE session_id = ?`
	args := []any{sessionID}
	if status != "" {
		q += ` AND status = ?`
		args = append(args, status)
	}
	q += ` ORDER BY admitted_at ASC`
	rows, err := s.db.Query(q, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []InputRecord{}
	for rows.Next() {
		var r InputRecord
		var content string
		var source sql.NullString
		var admSeq, promSeq sql.NullInt64
		var reason sql.NullString
		if err := rows.Scan(&r.InputID, &r.SessionID, &r.Delivery, &r.Kind, &r.IdempotencyKey, &content, &source, &r.Status, &r.AdmittedAt, &admSeq, &promSeq, &reason); err != nil {
			return nil, err
		}
		r.Content = json.RawMessage(content)
		if source.Valid && source.String != "" {
			r.Source = json.RawMessage(source.String)
		}
		if admSeq.Valid {
			v := int(admSeq.Int64)
			r.AdmittedSeq = &v
		}
		if promSeq.Valid {
			v := int(promSeq.Int64)
			r.PromotedSeq = &v
		}
		if reason.Valid {
			v := reason.String
			r.Reason = &v
		}
		out = append(out, r)
	}
	return out, rows.Err()
}

func (s *Store) CancelInput(sessionID, inputID, reason string) (bool, error) {
	tx, err := s.db.Begin()
	if err != nil {
		return false, err
	}
	defer func() { _ = tx.Rollback() }()
	res, err := tx.Exec(
		`UPDATE input SET status = 'cancelled', reason = ? WHERE session_id = ? AND input_id = ? AND status = 'admitted'`,
		reason, sessionID, inputID,
	)
	if err != nil {
		return false, err
	}
	n, _ := res.RowsAffected()
	if n == 0 {
		return false, nil
	}
	var seq int
	if err := tx.QueryRow(`SELECT COALESCE(MAX(seq) + 1, 0) FROM event WHERE session_id = ?`, sessionID).Scan(&seq); err != nil {
		return false, err
	}
	now := time.Now().UnixMilli()
	payload, err := json.Marshal(map[string]any{"inputId": inputID, "reason": reason})
	if err != nil {
		return false, err
	}
	if _, err := tx.Exec(
		`INSERT INTO event (session_id, seq, type, time, payload_json) VALUES (?, ?, 'input/cancelled', ?, ?)`,
		sessionID, seq, now, string(payload),
	); err != nil {
		return false, err
	}
	if _, err := tx.Exec(`UPDATE session SET updated_at = ? WHERE id = ?`, now, sessionID); err != nil {
		return false, err
	}
	if err := tx.Commit(); err != nil {
		return false, err
	}
	s.emit(sessionID, Event{Seq: seq, Time: now, Type: "input/cancelled", Data: json.RawMessage(payload)})
	return true, nil
}

type SnapshotRecord struct {
	SnapshotID string `json:"snapshotId"`
	SessionID  string `json:"sessionId"`
	Turn       int    `json:"turn"`
	Step       int    `json:"step"`
	Phase      string `json:"phase"`
	RepoOID    string `json:"repoOid"`
}

func (s *Store) InsertSnapshot(rec SnapshotRecord) error {
	_, err := s.db.Exec(
		`INSERT INTO snapshot (id, session_id, turn, step, phase, repo_oid) VALUES (?, ?, ?, ?, ?, ?)`,
		rec.SnapshotID, rec.SessionID, rec.Turn, rec.Step, rec.Phase, rec.RepoOID,
	)
	return err
}

func (s *Store) GetSnapshot(sessionID, snapshotID string) (SnapshotRecord, bool, error) {
	var rec SnapshotRecord
	err := s.db.QueryRow(
		`SELECT id, session_id, turn, step, phase, repo_oid FROM snapshot WHERE session_id = ? AND id = ?`,
		sessionID, snapshotID,
	).Scan(&rec.SnapshotID, &rec.SessionID, &rec.Turn, &rec.Step, &rec.Phase, &rec.RepoOID)
	if errors.Is(err, sql.ErrNoRows) {
		return SnapshotRecord{}, false, nil
	}
	if err != nil {
		return SnapshotRecord{}, false, err
	}
	return rec, true, nil
}

func (s *Store) ListSnapshots(sessionID string) ([]SnapshotRecord, error) {
	rows, err := s.db.Query(
		`SELECT id, session_id, turn, step, phase, repo_oid FROM snapshot WHERE session_id = ? ORDER BY rowid ASC`,
		sessionID,
	)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []SnapshotRecord{}
	for rows.Next() {
		var rec SnapshotRecord
		if err := rows.Scan(&rec.SnapshotID, &rec.SessionID, &rec.Turn, &rec.Step, &rec.Phase, &rec.RepoOID); err != nil {
			return nil, err
		}
		out = append(out, rec)
	}
	return out, rows.Err()
}

func (s *Store) DeleteSnapshot(sessionID, snapshotID string) error {
	_, err := s.db.Exec(`DELETE FROM snapshot WHERE session_id = ? AND id = ?`, sessionID, snapshotID)
	return err
}

func (s *Store) ReferencedBlobHashes() (map[string]bool, error) {
	rows, err := s.db.Query(`SELECT DISTINCT hash FROM blob_ref`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := map[string]bool{}
	for rows.Next() {
		var h string
		if err := rows.Scan(&h); err != nil {
			return nil, err
		}
		out[h] = true
	}
	return out, rows.Err()
}

func (s *Store) SessionMode(sessionID string) string {
	var headerJSON string
	if err := s.db.QueryRow(`SELECT header_json FROM session WHERE id = ?`, sessionID).Scan(&headerJSON); err != nil {
		return "real"
	}
	var hdr struct {
		Mode string `json:"mode"`
	}
	if json.Unmarshal([]byte(headerJSON), &hdr) != nil || hdr.Mode == "" {
		return "real"
	}
	return hdr.Mode
}

type RevertRecord struct {
	SessionID      string  `json:"sessionId"`
	TargetSeq      int     `json:"targetSeq"`
	SnapshotID     string  `json:"snapshotId"`
	Status         string  `json:"status"`
	RedoSnapshotID *string `json:"redoSnapshotId,omitempty"`
}

func (s *Store) UpsertRevert(rec RevertRecord) error {
	_, err := s.db.Exec(
		`INSERT INTO revert (session_id, target_seq, snapshot_id, status, redo_snapshot_id) VALUES (?, ?, ?, ?, ?)
		 ON CONFLICT(session_id, target_seq) DO UPDATE SET snapshot_id = excluded.snapshot_id, status = excluded.status, redo_snapshot_id = excluded.redo_snapshot_id`,
		rec.SessionID, rec.TargetSeq, rec.SnapshotID, rec.Status, rec.RedoSnapshotID,
	)
	return err
}

func (s *Store) ListReverts(sessionID string) ([]RevertRecord, error) {
	rows, err := s.db.Query(
		`SELECT session_id, target_seq, snapshot_id, status, redo_snapshot_id FROM revert WHERE session_id = ? ORDER BY target_seq ASC`,
		sessionID,
	)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []RevertRecord{}
	for rows.Next() {
		var rec RevertRecord
		var redo sql.NullString
		if err := rows.Scan(&rec.SessionID, &rec.TargetSeq, &rec.SnapshotID, &rec.Status, &redo); err != nil {
			return nil, err
		}
		if redo.Valid {
			v := redo.String
			rec.RedoSnapshotID = &v
		}
		out = append(out, rec)
	}
	return out, rows.Err()
}

type JobRecord struct {
	JobID      string  `json:"jobId"`
	SessionID  string  `json:"sessionId"`
	CallID     string  `json:"callId,omitempty"`
	Kind       string  `json:"kind"`
	PGID       int     `json:"pgid"`
	Status     string  `json:"status"`
	StartedAt  int64   `json:"startedAt"`
	EndedAt    *int64  `json:"endedAt,omitempty"`
	ExitCode   *int    `json:"exitCode,omitempty"`
	OutputBlob *string `json:"outputBlob,omitempty"`
}

func (s *Store) InsertJob(rec JobRecord) error {
	_, err := s.db.Exec(
		`INSERT OR REPLACE INTO job (job_id, session_id, call_id, kind, pgid, status, started_at, ended_at, exit_code, output_blob)
		 VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
		rec.JobID, rec.SessionID, rec.CallID, rec.Kind, rec.PGID, rec.Status, rec.StartedAt, rec.EndedAt, rec.ExitCode, rec.OutputBlob,
	)
	return err
}

func (s *Store) FinishJob(sessionID, jobID, status string, endedAt int64, exitCode *int, outputBlob string) error {
	var blob any
	if outputBlob != "" {
		blob = outputBlob
	}
	_, err := s.db.Exec(
		`UPDATE job SET status = ?, ended_at = ?, exit_code = ?, output_blob = ? WHERE session_id = ? AND job_id = ?`,
		status, endedAt, exitCode, blob, sessionID, jobID,
	)
	return err
}

func (s *Store) ListJobs(sessionID string) ([]JobRecord, error) {
	rows, err := s.db.Query(
		`SELECT job_id, session_id, call_id, kind, pgid, status, started_at, ended_at, exit_code, output_blob FROM job WHERE session_id = ? ORDER BY started_at ASC, job_id ASC`,
		sessionID,
	)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []JobRecord{}
	for rows.Next() {
		var r JobRecord
		var ended sql.NullInt64
		var exitCode sql.NullInt64
		var output sql.NullString
		if err := rows.Scan(&r.JobID, &r.SessionID, &r.CallID, &r.Kind, &r.PGID, &r.Status, &r.StartedAt, &ended, &exitCode, &output); err != nil {
			return nil, err
		}
		if ended.Valid {
			v := ended.Int64
			r.EndedAt = &v
		}
		if exitCode.Valid {
			v := int(exitCode.Int64)
			r.ExitCode = &v
		}
		if output.Valid {
			v := output.String
			r.OutputBlob = &v
		}
		out = append(out, r)
	}
	return out, rows.Err()
}

func (s *Store) RecordBlobRef(sessionID string, seq int, hash string, size int64, kind string) error {
	tx, err := s.db.Begin()
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback() }()
	if _, err := tx.Exec(
		`INSERT OR IGNORE INTO blob (hash, size, kind, created_at) VALUES (?, ?, ?, ?)`,
		hash, size, kind, time.Now().UnixMilli(),
	); err != nil {
		return err
	}
	if _, err := tx.Exec(
		`INSERT OR IGNORE INTO blob_ref (hash, session_id, seq) VALUES (?, ?, ?)`,
		hash, sessionID, seq,
	); err != nil {
		return err
	}
	return tx.Commit()
}

func (s *Store) GetJob(sessionID, jobID string) (JobRecord, bool, error) {
	var r JobRecord
	var ended sql.NullInt64
	var exitCode sql.NullInt64
	var output sql.NullString
	err := s.db.QueryRow(
		`SELECT job_id, session_id, call_id, kind, pgid, status, started_at, ended_at, exit_code, output_blob FROM job WHERE session_id = ? AND job_id = ?`,
		sessionID, jobID,
	).Scan(&r.JobID, &r.SessionID, &r.CallID, &r.Kind, &r.PGID, &r.Status, &r.StartedAt, &ended, &exitCode, &output)
	if errors.Is(err, sql.ErrNoRows) {
		return JobRecord{}, false, nil
	}
	if err != nil {
		return JobRecord{}, false, err
	}
	if ended.Valid {
		v := ended.Int64
		r.EndedAt = &v
	}
	if exitCode.Valid {
		v := int(exitCode.Int64)
		r.ExitCode = &v
	}
	if output.Valid {
		v := output.String
		r.OutputBlob = &v
	}
	return r, true, nil
}
