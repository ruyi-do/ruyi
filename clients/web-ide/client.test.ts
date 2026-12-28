import assert from 'node:assert/strict';
import { describe, it } from 'node:test';
import { RuyiWebIdeClient } from './client.ts';

interface CapturedRequest {
  url: string;
  method: string;
  headers: Record<string, string>;
  body?: string;
}

function mockFetch(handler: (req: CapturedRequest) => Response, captured: CapturedRequest[]): typeof fetch {
  return (async (input: string | URL | Request, init?: RequestInit) => {
    const url = String(input);
    const headers: Record<string, string> = {};
    new Headers(init?.headers).forEach((value, key) => {
      headers[key] = value;
    });
    const capturedReq: CapturedRequest = {
      url,
      method: init?.method ?? 'GET',
      headers,
      body: typeof init?.body === 'string' ? init.body : undefined,
    };
    captured.push(capturedReq);
    return handler(capturedReq);
  }) as typeof fetch;
}

function jsonResponse(payload: unknown): Response {
  return new Response(JSON.stringify(payload), { status: 200, headers: { 'content-type': 'application/json' } });
}

describe('RuyiWebIdeClient host contract', () => {
  it('uses real host routes for history, jobs and job output', async () => {
    const captured: CapturedRequest[] = [];
    const client = new RuyiWebIdeClient(
      'http://host.test',
      mockFetch((req) => {
        if (req.url.endsWith('/sessions/s1/events?after=-1')) return jsonResponse({ events: [{ seq: 0, time: 1, type: 'turn/start', data: {} }] });
        if (req.url.endsWith('/sessions/s1/jobs')) return jsonResponse({ jobs: [{ jobId: 'j1', status: 'exited' }, { jobId: 'j2', status: 'running' }] });
        if (req.url.includes('/sessions/s1/jobs/j2/output')) return jsonResponse({ content: 'out', offset: 4, nextOffset: 7, totalBytes: 7, truncated: false, eof: true });
        return jsonResponse({ ok: true });
      }, captured),
    );

    const history = await client.getHistory('s1');
    assert.equal(history.events.length, 1);
    assert.equal(captured[0]!.url, 'http://host.test/sessions/s1/events?after=-1');

    const { job } = await client.getJob('s1', 'j2');
    assert.equal(job['status'], 'running');
    assert.equal(captured[1]!.url, 'http://host.test/sessions/s1/jobs');

    await assert.rejects(() => client.getJob('s1', 'missing'), /Ruyi job not found/);

    const out = await client.getJobOutput('s1', 'j2', { offset: 4, limit: 3 });
    assert.equal(out.content, 'out');
    assert.equal(out.eof, true);
    assert.equal(captured.at(-1)!.url, 'http://host.test/sessions/s1/jobs/j2/output?offset=4&limit=3');
  });

  it('sends bearer token and parses multi-line SSE data frames', async () => {
    const captured: CapturedRequest[] = [];
    const encoder = new TextEncoder();
    const stream = new ReadableStream<Uint8Array>({
      start(controller) {
        controller.enqueue(encoder.encode('data: {"seq":5,"time":1,\n'));
        controller.enqueue(encoder.encode('data: "type":"turn/start","data":{}}\n\n'));
        controller.enqueue(encoder.encode('data: {"seq":6,"time":2,"type":"turn/end","data":{}}\r\n\r\n'));
        controller.close();
      },
    });
    const authed = new RuyiWebIdeClient('http://host.test/', {
      clientToken: 'tok_1',
      fetchImpl: mockFetch(() => new Response(stream, { status: 200 }), captured),
    });
    const parsed: number[] = [];
    const result = await authed.subscribe('s1', (event) => parsed.push(event.seq), { afterSeq: 4 });
    assert.deepEqual(parsed, [5, 6]);
    assert.equal(result.lastSeq, 6);
    assert.equal(captured[0]!.headers['authorization'], 'Bearer tok_1');
    assert.equal(captured[0]!.url, 'http://host.test/sessions/s1/stream?after=4');
  });
});
