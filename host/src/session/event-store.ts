import { DatabaseSync } from 'node:sqlite';
import { canonicalJson } from '../../../protocol/src/canonical.ts';
import type { SessionId } from '../../../protocol/src/core.ts';
import { SESSION_FORMAT_VERSION } from '../../../protocol/src/core.ts';
import type { EventInput, SessionEvent, SessionEventType } from '../../../protocol/src/events.ts';
import { validateEventInput } from '../../../protocol/src/events.ts';

export class EventStoreError extends Error {
  constructor(message: string) {
    super(message);
    this.name = 'EventStoreError';
  }
}

const SCHEMA_SQL = `
CREATE TABLE IF NOT EXISTS session (
  id TEXT PRIMARY KEY,
  format_version INTEGER NOT NULL,
  header_json TEXT NOT NULL,
  workspace_roots_json TEXT NOT NULL,
  parent_id TEXT,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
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
  status TEXT NOT NULL,
  admitted_at INTEGER NOT NULL,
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
`;

interface EventRow {
  seq: number;
  time: number;
  type: string;
  payload_json: string;
  ignorable: number;
  surface_op_json: string | null;
  source_event_seqs_json: string | null;
}

export interface OpenSessionOptions {
  header?: unknown;
  parentId?: string | null;
}

/**
 * SQLite-backed append-only session event store (§2.4). Only INSERT is allowed
 * on `event`; triggers abort UPDATE and DELETE. Seq assignment is contiguous
 * and happens inside one IMMEDIATE transaction per append call.
 */
export class EventStore {
  private readonly db: DatabaseSync;

  constructor(path = ':memory:') {
    this.db = new DatabaseSync(path);
    this.db.exec('PRAGMA foreign_keys = ON;');
    if (path !== ':memory:') {
      this.db.exec('PRAGMA journal_mode = WAL; PRAGMA synchronous = FULL;');
    }
    this.db.exec(SCHEMA_SQL);
  }

  openSession(id: SessionId, workspaceRoots: string[], options: OpenSessionOptions = {}): void {
    if (this.hasSession(id)) return;
    const now = Date.now();
    this.db
      .prepare(
        `INSERT INTO session (id, format_version, header_json, workspace_roots_json, parent_id, created_at, updated_at)
         VALUES (?, ?, ?, ?, ?, ?, ?)`,
      )
      .run(
        id,
        SESSION_FORMAT_VERSION,
        canonicalJson((options.header ?? {}) as never),
        canonicalJson(workspaceRoots),
        options.parentId ?? null,
        now,
        now,
      );
  }

  hasSession(id: SessionId): boolean {
    const row = this.db.prepare('SELECT 1 AS present FROM session WHERE id = ?').get(id) as
      | { present: number }
      | undefined;
    return row !== undefined;
  }

  nextSeq(sessionId: SessionId): number {
    const row = this.db
      .prepare('SELECT COALESCE(MAX(seq), -1) AS max_seq FROM event WHERE session_id = ?')
      .get(sessionId) as { max_seq: number };
    return Number(row.max_seq) + 1;
  }

  append(sessionId: SessionId, events: EventInput[]): number[] {
    if (events.length === 0) return [];
    for (const input of events) validateEventInput(input);

    this.db.exec('BEGIN IMMEDIATE');
    try {
      if (!this.hasSession(sessionId)) {
        throw new EventStoreError(`unknown session: ${sessionId}`);
      }
      let next = this.nextSeq(sessionId);
      const insert = this.db.prepare(
        `INSERT INTO event (session_id, seq, type, time, payload_json, ignorable, surface_op_json, source_event_seqs_json)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?)`,
      );
      const seqs: number[] = [];
      for (const input of events) {
        const seq = next;
        next += 1;
        insert.run(
          sessionId,
          seq,
          input.type,
          input.time ?? Date.now(),
          JSON.stringify(input.data),
          input.ignorable === true ? 1 : 0,
          input.surfaceOp === undefined ? null : JSON.stringify(input.surfaceOp),
          input.sourceEventSeqs === undefined ? null : JSON.stringify(input.sourceEventSeqs),
        );
        seqs.push(seq);
      }
      this.db.exec('COMMIT');
      return seqs;
    } catch (error) {
      try {
        this.db.exec('ROLLBACK');
      } catch {
        // The original error is more useful than a rollback failure.
      }
      throw error;
    }
  }

  readAll(sessionId: SessionId): SessionEvent[] {
    const rows = this.db
      .prepare(
        `SELECT seq, time, type, payload_json, ignorable, surface_op_json, source_event_seqs_json
         FROM event WHERE session_id = ? ORDER BY seq ASC`,
      )
      .all(sessionId) as unknown as EventRow[];
    return rows.map((row) => {
      const base: Record<string, unknown> = {
        seq: Number(row.seq),
        time: Number(row.time),
        type: row.type as SessionEventType,
        data: JSON.parse(row.payload_json) as unknown,
      };
      if (row.ignorable === 1) base.ignorable = true;
      if (row.surface_op_json !== null) {
        base.surfaceOp = JSON.parse(row.surface_op_json) as unknown;
        if (row.source_event_seqs_json !== null) {
          base.sourceEventSeqs = JSON.parse(row.source_event_seqs_json) as unknown;
        }
      }
      return base as unknown as SessionEvent;
    });
  }

  close(): void {
    this.db.close();
  }
}
