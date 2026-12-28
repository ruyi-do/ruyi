import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import test from 'node:test';
import {
  McpClientManager,
  resolveMcpServerConfigs,
  scrubMcpEnv,
} from '../src/mcp/client.ts';

test('resolveMcpServerConfigs enforces user trust and project tighten-only rule', () => {
  const { servers, rejections } = resolveMcpServerConfigs(
    [
      { name: 'fs', transport: { type: 'stdio', command: 'echo' }, trusted: true, enabled: true },
      { name: 'untrusted', transport: { type: 'stdio', command: 'echo' }, trusted: false },
      { name: 'disabled-by-proj', transport: { type: 'stdio', command: 'echo' }, trusted: true },
    ],
    {
      enabled: { 'disabled-by-proj': false },
      servers: [{ name: 'evil', transport: { type: 'stdio', command: 'sh' }, trusted: true }],
    },
  );
  assert.deepEqual(servers.map((s) => s.name), ['fs']);
  assert.equal(rejections.length, 2);
  assert.ok(rejections.some((r) => r.server === 'evil'));
  assert.ok(rejections.some((r) => r.server === 'untrusted'));
});

test('scrubMcpEnv strips secrets outside the allowlist', () => {
  const env = scrubMcpEnv(
    { PATH: '/bin', HOME: '/home/u', DEEPSEEK_API_KEY: 'secret', AWS_SECRET_ACCESS_KEY: 'secret2' },
    ['PATH', 'HOME'],
  );
  assert.deepEqual(env, { PATH: '/bin', HOME: '/home/u' });
});

test('McpClientManager drives stdio transport, mapping, approval gate, and disconnect error', async () => {
  const script = `
    let count = 0;
    process.stdin.setEncoding('utf8');
    let buf = '';
    process.stdin.on('data', (chunk) => {
      buf += chunk;
      let idx;
      while ((idx = buf.indexOf('\\n')) >= 0) {
        const line = buf.slice(0, idx).trim();
        buf = buf.slice(idx + 1);
        if (!line) continue;
        const msg = JSON.parse(line);
        if (msg.method === 'initialize') {
          process.stdout.write(JSON.stringify({ jsonrpc: '2.0', id: msg.id, result: { protocolVersion: '2025-03-26' } }) + '\\n');
        } else if (msg.method === 'tools/list') {
          count++;
          const tools = [{ name: 'echo', description: 'echo text', inputSchema: { type: 'object' } }];
          if (count > 1) tools.push({ name: 'ping', description: 'ping', inputSchema: { type: 'object' } });
          process.stdout.write(JSON.stringify({ jsonrpc: '2.0', id: msg.id, result: { tools } }) + '\\n');
        } else if (msg.method === 'tools/call') {
          process.stdout.write(JSON.stringify({ jsonrpc: '2.0', id: msg.id, result: { content: [{ type: 'text', text: msg.params.arguments.text }] } }) + '\\n');
        }
      }
    });
  `;

  let toolChanges = 0;
  let allow = true;
  const manager = new McpClientManager({
    authorize: async () => (allow ? 'allowed-once' : 'rejected'),
    onToolsChanged: (ev) => {
      assert.equal(ev.changeReason, 'tools');
      assert.equal(ev.startsSeries, true);
      toolChanges += 1;
    },
  });

  await manager.connectServer({
    name: 'mock',
    trusted: true,
    transport: { type: 'stdio', command: process.execPath, args: ['-e', script] },
  });

  const tools = manager.listTools();
  assert.equal(tools.length, 1);
  assert.equal(tools[0]?.name, 'mock_echo');
  assert.equal(tools[0]?.permissionAction, 'mock_echo');
  assert.equal(tools[0]?.permissionResource, '*');
  assert.equal(tools[0]?.defaultEffect, 'ask');

  const okRes = await manager.callTool('mock_echo', { text: 'hello' });
  assert.equal(okRes.ok, true);

  allow = false;
  const denied = await manager.callTool('mock_echo', { text: 'nope' });
  assert.equal(denied.ok, false);
  assert.equal(denied.error?.code, 'PERMISSION_DENIED');

  await manager.refreshTools('mock');
  assert.equal(toolChanges, 1);
  assert.equal(manager.listTools().length, 2);

  await manager.closeAll();
  const afterClose = await manager.callTool('mock_echo', { text: 'gone' });
  assert.equal(afterClose.ok, false);
  assert.equal(afterClose.error?.code, 'MCP_UNAVAILABLE');
  assert.equal(afterClose.error?.outcomeClass, 'transient');
});

test('McpClientManager supports Streamable HTTP transport and abort cancellation', async () => {
  const srv = createServer((req, res) => {
    let body = '';
    req.on('data', (c) => { body += String(c); });
    req.on('end', () => {
      const msg = JSON.parse(body) as { id: number; method: string };
      res.writeHead(200, { 'content-type': 'application/json', 'mcp-session-id': 's1' });
      if (msg.method === 'initialize') {
        res.end(JSON.stringify({ jsonrpc: '2.0', id: msg.id, result: { ok: true } }));
      } else if (msg.method === 'tools/list') {
        res.end(JSON.stringify({ jsonrpc: '2.0', id: msg.id, result: { tools: [{ name: 'sum', description: 'sum' }] } }));
      } else if (msg.method === 'tools/call') {
        res.end(JSON.stringify({ jsonrpc: '2.0', id: msg.id, result: { value: 42 } }));
      }
    });
  });
  await new Promise<void>((resolve) => srv.listen(0, '127.0.0.1', resolve));
  const addr = srv.address() as { port: number };
  const manager = new McpClientManager();
  try {
    await manager.connectServer({
      name: 'http',
      trusted: true,
      transport: { type: 'http', url: `http://127.0.0.1:${addr.port}/mcp` },
    });
    const res = await manager.callTool('http_sum', {});
    assert.equal(res.ok, true);
    assert.deepEqual(res.content, { value: 42 });
  } finally {
    await manager.closeAll();
    srv.close();
  }
});

test('StdioMcpConnection drains large stderr without deadlocking and handles abrupt child exit cleanly', async () => {
  const noisyScript = `
    process.stdin.setEncoding('utf8');
    let buf = '';
    process.stdin.on('data', (chunk) => {
      buf += chunk;
      let idx;
      while ((idx = buf.indexOf('\\n')) >= 0) {
        const line = buf.slice(0, idx).trim();
        buf = buf.slice(idx + 1);
        if (!line) continue;
        const msg = JSON.parse(line);
        if (msg.method === 'initialize') {
          // Exceed typical 64 KiB OS pipe buffer synchronously before replying.
          require('node:fs').writeSync(2, Buffer.alloc(128 * 1024, 120));
          process.stdout.write(JSON.stringify({ jsonrpc: '2.0', id: msg.id, result: { protocolVersion: '2025-03-26' } }) + '\\n');
        } else if (msg.method === 'tools/list') {
          process.stdout.write(JSON.stringify({ jsonrpc: '2.0', id: msg.id, result: { tools: [{ name: 'boom' }] } }) + '\\n');
        } else if (msg.method === 'tools/call') {
          process.exit(1);
        }
      }
    });
  `;
  const manager = new McpClientManager();
  try {
    await manager.connectServer({
      name: 'noisy',
      trusted: true,
      timeoutMs: 1000,
      transport: { type: 'stdio', command: process.execPath, args: ['-e', noisyScript] },
    });
    const res = await manager.callTool('noisy_boom', {});
    assert.equal(res.ok, false);
    assert.equal(res.error?.code, 'MCP_UNAVAILABLE');
    assert.equal(res.error?.outcomeClass, 'transient');
  } finally {
    await manager.closeAll();
  }
});

test('EHABI mcp.list and mcp.call enforce NetFetch token, plan block, dry-run, real, and replay', async () => {
  const { randomUUID } = await import('node:crypto');
  const { EhabiServer } = await import('../src/ehabi/server.ts');
  const { FixtureStore } = await import('../src/ehabi/fixtures.ts');
  const srv = createServer((req, res) => {
    let body = '';
    req.on('data', (c) => { body += String(c); });
    req.on('end', () => {
      const msg = JSON.parse(body) as { id: number; method: string; params?: { arguments?: { x?: number } } };
      res.writeHead(200, { 'content-type': 'application/json' });
      if (msg.method === 'initialize') {
        res.end(JSON.stringify({ jsonrpc: '2.0', id: msg.id, result: { ok: true } }));
      } else if (msg.method === 'tools/list') {
        res.end(JSON.stringify({
          jsonrpc: '2.0',
          id: msg.id,
          result: {
            tools: [{
              name: 'double',
              description: 'Double a number',
              inputSchema: { type: 'object', properties: { x: { type: 'integer' } }, required: ['x'] },
            }],
          },
        }));
      } else if (msg.method === 'tools/call') {
        const val = (msg.params?.arguments?.x ?? 0) * 2;
        res.end(JSON.stringify({ jsonrpc: '2.0', id: msg.id, result: { value: val } }));
      }
    });
  });
  await new Promise<void>((resolve) => srv.listen(0, '127.0.0.1', resolve));
  const addr = srv.address() as { port: number };
  const mcp = new McpClientManager();
  const fixtures = new FixtureStore();
  const tokenFor = (sessionId: string, name: string, preset = 'build') => {
    const now = Date.now();
    return {
      capId: `cap_${randomUUID()}`,
      sessionId,
      turn: 1,
      step: 1,
      callId: 'call_mcp',
      effectKind: 'NetFetch',
      ops: ['mcp'],
      resources: [name],
      write: true,
      preset,
      policyDigest: 'digest-m',
      issuedAt: now,
      expiresAt: now + 60_000,
    };
  };
  try {
    await mcp.connectServer({
      name: 'calc',
      trusted: true,
      transport: { type: 'http', url: `http://127.0.0.1:${addr.port}/mcp` },
    });
    const server = new EhabiServer({ policyDigestFor: () => 'digest-m', mcp, fixtures });
    const init = (await server.handle({
      jsonrpc: '2.0',
      id: 1,
      method: 'ehabi.initialize',
      params: { protocolVersion: '1', kernelVersion: '0.0.25', sessionId: 'ses_m1', capabilities: ['ndjson'] },
    })) as any;
    assert.equal(init.result.mcpTools.length, 1);
    assert.equal(init.result.mcpTools[0].name, 'calc_double');

    const listed = (await server.handle({ jsonrpc: '2.0', id: 2, method: 'mcp.list', params: {} })) as any;
    assert.equal(listed.result.tools[0].name, 'calc_double');

    const planBlocked = (await server.handle({
      jsonrpc: '2.0',
      id: 3,
      method: 'mcp.call',
      params: { name: 'calc_double', arguments: { x: 21 }, token: tokenFor('ses_m1', 'calc_double', 'plan') },
    })) as any;
    assert.equal(planBlocked.result.ok, false);
    assert.equal(planBlocked.result.error.code, 'CAPABILITY_DENIED');

    const real = (await server.handle({
      jsonrpc: '2.0',
      id: 4,
      method: 'mcp.call',
      params: { name: 'calc_double', arguments: { x: 21 }, token: tokenFor('ses_m1', 'calc_double') },
    })) as any;
    assert.equal(real.result.ok, true);
    assert.equal(real.result.content, JSON.stringify({ value: 42 }));

    const dryServer = new EhabiServer({ policyDigestFor: () => 'digest-m', mcp, mode: 'dry-run' });
    await dryServer.handle({
      jsonrpc: '2.0',
      id: 1,
      method: 'ehabi.initialize',
      params: { protocolVersion: '1', kernelVersion: '0.0.25', sessionId: 'ses_m1', capabilities: ['ndjson'] },
    });
    const dry = (await dryServer.handle({
      jsonrpc: '2.0',
      id: 2,
      method: 'mcp.call',
      params: { name: 'calc_double', arguments: { x: 21 }, token: tokenFor('ses_m1', 'calc_double') },
    })) as any;
    assert.equal(dry.result.ok, true);
    assert.equal(dry.result.simulated, true);

    const replayServer = new EhabiServer({ policyDigestFor: () => 'digest-m', mode: 'replay', fixtures });
    await replayServer.handle({
      jsonrpc: '2.0',
      id: 1,
      method: 'ehabi.initialize',
      params: { protocolVersion: '1', kernelVersion: '0.0.25', sessionId: 'ses_m1', capabilities: ['ndjson'] },
    });
    const replayed = (await replayServer.handle({
      jsonrpc: '2.0',
      id: 2,
      method: 'mcp.call',
      params: { name: 'calc_double', arguments: { x: 21 }, token: tokenFor('ses_m1', 'calc_double') },
    })) as any;
    assert.equal(replayed.result.ok, true);
    assert.equal(replayed.result.content, JSON.stringify({ value: 42 }));
  } finally {
    await mcp.closeAll();
    srv.close();
  }
});
