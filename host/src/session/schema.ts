import type { InputDelivery, SessionId } from '../../../protocol/src/core.ts';
import type { SessionEvent, SessionEventType } from '../../../protocol/src/events.ts';

export class EventStoreError extends Error {
  constructor(message: string) {
    super(message);
    this.name = 'EventStoreError';
  }
}

export const SCHEMA_SQL = `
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

export interface EventRow {
  seq: number;
  time: number;
  type: string;
  payload_json: string;
  ignorable: number;
  surface_op_json: string | null;
  source_event_seqs_json: string | null;
}

export interface InputRow {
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

export function parseInputRow(row: InputRow): InputRecord {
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

export function eventFromRow(row: EventRow): SessionEvent {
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

export function inputText(content: unknown): string {
  if (typeof content === 'object' && content !== null) {
    const text = (content as Record<string, unknown>)['text'];
    if (typeof text === 'string') return text;
  }
  return '';
}
