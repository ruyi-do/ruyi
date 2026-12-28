#!/usr/bin/env node
// Reproducible §7.2 performance benchmark suite for docs/gates/perf.md.
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { performance } from 'node:perf_hooks';
import { EhabiServer, EventStore, HostHttpServer } from '../host/src/index.ts';
import { ShadowGitSnapshots } from '../host/src/snapshot/shadow-git.ts';

function pct(values, p) {
  const sorted = [...values].sort((a, b) => a - b);
  return sorted[Math.min(sorted.length - 1, Math.floor((sorted.length - 1) * p))] ?? 0;
}

function fmt(n) {
  return Number(n.toFixed(3));
}

async function benchEventStore() {
  const dir = mkdtempSync(join(tmpdir(), 'ruyi-bench-es-'));
  const store = new EventStore(join(dir, 'events.db'));
  const sid = 'ses_bench_es';
  store.openSession(sid, [dir]);
  const times = [];
  for (let i = 0; i < 1000; i += 1) {
    const t0 = performance.now();
    store.append(sid, [{ type: 'turn/start', data: { turn: i + 1 } }]);
    times.push(performance.now() - t0);
  }
  store.close();
  rmSync(dir, { recursive: true, force: true });
  return { ops: 1000, p50Ms: fmt(pct(times, 0.5)), p95Ms: fmt(pct(times, 0.95)), maxMs: fmt(Math.max(...times)) };
}

async function benchSnapshotScale(fileCount, runs) {
  const ws = mkdtempSync(join(tmpdir(), `ruyi-bench-ws-${fileCount}-`));
  const snapRoot = mkdtempSync(join(tmpdir(), `ruyi-bench-snap-${fileCount}-`));
  for (let i = 0; i < fileCount; i += 1) {
    const sub = join(ws, `d${i % 20}`);
    mkdirSync(sub, { recursive: true });
    writeFileSync(join(sub, `f${i}.txt`), `content-${i}\n`, 'utf8');
  }
  const store = new EventStore(':memory:');
  const sid = `ses_snap_${fileCount}`;
  store.openSession(sid, [ws]);
  const snaps = new ShadowGitSnapshots(store, { rootDir: snapRoot });
  // Warm initial snapshot
  const warm = snaps.createSnapshot(sid, { turn: 1, step: 1, phase: 'pre' });
  if (!warm.ok) throw new Error(`warm snapshot failed: ${JSON.stringify(warm.error)}`);
  const times = [];
  for (let r = 0; r < runs; r += 1) {
    writeFileSync(join(ws, 'd0', 'f0.txt'), `content-updated-${r}\n`, 'utf8');
    const t0 = performance.now();
    const res = snaps.createSnapshot(sid, { turn: 1, step: r + 2, phase: 'pre' });
    if (!res.ok) throw new Error(`snapshot failed: ${JSON.stringify(res.error)}`);
    times.push(performance.now() - t0);
  }
  store.close();
  rmSync(ws, { recursive: true, force: true });
  rmSync(snapRoot, { recursive: true, force: true });
  return { files: fileCount, runs, p50Ms: fmt(pct(times, 0.5)), p95Ms: fmt(pct(times, 0.95)), maxMs: fmt(Math.max(...times)) };
}

async function benchMultiSessionRss(count = 10) {
  const dir = mkdtempSync(join(tmpdir(), 'ruyi-bench-rss-'));
  const store = new EventStore(join(dir, 'rss.db'));
  const baseRss = process.memoryUsage().rss;
  const servers = [];
  for (let i = 0; i < count; i += 1) {
    const sid = `ses_rss_${i}`;
    store.openSession(sid, [dir]);
    const srv = new EhabiServer({ workspaceRoots: [dir], eventStore: store });
    await srv.handle({
      jsonrpc: '2.0',
      id: 1,
      method: 'ehabi.initialize',
      params: { protocolVersion: '1', kernelVersion: '0.0.25', sessionId: sid, capabilities: ['ndjson'] },
    });
    for (let k = 0; k < 50; k += 1) {
      store.append(sid, [{ type: 'turn/start', data: { turn: k + 1 } }]);
    }
    servers.push(srv);
  }
  const afterRss = process.memoryUsage().rss;
  for (const srv of servers) srv.close();
  store.close();
  rmSync(dir, { recursive: true, force: true });
  return {
    sessions: count,
    baseRssMb: fmt(baseRss / (1024 * 1024)),
    afterRssMb: fmt(afterRss / (1024 * 1024)),
    deltaPerSessionMb: fmt((afterRss - baseRss) / count / (1024 * 1024)),
  };
}

async function benchSseVisibility(samples = 100) {
  const store = new EventStore(':memory:');
  const sid = 'ses_sse_bench';
  store.openSession(sid, ['/tmp']);
  const http = new HostHttpServer({ store, defaultWorkspaceRoots: ['/tmp'] });
  const { url } = await http.start(0);
  const controller = new AbortController();
  const times = [];
  const pending = new Map();
  let received = 0;
  let resolveDone;
  const donePromise = new Promise((r) => { resolveDone = r; });

  const sseRes = await fetch(`${url}/sessions/${sid}/stream?after=-1`, { signal: controller.signal });
  const reader = sseRes.body.getReader();
  const decoder = new TextDecoder();
  (async () => {
    let buf = '';
    while (true) {
      const { value, done } = await reader.read();
      if (done) break;
      buf += decoder.decode(value, { stream: true }).replace(/\r\n/g, '\n');
      let idx = buf.indexOf('\n\n');
      while (idx >= 0) {
        const frame = buf.slice(0, idx);
        buf = buf.slice(idx + 2);
        idx = buf.indexOf('\n\n');
        const line = frame.split('\n').find((l) => l.startsWith('data:'));
        if (!line) continue;
        const ev = JSON.parse(line.slice(5).trim());
        const t0 = pending.get(ev.data?.turn);
        if (t0 !== undefined) {
          times.push(performance.now() - t0);
          pending.delete(ev.data.turn);
          received += 1;
          if (received >= samples) {
            controller.abort();
            resolveDone();
            return;
          }
        }
      }
    }
  })().catch(() => {});

  // Let SSE subscribe settle.
  await new Promise((r) => setTimeout(r, 30));
  for (let i = 1; i <= samples; i += 1) {
    pending.set(i, performance.now());
    store.append(sid, [{ type: 'turn/start', data: { turn: i } }]);
    await new Promise((r) => setTimeout(r, 2));
  }
  await donePromise;
  await http.close();
  store.close();
  return { samples, p50Ms: fmt(pct(times, 0.5)), p95Ms: fmt(pct(times, 0.95)), maxMs: fmt(Math.max(...times)) };
}

const results = {
  eventStoreAppend: await benchEventStore(),
  snapshot20: await benchSnapshotScale(20, 10),
  snapshot1000: await benchSnapshotScale(1000, 5),
  snapshot5000: await benchSnapshotScale(5000, 3),
  multiSessionRss: await benchMultiSessionRss(10),
  sseVisibility: await benchSseVisibility(100),
};
console.log(JSON.stringify(results, null, 2));
