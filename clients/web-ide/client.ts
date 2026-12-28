/**
 * Thin stateless Web / IDE adapter client over the Ruyi host HTTP + SSE API (§8.1).
 * Owns no session state; VS Code, JetBrains, and browser views share this single contract.
 */

export interface RuyiSessionEvent {
  seq: number;
  time: number;
  type: string;
  data: Record<string, unknown>;
}

export interface RuyiPendingApproval {
  approvalId: string;
  callId?: string;
  toolName: string;
  action: string;
  resource: string;
  reason?: string;
  suggestedRule?: { action: string; resource: string };
  createdAt: number;
}

export class RuyiWebIdeClient {
  private readonly baseUrl: string;
  private readonly fetchImpl: typeof fetch;
  private readonly clientToken?: string;

  constructor(baseUrl: string, options: typeof fetch | { fetchImpl?: typeof fetch; clientToken?: string } = fetch) {
    this.baseUrl = baseUrl.replace(/\/+$/, '');
    if (typeof options === 'function') {
      this.fetchImpl = options;
    } else {
      this.fetchImpl = options.fetchImpl ?? fetch;
      this.clientToken = options.clientToken;
    }
  }

  private authHeaders(): Record<string, string> {
    return this.clientToken ? { authorization: `Bearer ${this.clientToken}` } : {};
  }

  private async request<T>(path: string, init?: RequestInit): Promise<T> {
    const res = await this.fetchImpl(`${this.baseUrl}${path}`, {
      ...init,
      headers: { 'content-type': 'application/json', ...this.authHeaders(), ...(init?.headers ?? {}) },
    });
    const text = await res.text();
    if (!res.ok) throw new Error(`Ruyi HTTP ${res.status} (${path}): ${text}`);
    return (text.length > 0 ? JSON.parse(text) : {}) as T;
  }

  createSession(options: { sessionId?: string; workspaceRoots?: string[]; mode?: 'real' | 'dry-run' | 'replay' } = {}): Promise<{ sessionId: string; mode: string }> {
    return this.request('/sessions', { method: 'POST', body: JSON.stringify(options) });
  }

  listSessions(): Promise<{ sessions: Array<{ sessionId: string; workspaceRoots: string[]; createdAt: number }> }> {
    return this.request('/sessions');
  }

  forkSession(sessionId: string, options: { childSessionId?: string; upToSeq?: number } = {}): Promise<{ parentSessionId: string; childId: string; copiedEvents: number; endSeedSeq: number }> {
    return this.request(`/sessions/${encodeURIComponent(sessionId)}/fork`, {
      method: 'POST',
      body: JSON.stringify(options),
    });
  }

  prompt(sessionId: string, text: string, delivery: 'steer' | 'queue' = 'steer', idempotencyKey?: string): Promise<{ inputId: string; status: string; admittedSeq: number }> {
    return this.request(`/sessions/${encodeURIComponent(sessionId)}/prompt`, {
      method: 'POST',
      body: JSON.stringify({ text, delivery, ...(idempotencyKey ? { idempotencyKey } : {}) }),
    });
  }

  setMode(sessionId: string, update: { preset?: 'build' | 'plan'; approval?: 'ask' | 'never' }): Promise<{ ok: true; policy: Record<string, unknown> }> {
    return this.request(`/sessions/${encodeURIComponent(sessionId)}/mode`, {
      method: 'POST',
      body: JSON.stringify(update),
    });
  }

  getHistory(sessionId: string): Promise<{ sessionId: string; events: RuyiSessionEvent[] }> {
    return this.request(`/sessions/${encodeURIComponent(sessionId)}/history`);
  }

  getEvents(sessionId: string, after = -1): Promise<{ events: RuyiSessionEvent[] }> {
    return this.request(`/sessions/${encodeURIComponent(sessionId)}/events?after=${after}`);
  }

  getPolicy(sessionId: string): Promise<{ policyDigest: string; preset: string; approval: string; savedRules: Array<{ action: string; resource: string }> }> {
    return this.request(`/sessions/${encodeURIComponent(sessionId)}/policy`);
  }

  listApprovals(sessionId: string): Promise<{ approvals: RuyiPendingApproval[] }> {
    return this.request(`/sessions/${encodeURIComponent(sessionId)}/approvals`);
  }

  respondApproval(
    sessionId: string,
    approvalId: string,
    body: { decision: 'allow' | 'deny' | 'cancel'; savedRule?: { action: string; resource: string } },
  ): Promise<Record<string, unknown>> {
    return this.request(`/sessions/${encodeURIComponent(sessionId)}/approvals/${encodeURIComponent(approvalId)}/respond`, {
      method: 'POST',
      body: JSON.stringify(body),
    });
  }

  answerQuestion(sessionId: string, questionId: string, answer: unknown): Promise<Record<string, unknown>> {
    return this.request(`/sessions/${encodeURIComponent(sessionId)}/questions/${encodeURIComponent(questionId)}/answer`, {
      method: 'POST',
      body: JSON.stringify({ answer }),
    });
  }

  stageRevert(sessionId: string, targetSeq: number): Promise<Record<string, unknown>> {
    return this.request(`/sessions/${encodeURIComponent(sessionId)}/revert/stage`, {
      method: 'POST',
      body: JSON.stringify({ targetSeq }),
    });
  }

  commitRevert(sessionId: string, targetSeq: number): Promise<Record<string, unknown>> {
    return this.request(`/sessions/${encodeURIComponent(sessionId)}/revert/commit`, {
      method: 'POST',
      body: JSON.stringify({ targetSeq }),
    });
  }

  cancelRevert(sessionId: string, targetSeq: number): Promise<Record<string, unknown>> {
    return this.request(`/sessions/${encodeURIComponent(sessionId)}/revert/cancel`, {
      method: 'POST',
      body: JSON.stringify({ targetSeq }),
    });
  }

  getMetrics(sessionId: string): Promise<Record<string, unknown>> {
    return this.request(`/sessions/${encodeURIComponent(sessionId)}/metrics`);
  }

  /**
   * Consume SSE `session.event` frames starting after `afterSeq`.
   * Returns a handle that tracks the latest seen seq for gap-free reconnects.
   */
  async subscribe(
    sessionId: string,
    onEvent: (event: RuyiSessionEvent) => void,
    options: { afterSeq?: number; signal?: AbortSignal } = {},
  ): Promise<{ lastSeq: number }> {
    let lastSeq = options.afterSeq ?? -1;
    const res = await this.fetchImpl(
      `${this.baseUrl}/sessions/${encodeURIComponent(sessionId)}/stream?after=${lastSeq}`,
      { signal: options.signal, headers: this.authHeaders() },
    );
    if (!res.ok || !res.body) throw new Error(`SSE subscribe failed: HTTP ${res.status}`);
    const reader = res.body.getReader();
    const decoder = new TextDecoder();
    let buffer = '';
    const emitFrame = (frame: string): void => {
      const dataLine = frame.split('\n').find((line) => line.startsWith('data:'));
      if (!dataLine) return;
      const event = JSON.parse(dataLine.slice(5).trim()) as RuyiSessionEvent;
      if (event.seq > lastSeq) {
        lastSeq = event.seq;
        onEvent(event);
      }
    };
    while (true) {
      const { value, done } = await reader.read();
      if (done) {
        buffer += decoder.decode();
        if (buffer.trim().length > 0) emitFrame(buffer.replace(/\r\n/g, '\n'));
        break;
      }
      buffer += decoder.decode(value, { stream: true }).replace(/\r\n/g, '\n');
      let idx = buffer.indexOf('\n\n');
      while (idx >= 0) {
        const frame = buffer.slice(0, idx);
        buffer = buffer.slice(idx + 2);
        idx = buffer.indexOf('\n\n');
        emitFrame(frame);
      }
    }
    return { lastSeq };
  }
}
