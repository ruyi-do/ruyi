import { randomUUID } from 'node:crypto';
import { DatabaseSync } from 'node:sqlite';
import { canonicalJson } from '../../../protocol/src/canonical.ts';
import type { InputDelivery, SessionId } from '../../../protocol/src/core.ts';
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
  archived_at INTEGER,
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

interface InputRow {
  input_id: string;
  session_id: string;
  delivery: string;
  kind: string;
  idempotency_key: string;
  content_json: string;
  source_json: string | null;
  status: string;
  admitted_at: number;
  admitted_seq: number | null;
  promoted_seq: number | null;
  reason: string | null;
}

export type InboxKind = 'prompt' | 'control' | 'system';
export type InboxStatus = 'admitted' | 'promoted' | 'cancelled';
export type ClaimBoundary = 'step' | 'idle';

export interface InputRecord {
  inputId: string;
  sessionId: string;
  delivery: InputDelivery;
  kind: InboxKind;
  idempotencyKey: string;
  content: unknown;
  source: unknown;
  status: InboxStatus;
  admittedAt: number;
  admittedSeq: number | null;
  promotedSeq: number | null;
  reason: string | null;
}

export interface AdmitInputParams {
  inputId?: string;
  delivery: InputDelivery;
  kind?: InboxKind;
  idempotencyKey?: string;
  content?: unknown;
  source?: unknown;
  time?: number;
}

export interface AdmitInputResult {
  input: InputRecord;
  duplicate: boolean;
}

export interface ClaimInputResult {
  input: InputRecord;
  eventSeq: number;
}

export type SessionEventListener = (sessionId: SessionId, event: SessionEvent) => void;

export interface OpenSessionOptions {
  header?: unknown;
  parentId?: string | null;
}

function parseInputRow(row: InputRow): InputRecord {
  return {
    inputId: row.input_id,
    sessionId: row.session_id,
    delivery: row.delivery as InputDelivery,
    kind: row.kind as InboxKind,
    idempotencyKey: row.idempotency_key,
    content: JSON.parse(row.content_json) as unknown,
    source: row.source_json !== null && row.source_json !== undefined ? (JSON.parse(row.source_json) as unknown) : { kind: 'user' },
    status: row.status as InboxStatus,
    admittedAt: Number(row.admitted_at),
    admittedSeq: row.admitted_seq === null ? null : Number(row.admitted_seq),
    promotedSeq: row.promoted_seq === null ? null : Number(row.promoted_seq),
    reason: row.reason,
  };
}

function eventFromRow(row: EventRow): SessionEvent {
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
}

function inputText(content: unknown): string {
  if (typeof content === 'object' && content !== null) {
    const text = (content as Record<string, unknown>)['text'];
    if (typeof text === 'string') return text;
  }
  return '';
}

/**
 * SQLite-backed append-only session event store plus durable Inbox (§2.4, §2.5).
 * Only INSERT is allowed on `event`; triggers abort UPDATE and DELETE. Seq
 * assignment happens inside one IMMEDIATE transaction per write call. Input
 * admission/promotion/cancellation append their log events in the same
 * transaction as the inbox row change.
 */
export class EventStore {
  private readonly db: DatabaseSync;
  private readonly listeners = new Set<SessionEventListener>();

  constructor(path = ':memory:') {
    this.db = new DatabaseSync(path);
    this.db.exec('PRAGMA foreign_keys = ON;');
    if (path !== ':memory:') {
      this.db.exec('PRAGMA journal_mode = WAL; PRAGMA synchronous = FULL;');
    }
    this.db.exec(SCHEMA_SQL);
    const columns = this.db.prepare('PRAGMA table_info(input)').all() as unknown as { name: string }[];
    if (!columns.some((column) => column.name === 'source_json')) {
      this.db.exec('ALTER TABLE input ADD COLUMN source_json TEXT');
    }
    const sessionColumns = this.db.prepare('PRAGMA table_info(session)').all() as unknown as { name: string }[];
    if (!sessionColumns.some((column) => column.name === 'archived_at')) {
      this.db.exec('ALTER TABLE session ADD COLUMN archived_at INTEGER');
    }
  }

  onEvent(listener: SessionEventListener): () => void {
    this.listeners.add(listener);
    return () => {
      this.listeners.delete(listener);
    };
  }

  private emit(sessionId: SessionId, events: SessionEvent[]): void {
    for (const event of events) {
      for (const listener of [...this.listeners]) {
        try {
          listener(sessionId, event);
        } catch {
          // Observers must not turn a committed append into a failure.
        }
      }
    }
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

  getSession(id: SessionId): {
    sessionId: SessionId;
    workspaceRoots: string[];
    header: unknown;
    parentId: string | null;
    archivedAt: number | null;
    createdAt: number;
  } | undefined {
    const row = this.db
      .prepare('SELECT id, workspace_roots_json, header_json, parent_id, archived_at, created_at FROM session WHERE id = ?')
      .get(id) as
      | {
          id: string;
          workspace_roots_json: string;
          header_json: string;
          parent_id: string | null;
          archived_at: number | null;
          created_at: number;
        }
      | undefined;
    if (row === undefined) return undefined;
    return {
      sessionId: row.id as SessionId,
      workspaceRoots: JSON.parse(row.workspace_roots_json) as string[],
      header: JSON.parse(row.header_json) as unknown,
      parentId: row.parent_id,
      archivedAt: row.archived_at === null ? null : Number(row.archived_at),
      createdAt: Number(row.created_at),
    };
  }

  /**
   * Fork a session for subagent execution (§2.1, §8.3). Copies events up to
   * `upToSeq` (inclusive) into the child session and appends `session/end-seed`
   * marking the inheritance boundary.
   */
  forkSession(
    parentId: SessionId,
    childId: SessionId,
    options: { upToSeq?: number; header?: unknown; inherited?: boolean; time?: number } = {},
  ): { childId: SessionId; copiedEvents: number; endSeedSeq: number } {
    this.db.exec('BEGIN IMMEDIATE');
    try {
      const parent = this.getSession(parentId);
      if (parent === undefined) {
        throw new EventStoreError(`unknown parent session: ${parentId}`);
      }
      if (this.hasSession(childId)) {
        throw new EventStoreError(`session already exists: ${childId}`);
      }
      const now = options.time ?? Date.now();
      const mergedHeader = options.header ?? parent.header ?? {};
      this.db
        .prepare(
          `INSERT INTO session (id, format_version, header_json, workspace_roots_json, parent_id, created_at, updated_at)
           VALUES (?, ?, ?, ?, ?, ?, ?)`,
        )
        .run(
          childId,
          SESSION_FORMAT_VERSION,
          canonicalJson(mergedHeader as never),
          canonicalJson(parent.workspaceRoots),
          parentId,
          now,
          now,
        );
      const sourceEvents = this.db
        .prepare(
          options.upToSeq !== undefined
            ? `SELECT seq, type, time, payload_json, ignorable, surface_op_json, source_event_seqs_json
               FROM event WHERE session_id = ? AND seq <= ? ORDER BY seq ASC`
            : `SELECT seq, type, time, payload_json, ignorable, surface_op_json, source_event_seqs_json
               FROM event WHERE session_id = ? ORDER BY seq ASC`,
        )
        .all(...(options.upToSeq !== undefined ? [parentId, options.upToSeq] : [parentId])) as unknown as EventRow[];
      const insert = this.eventInsertStatement();
      let next = 0;
      for (const row of sourceEvents) {
        insert.run(
          childId,
          next,
          row.type,
          row.time,
          row.payload_json,
          row.ignorable,
          row.surface_op_json,
          row.source_event_seqs_json,
        );
        this.indexBlobRefs(childId, next, JSON.parse(row.payload_json) as unknown, row.payload_json);
        next += 1;
      }
      const endSeedSeq = next;
      const endSeedEvent = this.insertEventRow(
        insert,
        childId,
        endSeedSeq,
        {
          type: 'session/end-seed',
          data: options.inherited === false ? {} : { inherited: true },
        },
        now,
      );
      this.db.exec('COMMIT');
      this.emit(childId, [endSeedEvent]);
      return { childId, copiedEvents: sourceEvents.length, endSeedSeq };
    } catch (error) {
      try {
        this.db.exec('ROLLBACK');
      } catch {
        // ignore rollback failure
      }
      throw error;
    }
  }

  listSessions(options: { includeArchived?: boolean } = {}): {
    sessionId: SessionId;
    workspaceRoots: string[];
    archivedAt: number | null;
    createdAt: number;
  }[] {
    const includeArchived = options.includeArchived ?? true;
    const rows = this.db
      .prepare(
        includeArchived
          ? 'SELECT id, workspace_roots_json, archived_at, created_at FROM session ORDER BY created_at ASC, id ASC'
          : 'SELECT id, workspace_roots_json, archived_at, created_at FROM session WHERE archived_at IS NULL ORDER BY created_at ASC, id ASC',
      )
      .all() as unknown as { id: string; workspace_roots_json: string; archived_at: number | null; created_at: number }[];
    return rows.map((row) => ({
      sessionId: row.id as SessionId,
      workspaceRoots: JSON.parse(row.workspace_roots_json) as string[],
      archivedAt: row.archived_at === null ? null : Number(row.archived_at),
      createdAt: Number(row.created_at),
    }));
  }

  /** Archive (or unarchive) a session without deleting its audit log (§8.3). */
  archiveSession(
    sessionId: SessionId,
    options: { archived?: boolean; now?: number } = {},
  ): { sessionId: SessionId; archivedAt: number | null } {
    if (!this.hasSession(sessionId)) throw new EventStoreError(`unknown session: ${sessionId}`);
    const now = options.now ?? Date.now();
    const archivedAt = options.archived === false ? null : now;
    this.db
      .prepare('UPDATE session SET archived_at = ?, updated_at = ? WHERE id = ?')
      .run(archivedAt, now, sessionId);
    return { sessionId, archivedAt };
  }

  /**
   * Delete a session and all its events, inputs, snapshots, reverts and jobs
   * inside one transaction (§8.3). Temporarily drops and restores the
   * append-only `event_no_delete` trigger so normal appends stay protected.
   */
  deleteSession(sessionId: SessionId): boolean {
    if (!this.hasSession(sessionId)) return false;
    this.db.exec('BEGIN IMMEDIATE');
    try {
      this.db.exec('DROP TRIGGER IF EXISTS event_no_delete;');
      this.db.prepare('DELETE FROM event WHERE session_id = ?').run(sessionId);
      this.db.prepare('DELETE FROM input WHERE session_id = ?').run(sessionId);
      this.db.prepare('DELETE FROM snapshot WHERE session_id = ?').run(sessionId);
      this.db.prepare('DELETE FROM revert WHERE session_id = ?').run(sessionId);
      this.db.prepare('DELETE FROM job WHERE session_id = ?').run(sessionId);
      this.db.prepare('DELETE FROM blob_ref WHERE session_id = ?').run(sessionId);
      this.db.prepare('DELETE FROM session WHERE id = ?').run(sessionId);
      this.db.exec(`
        CREATE TRIGGER IF NOT EXISTS event_no_delete
        BEFORE DELETE ON event
        BEGIN
          SELECT RAISE(ABORT, 'event log is append-only');
        END;
      `);
      this.db.exec('COMMIT');
      return true;
    } catch (error) {
      try {
        this.db.exec('ROLLBACK');
      } catch {
        // ignore rollback failure
      }
      throw error;
    }
  }

  /** Export a full session bundle including events and referenced blob manifest (§8.3). */
  exportSession(sessionId: SessionId): {
    session: {
      sessionId: SessionId;
      workspaceRoots: string[];
      header: unknown;
      parentId: string | null;
      archivedAt: number | null;
      createdAt: number;
    };
    events: SessionEvent[];
    inputs: InputRecord[];
    reverts: { targetSeq: number; snapshotId: string; status: string }[];
    jobs: ReturnType<EventStore['listJobs']>;
    blobs: { hash: string; size: number; kind: string; createdAt: number }[];
  } {
    const session = this.getSession(sessionId);
    if (session === undefined) throw new EventStoreError(`unknown session: ${sessionId}`);
    const events = this.readAll(sessionId);
    const inputs = this.listInputs(sessionId);
    const reverts = this.listReverts(sessionId);
    const jobs = this.listJobs(sessionId);
    const refs = this.listReferencedBlobHashesForSession(sessionId);
    const blobs = this.listBlobs().filter((b) => refs.has(b.hash));
    return { session, events, inputs, reverts, jobs, blobs };
  }

  /** Export a session as JSONL (session header line, event lines, blob manifest line, §8.3). */
  exportSessionJsonl(sessionId: SessionId): string {
    const bundle = this.exportSession(sessionId);
    const lines: string[] = [
      JSON.stringify({ record: 'session', ...bundle.session }),
      ...bundle.events.map((event) => JSON.stringify({ record: 'event', ...event })),
      JSON.stringify({ record: 'blobs', blobs: bundle.blobs }),
    ];
    return `${lines.join('\n')}\n`;
  }

  nextSeq(sessionId: SessionId): number {
    const row = this.db
      .prepare('SELECT COALESCE(MAX(seq), -1) AS max_seq FROM event WHERE session_id = ?')
      .get(sessionId) as { max_seq: number };
    return Number(row.max_seq) + 1;
  }

  private indexBlobRefs(sessionId: SessionId, seq: number, rawData: unknown, serialized: string): void {
    const explicitRefs = new Set<string>();
    if (typeof rawData === 'object' && rawData !== null && !Array.isArray(rawData)) {
      const data = rawData as Record<string, unknown>;
      const hex64 = /^[a-f0-9]{64}$/;
      if (typeof data['resultRef'] === 'string' && hex64.test(data['resultRef'])) {
        explicitRefs.add(data['resultRef']);
      }
      if (typeof data['outputBlob'] === 'string' && hex64.test(data['outputBlob'])) {
        explicitRefs.add(data['outputBlob']);
      }
    }
    for (const match of serialized.matchAll(/blob:([a-f0-9]{64})/g)) {
      if (match[1]) explicitRefs.add(match[1]);
    }
    if (explicitRefs.size > 0) {
      const insertRef = this.db.prepare(
        'INSERT OR IGNORE INTO blob_ref (hash, session_id, seq) VALUES (?, ?, ?)',
      );
      for (const hash of explicitRefs) {
        insertRef.run(hash, sessionId, seq);
      }
    }
  }

  private insertEventRow(
    insert: ReturnType<DatabaseSync['prepare']>,
    sessionId: SessionId,
    seq: number,
    input: EventInput,
    time: number,
  ): SessionEvent {
    const serialized = JSON.stringify(input.data);
    insert.run(
      sessionId,
      seq,
      input.type,
      time,
      serialized,
      input.ignorable === true ? 1 : 0,
      input.surfaceOp === undefined ? null : JSON.stringify(input.surfaceOp),
      input.sourceEventSeqs === undefined ? null : JSON.stringify(input.sourceEventSeqs),
    );
    this.indexBlobRefs(sessionId, seq, input.data, serialized);
    const base: Record<string, unknown> = { seq, time, type: input.type, data: input.data };
    if (input.ignorable === true) base.ignorable = true;
    if (input.surfaceOp !== undefined) {
      base.surfaceOp = input.surfaceOp;
      if (input.sourceEventSeqs !== undefined) base.sourceEventSeqs = input.sourceEventSeqs;
    }
    return base as unknown as SessionEvent;
  }

  private eventInsertStatement(): ReturnType<DatabaseSync['prepare']> {
    return this.db.prepare(
      `INSERT INTO event (session_id, seq, type, time, payload_json, ignorable, surface_op_json, source_event_seqs_json)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?)`,
    );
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
      const insert = this.eventInsertStatement();
      const seqs: number[] = [];
      const committed: SessionEvent[] = [];
      for (const input of events) {
        const seq = next;
        const time = input.time ?? Date.now();
        next += 1;
        committed.push(this.insertEventRow(insert, sessionId, seq, input, time));
        seqs.push(seq);
      }
      // Appending a user/message with inputId promotes the admitted inbox row in
      // the same transaction (kernel claim -> log user/message flow, §2.5).
      for (let i = 0; i < events.length; i += 1) {
        const input = events[i];
        if (input === undefined || input.type !== 'user/message') continue;
        const data = input.data as { inputId?: unknown };
        if (typeof data.inputId !== 'string') continue;
        const row = this.db
          .prepare('SELECT status FROM input WHERE session_id = ? AND input_id = ?')
          .get(sessionId, data.inputId) as { status: string } | undefined;
        if (row === undefined) {
          throw new EventStoreError(`user/message references unknown inputId: ${data.inputId}`);
        }
        if (row.status !== 'admitted') {
          throw new EventStoreError(`input ${data.inputId} is ${row.status}, not admitted`);
        }
        this.db
          .prepare("UPDATE input SET status = 'promoted', promoted_seq = ? WHERE session_id = ? AND input_id = ?")
          .run(seqs[i] as number, sessionId, data.inputId);
      }
      this.db.exec('COMMIT');
      this.emit(sessionId, committed);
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
    return rows.map(eventFromRow);
  }

  // ---- Durable Inbox (§2.5) ------------------------------------------------

  private findInputByKey(sessionId: SessionId, idempotencyKey: string): InputRecord | undefined {
    const row = this.db
      .prepare('SELECT * FROM input WHERE session_id = ? AND idempotency_key = ?')
      .get(sessionId, idempotencyKey) as unknown as InputRow | undefined;
    return row === undefined ? undefined : parseInputRow(row);
  }

  /** Read-only selection of the next eligible admitted input (no state change). */
  peekInput(sessionId: SessionId, boundary: ClaimBoundary): InputRecord | null {
    if (!this.hasSession(sessionId)) throw new EventStoreError(`unknown session: ${sessionId}`);
    const row = (
      boundary === 'step'
        ? this.db
            .prepare(
              `SELECT * FROM input WHERE session_id = ? AND status = 'admitted' AND delivery = 'steer'
               ORDER BY admitted_at ASC, rowid ASC LIMIT 1`,
            )
            .get(sessionId)
        : this.db
            .prepare(
              `SELECT * FROM input WHERE session_id = ? AND status = 'admitted'
               ORDER BY CASE delivery WHEN 'steer' THEN 0 ELSE 1 END, admitted_at ASC, rowid ASC LIMIT 1`,
            )
            .get(sessionId)
    ) as unknown as InputRow | undefined;
    return row === undefined ? null : parseInputRow(row);
  }

  getInput(sessionId: SessionId, inputId: string): InputRecord | undefined {
    const row = this.db
      .prepare('SELECT * FROM input WHERE session_id = ? AND input_id = ?')
      .get(sessionId, inputId) as unknown as InputRow | undefined;
    return row === undefined ? undefined : parseInputRow(row);
  }

  listInputs(sessionId: SessionId, status?: InboxStatus): InputRecord[] {
    const rows = (
      status === undefined
        ? this.db
            .prepare('SELECT * FROM input WHERE session_id = ? ORDER BY admitted_at ASC, rowid ASC')
            .all(sessionId)
        : this.db
            .prepare('SELECT * FROM input WHERE session_id = ? AND status = ? ORDER BY admitted_at ASC, rowid ASC')
            .all(sessionId, status)
    ) as unknown as InputRow[];
    return rows.map(parseInputRow);
  }

  /**
   * Persist an input before acknowledging it (durable Inbox). Appends
   * `input/admitted` in the same transaction. A repeated idempotencyKey within
   * the session returns the original row with `duplicate: true` and appends nothing.
   */
  admitInput(sessionId: SessionId, params: AdmitInputParams): AdmitInputResult {
    if (!this.hasSession(sessionId)) throw new EventStoreError(`unknown session: ${sessionId}`);
    if (params.delivery !== 'steer' && params.delivery !== 'queue') {
      throw new EventStoreError(`invalid delivery: ${String(params.delivery)}`);
    }
    const kind: InboxKind = params.kind ?? 'prompt';
    if (kind !== 'prompt' && kind !== 'control' && kind !== 'system') {
      throw new EventStoreError(`invalid input kind: ${String(kind)}`);
    }
    const idempotencyKey = params.idempotencyKey ?? `idem_${randomUUID()}`;
    if (idempotencyKey.length === 0 || idempotencyKey.length > 200) {
      throw new EventStoreError('idempotencyKey must be 1..200 characters');
    }
    const content = params.content ?? {};
    let contentJson: string;
    try {
      contentJson = JSON.stringify(content);
    } catch (error) {
      throw new EventStoreError(`content is not JSON-serializable: ${(error as Error).message}`);
    }
    if (contentJson === undefined) throw new EventStoreError('content is not JSON-serializable');

    const existing = this.findInputByKey(sessionId, idempotencyKey);
    if (existing !== undefined) return { input: existing, duplicate: true };

    const inputId = params.inputId ?? `inp_${randomUUID()}`;
    const now = params.time ?? Date.now();
    const source = params.source ?? { kind: 'user' };
    let sourceJson: string;
    try {
      sourceJson = JSON.stringify(source);
    } catch (error) {
      throw new EventStoreError(`source is not JSON-serializable: ${(error as Error).message}`);
    }
    if (sourceJson === undefined) throw new EventStoreError('source is not JSON-serializable');

    this.db.exec('BEGIN IMMEDIATE');
    let committedEvent: SessionEvent | undefined;
    try {
      const raced = this.findInputByKey(sessionId, idempotencyKey);
      if (raced !== undefined) {
        this.db.exec('COMMIT');
        return { input: raced, duplicate: true };
      }
      const seq = this.nextSeq(sessionId);
      const eventInput: EventInput = {
        type: 'input/admitted',
        data: {
          inputId: inputId as never,
          delivery: params.delivery,
          kind,
          source: source as never,
          idempotencyKey,
          content: content as never,
        },
        time: now,
      };
      validateEventInput(eventInput);
      const insert = this.eventInsertStatement();
      committedEvent = this.insertEventRow(insert, sessionId, seq, eventInput, now);
      this.db
        .prepare(
          `INSERT INTO input (session_id, input_id, delivery, kind, idempotency_key, content_json, source_json, status, admitted_at, admitted_seq)
           VALUES (?, ?, ?, ?, ?, ?, ?, 'admitted', ?, ?)`,
        )
        .run(sessionId, inputId, params.delivery, kind, idempotencyKey, contentJson, sourceJson, now, seq);
      this.db.exec('COMMIT');
      const row = this.getInput(sessionId, inputId);
      if (row === undefined) throw new EventStoreError('admitted input row disappeared');
      this.emit(sessionId, [committedEvent]);
      return { input: row, duplicate: false };
    } catch (error) {
      try {
        this.db.exec('ROLLBACK');
      } catch {
        // ignore rollback failure
      }
      throw error;
    }
  }

  /**
   * Claim one admitted input at a delivery boundary. `step` (safe step boundary)
   * takes the oldest admitted steer input; `idle` takes one admissible input
   * (steer first, then queue). Promotion appends a surface `user/message`
   * (sourceEventSeqs = [admittedSeq]) and marks the row promoted atomically.
   */
  claimInput(sessionId: SessionId, boundary: ClaimBoundary): ClaimInputResult | null {
    if (!this.hasSession(sessionId)) throw new EventStoreError(`unknown session: ${sessionId}`);
    this.db.exec('BEGIN IMMEDIATE');
    let committed: SessionEvent | undefined;
    let promoted: InputRecord | undefined;
    try {
      // Mid-turn `step` boundaries never inject `system` recovery notices or `control` inputs;
      // recovery notices stay queued as `system` inputs for the next `idle` boundary.
      const row = (
        boundary === 'step'
          ? this.db
              .prepare(
                `SELECT * FROM input WHERE session_id = ? AND status = 'admitted' AND kind = 'prompt' AND delivery = 'steer'
                 ORDER BY admitted_at ASC, rowid ASC LIMIT 1`,
              )
              .get(sessionId)
          : this.db
              .prepare(
                `SELECT * FROM input WHERE session_id = ? AND status = 'admitted' AND kind IN ('prompt', 'system')
                 ORDER BY CASE delivery WHEN 'steer' THEN 0 ELSE 1 END, admitted_at ASC, rowid ASC LIMIT 1`,
              )
              .get(sessionId)
      ) as unknown as InputRow | undefined;
      if (row === undefined) {
        this.db.exec('COMMIT');
        return null;
      }
      const record = parseInputRow(row);
      const seq = this.nextSeq(sessionId);
      const now = Date.now();
      const rawSourceKind =
        typeof record.source === 'object' && record.source !== null && !Array.isArray(record.source)
          ? (record.source as Record<string, unknown>)['kind']
          : undefined;
      const sourceKind =
        record.kind === 'system'
          ? rawSourceKind === 'job-notice'
            ? 'job-notice'
            : rawSourceKind === 'policy-notice' || rawSourceKind === 'recovery-notice'
              ? 'policy-notice'
              : 'inject'
          : record.delivery === 'steer'
            ? 'steer'
            : 'queue';
      const eventInput: EventInput = {
        type: 'user/message',
        data: {
          content: [{ type: 'text', text: inputText(record.content) }],
          source: { kind: sourceKind, inputId: record.inputId as never },
          inputId: record.inputId as never,
          delivery: record.delivery,
        },
        surfaceOp: 'append',
        ...(record.admittedSeq !== null ? { sourceEventSeqs: [record.admittedSeq] } : {}),
        time: now,
      };
      validateEventInput(eventInput);
      const insert = this.eventInsertStatement();
      committed = this.insertEventRow(insert, sessionId, seq, eventInput, now);
      this.db
        .prepare("UPDATE input SET status = 'promoted', promoted_seq = ? WHERE session_id = ? AND input_id = ?")
        .run(seq, sessionId, record.inputId);
      this.db.exec('COMMIT');
      promoted = this.getInput(sessionId, record.inputId);
      if (promoted === undefined) throw new EventStoreError('promoted input row disappeared');
      this.emit(sessionId, [committed]);
      return { input: promoted, eventSeq: Number(committed.seq) };
    } catch (error) {
      try {
        this.db.exec('ROLLBACK');
      } catch {
        // ignore rollback failure
      }
      throw error;
    }
  }

  cancelInput(sessionId: SessionId, inputId: string, reason = 'cancelled'): boolean {
    if (!this.hasSession(sessionId)) throw new EventStoreError(`unknown session: ${sessionId}`);
    const record = this.getInput(sessionId, inputId);
    if (record === undefined || record.status !== 'admitted') return false;
    this.db.exec('BEGIN IMMEDIATE');
    let committed: SessionEvent | undefined;
    try {
      const seq = this.nextSeq(sessionId);
      const now = Date.now();
      const eventInput: EventInput = {
        type: 'input/cancelled',
        data: { inputId: record.inputId as never, reason },
        time: now,
      };
      validateEventInput(eventInput);
      const insert = this.eventInsertStatement();
      committed = this.insertEventRow(insert, sessionId, seq, eventInput, now);
      this.db
        .prepare("UPDATE input SET status = 'cancelled', reason = ? WHERE session_id = ? AND input_id = ?")
        .run(reason, sessionId, inputId);
      this.db.exec('COMMIT');
      this.emit(sessionId, [committed]);
      return true;
    } catch (error) {
      try {
        this.db.exec('ROLLBACK');
      } catch {
        // ignore rollback failure
      }
      throw error;
    }
  }

  getJob(jobId: string): {
    jobId: string;
    sessionId: string;
    callId: string;
    kind: string;
    pid: number | null;
    pgid: number | null;
    status: string;
    startedAt: number;
    endedAt: number | null;
    exitCode: number | null;
    outputBlob: string | null;
  } | undefined {
    const row = this.db.prepare('SELECT * FROM job WHERE job_id = ?').get(jobId) as
      | {
          job_id: string;
          session_id: string;
          call_id: string;
          kind: string;
          pid: number | null;
          pgid: number | null;
          status: string;
          started_at: number;
          ended_at: number | null;
          exit_code: number | null;
          output_blob: string | null;
        }
      | undefined;
    if (row === undefined) return undefined;
    return {
      jobId: row.job_id,
      sessionId: row.session_id,
      callId: row.call_id,
      kind: row.kind,
      pid: row.pid === null ? null : Number(row.pid),
      pgid: row.pgid === null ? null : Number(row.pgid),
      status: row.status,
      startedAt: Number(row.started_at),
      endedAt: row.ended_at === null ? null : Number(row.ended_at),
      exitCode: row.exit_code === null ? null : Number(row.exit_code),
      outputBlob: row.output_blob,
    };
  }

  insertJob(params: {
    jobId: string;
    sessionId: SessionId;
    callId: string;
    kind: 'shell' | 'pty';
    pid?: number | null;
    pgid?: number | null;
    status?: string;
    startedAt?: number;
  }): void {
    this.db
      .prepare(
        `INSERT INTO job (job_id, session_id, call_id, kind, pid, pgid, status, started_at)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?)`,
      )
      .run(
        params.jobId,
        params.sessionId,
        params.callId,
        params.kind,
        params.pid ?? null,
        params.pgid ?? null,
        params.status ?? 'running',
        params.startedAt ?? Date.now(),
      );
  }

  markJobStatus(jobId: string, status: string, endedAt: number | null = null): void {
    this.db
      .prepare('UPDATE job SET status = ?, ended_at = ? WHERE job_id = ?')
      .run(status, endedAt, jobId);
  }

  insertSnapshot(params: {
    snapshotId: string;
    sessionId: SessionId;
    turn: number;
    step: number;
    phase: 'pre' | 'post';
    repoOid: string;
  }): void {
    this.db
      .prepare(
        `INSERT OR REPLACE INTO snapshot (id, session_id, turn, step, phase, repo_oid)
         VALUES (?, ?, ?, ?, ?, ?)`,
      )
      .run(params.snapshotId, params.sessionId, params.turn, params.step, params.phase, params.repoOid);
  }

  getSnapshot(sessionId: SessionId, snapshotId: string): {
    snapshotId: string;
    sessionId: SessionId;
    turn: number;
    step: number;
    phase: 'pre' | 'post';
    repoOid: string;
  } | undefined {
    const row = this.db
      .prepare('SELECT id, session_id, turn, step, phase, repo_oid FROM snapshot WHERE session_id = ? AND id = ?')
      .get(sessionId, snapshotId) as
      | { id: string; session_id: string; turn: number; step: number; phase: string; repo_oid: string }
      | undefined;
    if (row === undefined) return undefined;
    return {
      snapshotId: row.id,
      sessionId: row.session_id as SessionId,
      turn: Number(row.turn),
      step: Number(row.step),
      phase: row.phase as 'pre' | 'post',
      repoOid: row.repo_oid,
    };
  }

  listSnapshots(sessionId: SessionId): {
    snapshotId: string;
    turn: number;
    step: number;
    phase: 'pre' | 'post';
    repoOid: string;
  }[] {
    const rows = this.db
      .prepare('SELECT id, turn, step, phase, repo_oid FROM snapshot WHERE session_id = ? ORDER BY rowid ASC')
      .all(sessionId) as unknown as { id: string; turn: number; step: number; phase: string; repo_oid: string }[];
    return rows.map((row) => ({
      snapshotId: row.id,
      turn: Number(row.turn),
      step: Number(row.step),
      phase: row.phase as 'pre' | 'post',
      repoOid: row.repo_oid,
    }));
  }

  deleteSnapshot(sessionId: SessionId, snapshotId: string): boolean {
    const info = this.db
      .prepare('DELETE FROM snapshot WHERE session_id = ? AND id = ?')
      .run(sessionId, snapshotId);
    return Number(info.changes ?? 0) > 0;
  }

  upsertRevert(sessionId: SessionId, targetSeq: number, snapshotId: string, status: string): void {
    this.db
      .prepare(
        `INSERT INTO revert (session_id, target_seq, snapshot_id, status)
         VALUES (?, ?, ?, ?)
         ON CONFLICT(session_id, target_seq) DO UPDATE SET snapshot_id = excluded.snapshot_id, status = excluded.status`,
      )
      .run(sessionId, targetSeq, snapshotId, status);
  }

  getRevert(sessionId: SessionId, targetSeq: number): {
    sessionId: SessionId;
    targetSeq: number;
    snapshotId: string;
    status: string;
  } | undefined {
    const row = this.db
      .prepare('SELECT session_id, target_seq, snapshot_id, status FROM revert WHERE session_id = ? AND target_seq = ?')
      .get(sessionId, targetSeq) as
      | { session_id: string; target_seq: number; snapshot_id: string; status: string }
      | undefined;
    if (row === undefined) return undefined;
    return {
      sessionId: row.session_id as SessionId,
      targetSeq: Number(row.target_seq),
      snapshotId: row.snapshot_id,
      status: row.status,
    };
  }

  listReverts(sessionId: SessionId): { targetSeq: number; snapshotId: string; status: string }[] {
    const rows = this.db
      .prepare('SELECT target_seq, snapshot_id, status FROM revert WHERE session_id = ? ORDER BY rowid ASC')
      .all(sessionId) as unknown as { target_seq: number; snapshot_id: string; status: string }[];
    return rows.map((row) => ({
      targetSeq: Number(row.target_seq),
      snapshotId: row.snapshot_id,
      status: row.status,
    }));
  }

  /** Mark a processed `control` inbox input as promoted with its resulting event seq. */
  promoteControlInput(sessionId: SessionId, inputId: string, promotedSeq: number): boolean {
    const info = this.db
      .prepare("UPDATE input SET status = 'promoted', promoted_seq = ? WHERE session_id = ? AND input_id = ? AND status = 'admitted'")
      .run(promotedSeq, sessionId, inputId);
    return Number(info.changes ?? 0) > 0;
  }

  insertBlob(hash: string, size: number, kind: string, createdAt = Date.now()): void {
    this.db
      .prepare('INSERT OR IGNORE INTO blob (hash, size, kind, created_at) VALUES (?, ?, ?, ?)')
      .run(hash, size, kind, createdAt);
  }

  getBlob(hash: string): { hash: string; size: number; kind: string; createdAt: number } | undefined {
    const row = this.db.prepare('SELECT hash, size, kind, created_at FROM blob WHERE hash = ?').get(hash) as
      | { hash: string; size: number; kind: string; created_at: number }
      | undefined;
    if (row === undefined) return undefined;
    return { hash: row.hash, size: Number(row.size), kind: row.kind, createdAt: Number(row.created_at) };
  }

  listBlobs(): { hash: string; size: number; kind: string; createdAt: number }[] {
    const rows = this.db
      .prepare('SELECT hash, size, kind, created_at FROM blob ORDER BY created_at ASC, hash ASC')
      .all() as unknown as { hash: string; size: number; kind: string; created_at: number }[];
    return rows.map((row) => ({
      hash: row.hash,
      size: Number(row.size),
      kind: row.kind,
      createdAt: Number(row.created_at),
    }));
  }

  deleteBlob(hash: string): boolean {
    const info = this.db.prepare('DELETE FROM blob WHERE hash = ?').run(hash);
    return Number(info.changes ?? 0) > 0;
  }

  totalBlobBytes(): number {
    const row = this.db.prepare('SELECT COALESCE(SUM(size), 0) AS total FROM blob').get() as { total: number };
    return Number(row.total);
  }

  /** Collect explicit sha256 blob hashes indexed in `blob_ref` or `job.output_blob` for one session. */
  listReferencedBlobHashesForSession(sessionId: SessionId): Set<string> {
    const refs = new Set<string>();
    const refRows = this.db
      .prepare('SELECT DISTINCT hash FROM blob_ref WHERE session_id = ?')
      .all(sessionId) as unknown as { hash: string }[];
    for (const row of refRows) refs.add(row.hash);
    const jobRows = this.db
      .prepare('SELECT DISTINCT output_blob FROM job WHERE session_id = ? AND output_blob IS NOT NULL')
      .all(sessionId) as unknown as { output_blob: string }[];
    for (const row of jobRows) refs.add(row.output_blob);
    return refs;
  }

  /** Collect all explicit sha256 blob hashes referenced across all sessions (O(indexed refs), §8.3). */
  listReferencedBlobHashes(): Set<string> {
    const refs = new Set<string>();
    const refRows = this.db
      .prepare('SELECT DISTINCT hash FROM blob_ref')
      .all() as unknown as { hash: string }[];
    for (const row of refRows) refs.add(row.hash);
    const jobRows = this.db
      .prepare('SELECT DISTINCT output_blob FROM job WHERE output_blob IS NOT NULL')
      .all() as unknown as { output_blob: string }[];
    for (const row of jobRows) refs.add(row.output_blob);
    return refs;
  }

  finishJob(
    jobId: string,
    status: string,
    endedAt: number,
    exitCode: number | null,
    outputBlob: string | null,
  ): void {
    this.db
      .prepare('UPDATE job SET status = ?, ended_at = ?, exit_code = ?, output_blob = ? WHERE job_id = ?')
      .run(status, endedAt, exitCode, outputBlob, jobId);
  }

  listJobs(sessionId: SessionId): {
    jobId: string;
    callId: string;
    kind: string;
    pid: number | null;
    pgid: number | null;
    status: string;
    startedAt: number;
    endedAt: number | null;
    exitCode: number | null;
    outputBlob: string | null;
  }[] {
    const rows = this.db
      .prepare('SELECT * FROM job WHERE session_id = ? ORDER BY started_at ASC, rowid ASC')
      .all(sessionId) as unknown as {
      job_id: string;
      call_id: string;
      kind: string;
      pid: number | null;
      pgid: number | null;
      status: string;
      started_at: number;
      ended_at: number | null;
      exit_code: number | null;
      output_blob: string | null;
    }[];
    return rows.map((row) => ({
      jobId: row.job_id,
      callId: row.call_id,
      kind: row.kind,
      pid: row.pid === null ? null : Number(row.pid),
      pgid: row.pgid === null ? null : Number(row.pgid),
      status: row.status,
      startedAt: Number(row.started_at),
      endedAt: row.ended_at === null ? null : Number(row.ended_at),
      exitCode: row.exit_code === null ? null : Number(row.exit_code),
      outputBlob: row.output_blob,
    }));
  }

  close(): void {
    this.db.close();
  }
}
