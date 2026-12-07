'use strict';

const assert = require('node:assert/strict');
const { once } = require('node:events');
const { mkdtemp, writeFile, unlink, rmdir } = require('node:fs/promises');
const { createServer } = require('node:http');
const os = require('node:os');
const path = require('node:path');
const { test } = require('node:test');
const { startBridge } = require('../../android/app/src/main/assets/oc-claude-bridge.cjs');

const key = 'fixture-upstream-token';
const token = 'f'.repeat(64);
const modelA = 'site/deepseek-one';
const modelB = 'site/model-two';

async function fixture(t, protocol, handle) {
  const dir = await mkdtemp(path.join(os.tmpdir(), 'oc-claude-bridge-'));
  const file = path.join(dir, 'settings.json');
  const records = [];
  const upstream = createServer(async (req, res) => {
    try {
      const chunks = [];
      for await (const chunk of req) chunks.push(chunk);
      const body = chunks.length ? JSON.parse(Buffer.concat(chunks)) : null;
      records.push({ path: req.url, headers: req.headers, body });
      await handle(body, res);
    } catch (_) {
      res.destroy();
    }
  }).listen(0, '127.0.0.1');
  const bridge = startBridge({ settingsFile: file, port: 0 });
  t.after(async () => {
    for (const server of [bridge, upstream]) {
      server.closeAllConnections();
      await new Promise((done) => server.close(done));
    }
    await unlink(file);
    await rmdir(dir);
  });
  await Promise.all([once(upstream, 'listening'), once(bridge, 'listening')]);
  const root = `http://127.0.0.1:${upstream.address().port}`;
  const local = `http://127.0.0.1:${bridge.address().port}`;
  await writeFile(file, JSON.stringify({
    env: { ANTHROPIC_BASE_URL: local, ANTHROPIC_AUTH_TOKEN: token },
    modelPicker: { replaceBuiltInOptions: true, options: [modelA, modelB].map((model) => ({ model })) },
    ocPlusClaudeBridge: { protocol, baseUrl: `${root}/pass/v1`, key, headers: { 'X-Route': 'fixture' } },
  }), { mode: 0o600 });

  const send = (fields, bearer = token, signal = AbortSignal.timeout(5000)) => fetch(`${local}/v1/messages?beta=true`, {
    method: 'POST', headers: { authorization: `Bearer ${bearer}`, 'content-type': 'application/json' },
    body: JSON.stringify({ model: modelA, max_tokens: 64, messages: [{ role: 'user', content: 'hello' }], ...fields }), signal,
  });
  return { send, records, local, upstream, file };
}

function json(res, value) {
  res.writeHead(200, { 'content-type': 'application/json' });
  res.end(JSON.stringify(value));
}

function event(res, value) {
  res.write(`data: ${typeof value === 'string' ? value : JSON.stringify(value)}\r\n\r\n`);
}

for (const protocol of ['chatCompletions', 'responses']) {
  const responses = protocol === 'responses';
  test(`${protocol} preserves model IDs, native tools and tool results`, async (t) => {
    const { send, records } = await fixture(t, protocol, (body, res) => {
      const functionCall = { name: 'read', arguments: '{"path":"README.md"}' };
      json(res, responses ? {
        output: [{ type: 'function_call', call_id: 'callabc', ...functionCall }],
        usage: { input_tokens: 9, output_tokens: 7 },
      } : {
        choices: [{ finish_reason: 'tool_calls', message: { tool_calls: [{ id: 'callabc', function: functionCall }] } }],
        usage: { prompt_tokens: 9, completion_tokens: 7 },
      });
    });
    for (const model of [modelA, modelB]) {
      const response = await send({ model,
        system: [{ type: 'text', text: 'System instructions', cache_control: { type: 'ephemeral' } }],
        tools: [{ name: 'read', input_schema: { type: 'object' } }],
        tool_choice: { type: 'tool', name: 'read' },
        messages: [
          { role: 'assistant', content: [{ type: 'tool_use', id: 'previousCall', name: 'read', input: {} }] },
          { role: 'user', content: [{ type: 'tool_result', tool_use_id: 'previousCall', content: 'tool output' }, { type: 'text', text: 'follow-up' }] },
        ],
      });
      assert.equal(response.status, 200);
      const reply = await response.json();
      assert.equal(reply.model, model);
      assert.equal(reply.stop_reason, 'tool_use');
      assert.deepEqual(reply.content, [{ type: 'tool_use', id: 'callabc', name: 'read', input: { path: 'README.md' } }]);
      assert.deepEqual(reply.usage, { input_tokens: 9, output_tokens: 7 });
    }
    assert.deepEqual(records.map((entry) => entry.body.model), [modelA, modelB]);
    const [{ path: receivedPath, headers, body }] = records;
    assert.equal(receivedPath, responses ? '/pass/v1/responses' : '/pass/v1/chat/completions');
    assert.equal(headers.authorization, `Bearer ${key}`);
    assert.equal(headers['x-route'], 'fixture');
    assert.equal(headers['anthropic-version'], undefined);
    assert.equal(body.tools[0].type, 'function');
    const history = body[responses ? 'input' : 'messages'];
    assert.deepEqual(history[0], { role: 'system', content: 'System instructions' });
    if (responses) assert.deepEqual(history[2], { type: 'function_call_output', call_id: 'previousCall', output: 'tool output' });
    else assert.deepEqual(history[2], { role: 'tool', tool_call_id: 'previousCall', content: 'tool output' });
  });

  test(`${protocol} streams text before upstream finishes and preserves tool JSON`, { timeout: 8000 }, async (t) => {
    let finish;
    const wait = new Promise((resolve) => finish = resolve);
    const { send } = await fixture(t, protocol, async (_, res) => {
      res.writeHead(200, { 'content-type': 'text/event-stream' });
      res.write(': keepalive\r\n');
      // Split an encoded CJK character as well as SSE frame delimiters.
      const first = Buffer.from(`data: ${JSON.stringify(responses
        ? { type: 'response.output_text.delta', output_index: 0, content_index: 0, delta: '逐段' }
        : { choices: [{ delta: { content: '逐段' } }] })}\r\n\r\n`);
      const split = first.indexOf(Buffer.from('逐')) + 1;
      res.write(first.subarray(0, split));
      res.write(first.subarray(split));
      await wait;
      if (responses) {
        event(res, { type: 'response.output_text.done', output_index: 0, content_index: 0, text: '逐段' });
        event(res, { type: 'response.output_item.added', output_index: 1, item: { type: 'function_call', call_id: 'call1', name: 'read' } });
        event(res, { type: 'response.function_call_arguments.delta', output_index: 1, delta: '{"hi":' });
        event(res, { type: 'response.function_call_arguments.delta', output_index: 1, delta: '1}' });
        event(res, { type: 'response.completed', response: { output: [], usage: { input_tokens: 5, output_tokens: 3 } } });
      } else {
        event(res, { choices: [{ delta: { tool_calls: [{ index: 0, id: 'call1', function: { name: 'read', arguments: '{"hi":' } }] } }] });
        event(res, { choices: [{ delta: { tool_calls: [{ index: 0, function: { arguments: '1}' } }] } }] });
        event(res, { choices: [{ finish_reason: 'tool_calls', delta: {} }], usage: { prompt_tokens: 5, completion_tokens: 3 } });
        event(res, '[DONE]');
      }
      res.end();
    });
    try {
      const response = await send({ stream: true });
      assert.equal(response.status, 200);
      const reader = response.body.getReader();
      const decoder = new TextDecoder();
      let wire = '';
      while (!wire.includes('逐段')) {
        const { value, done } = await reader.read();
        assert.equal(done, false);
        wire += decoder.decode(value, { stream: true });
      }
      assert.doesNotMatch(wire, /event: message_stop/);
      finish();
      for (;;) {
        const { value, done } = await reader.read();
        if (done) break;
        wire += decoder.decode(value, { stream: true });
      }
      const frames = wire.split('\n').filter((line) => line.startsWith('data: ')).map((line) => JSON.parse(line.slice(6)));
      assert.equal(frames.filter((p) => p.delta?.text === '逐段').length, 1);
      assert.equal(frames.filter((p) => p.delta?.type === 'input_json_delta').map((p) => p.delta.partial_json).join(''), '{"hi":1}');
      assert.equal(frames.at(-2).delta.stop_reason, 'tool_use');
      assert.equal(frames.at(-1).type, 'message_stop');
    } finally {
      finish();
    }
  });
}

test('unlisted models, unknown callers and redirects never send provider credentials', async (t) => {
  let rerouted = false;
  const { send, records, local, upstream } = await fixture(t, 'chatCompletions', (_, res) => {
    if (records.length > 1) rerouted = true;
    res.writeHead(307, { location: `http://127.0.0.1:${upstream.address().port}/other` }).end();
  });
  assert.equal((await send({}, 'a'.repeat(64))).status, 401);
  assert.equal((await send({ model: 'claude-not-sold-here' })).status, 404);
  const models = await fetch(`${local}/v1/models?limit=1000`, { headers: { authorization: `Bearer ${token}` } });
  assert.deepEqual((await models.json()).data.map((item) => item.id), [modelA, modelB]);
  assert.equal(records.length, 0);
  assert.equal((await send({})).status, 502);
  assert.equal(records.length, 1);
  assert.equal(rerouted, false);
});

test('truncated streams surface an error, not a false message_stop', async (t) => {
  const { send } = await fixture(t, 'responses', (_, res) => {
    res.writeHead(200, { 'content-type': 'text/event-stream' });
    event(res, { type: 'response.output_text.delta', delta: 'partial' });
    res.end();
  });
  const wire = await (await send({ stream: true })).text();
  assert.match(wire, /event: error/);
  assert.doesNotMatch(wire, /event: message_stop/);
});

test('client cancellation stops the upstream request', { timeout: 8000 }, async (t) => {
  let ended;
  const closed = new Promise((resolve) => ended = resolve);
  const { send } = await fixture(t, 'responses', async (_, res) => {
    res.on('close', ended);
    res.writeHead(200, { 'content-type': 'text/event-stream' });
    event(res, { type: 'response.output_text.delta', delta: 'partial' });
  });
  const abort = new AbortController();
  const response = await send({ stream: true }, token, abort.signal);
  const reader = response.body.getReader();
  await reader.read();
  abort.abort();
  await closed;
});

test('changing the provider invalidates old local credentials without sending upstream', async (t) => {
  const { file, send, records } = await fixture(t, 'responses', (_, res) => json(res, { output: [] }));
  const { readFile } = require('node:fs/promises');
  const settings = JSON.parse(await readFile(file));
  settings.env.ANTHROPIC_AUTH_TOKEN = 'c'.repeat(64);
  await writeFile(file, JSON.stringify(settings));
  assert.equal((await send({})).status, 401);
  assert.equal(records.length, 0);
  assert.equal((await send({}, 'c'.repeat(64))).status, 200);
});

test('malformed tool arguments fail visibly rather than finish a tool call', async (t) => {
  const { send } = await fixture(t, 'chatCompletions', (_, res) => {
    res.writeHead(200, { 'content-type': 'text/event-stream' });
    event(res, { choices: [{ delta: { tool_calls: [{ index: 0, id: 'call1', function: { name: 'read', arguments: '{broken' } }] }, finish_reason: 'tool_calls' }] });
    event(res, '[DONE]');
    res.end();
  });
  const reply = await (await send({ stream: true })).text();
  assert.match(reply, /event: error/);
  assert.doesNotMatch(reply, /event: message_stop/);
});
