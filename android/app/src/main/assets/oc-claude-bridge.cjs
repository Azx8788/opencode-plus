'use strict';

// Anthropic Messages in, the selected provider's OpenAI protocol out. Loaded
// in the existing Paseo daemon worker, never in a new process or the UI isolate.
const PORT = 4102;
const MAX_BODY = 32 * 1024 * 1024;
const MAX_EVENT = 2 * 1024 * 1024;
const KEY = /^[a-f0-9]{64}$/;
const MODEL = /^[A-Za-z0-9][A-Za-z0-9._:/@+-]{0,199}$/;
const paths = { chatCompletions: '/chat/completions', responses: '/responses' };

class GatewayError extends Error {
  constructor(status, message) {
    super(message);
    this.status = status;
  }
}

const array = (value) => Array.isArray(value) ? value : [];
const object = (value) => value != null && typeof value === 'object' && !Array.isArray(value);
const text = (value) => typeof value === 'string' ? value : '';
const tokens = (n) => Number.isSafeInteger(n) && n >= 0 ? n : 0;
const badRequest = (message) => new GatewayError(400, message);
const badReply = () => new GatewayError(502, 'The provider returned an incomplete or invalid reply.');
const blocks = (value) => typeof value === 'string' ? [{ type: 'text', text: value }] : array(value);

function imageUrl(source) {
  if (source?.type === 'base64' && /^image\/[a-z0-9.+-]+$/i.test(text(source.media_type))) {
    return `data:${source.media_type};base64,${text(source.data)}`;
  }
  if (source?.type === 'url' && /^https?:\/\//i.test(text(source.url))) return source.url;
  throw badRequest('Unsupported image source.');
}

function content(block, responses) {
  if (block?.type === 'text') {
    return { type: responses ? 'input_text' : 'text', text: text(block.text) };
  }
  if (block?.type === 'image') {
    const url = imageUrl(block.source);
    return responses
      ? { type: 'input_image', image_url: url, detail: 'auto' }
      : { type: 'image_url', image_url: { url } };
  }
  if (responses && block?.type === 'document' && block.source?.type === 'base64' &&
      block.source.media_type === 'application/pdf') {
    return { type: 'input_file', filename: 'attachment.pdf', file_data: `data:application/pdf;base64,${text(block.source.data)}` };
  }
  throw badRequest('This content type is not supported by the OpenAI adapter.');
}

function toUpstream(body, protocol, baseUrl) {
  if (!Array.isArray(body.messages) || !Number.isSafeInteger(body.max_tokens) || body.max_tokens < 1) {
    throw badRequest('Messages and a positive max_tokens are required.');
  }
  if (body.safeguards != null) {
    throw badRequest('Server-side safeguards require a native Anthropic endpoint.');
  }
  const responses = protocol === 'responses';
  const deepseek = /deepseek/i.test(body.model);
  const input = [];
  const append = (role, parts, calls = [], reasoning = '') => {
    if (!parts.length && !calls.length) return;
    const plain = parts.every((part) => part.type === 'text' || part.type === 'input_text');
    const data = plain ? parts.map((part) => part.text).join('\n') : parts;
    if (responses) {
      if (parts.length) input.push({ role, content: data });
      input.push(...calls);
    } else {
      input.push({ role, content: parts.length ? data : null,
        ...(calls.length ? { tool_calls: calls } : {}),
        ...(deepseek && reasoning ? { reasoning_content: reasoning } : {}) });
    }
  };

  append('system', blocks(body.system).map((block) => content(block, responses)));
  for (const msg of body.messages) {
    if (!['system', 'user', 'assistant'].includes(msg?.role)) throw badRequest('Invalid message role.');
    let parts = [];
    const calls = [];
    let reasoning = '';
    for (const block of blocks(msg.content)) {
      if (block?.type === 'thinking') {
        reasoning += text(block.thinking);
      } else if (block?.type === 'redacted_thinking') {
        // Native signed thinking has no portable representation.
      } else if (block?.type === 'tool_use' && msg.role === 'assistant') {
        if (!text(block.id) || !text(block.name) || !object(block.input)) throw badRequest('Invalid tool call.');
        const args = JSON.stringify(block.input);
        if (responses) {
          append('assistant', parts);
          parts = [];
          input.push({ type: 'function_call', call_id: block.id, name: block.name, arguments: args });
        } else {
          calls.push({ id: block.id, type: 'function', function: { name: block.name, arguments: args } });
        }
      } else if (block?.type === 'tool_result' && msg.role === 'user') {
        if (!text(block.tool_use_id)) throw badRequest('Invalid tool result.');
        const output = blocks(block.content).map((part) => content(part, responses));
        const words = output.filter((part) => part.type === 'text' || part.type === 'input_text').map((part) => part.text).join('\n');
        input.push(responses
          ? { type: 'function_call_output', call_id: block.tool_use_id, output: words }
          : { role: 'tool', tool_call_id: block.tool_use_id, content: words });
        // Chat Completions requires all tool messages together, so images
        // from their results follow as user content after the last result.
        parts.push(...output.filter((part) => part.type !== 'text' && part.type !== 'input_text'));
      } else {
        parts.push(content(block, responses));
      }
    }
    append(msg.role, parts, calls, reasoning);
  }

  const functions = array(body.tools).filter((tool) => text(tool?.name) && object(tool.input_schema)).map((tool) => ({
    name: tool.name, description: text(tool.description), parameters: tool.input_schema,
    ...(responses ? { strict: false } : {}),
  }));
  let choice;
  switch (body.tool_choice?.type) {
    case 'auto': choice = 'auto'; break;
    case 'any': choice = 'required'; break;
    case 'none': choice = 'none'; break;
    case 'tool': {
      const name = body.tool_choice.name;
      if (!functions.some((fn) => fn.name === name)) throw badRequest('The requested tool is not available.');
      choice = responses ? { type: 'function', name } : { type: 'function', function: { name } };
      break;
    }
  }
  const officialOpenAi = new URL(baseUrl).hostname === 'api.openai.com';
  const openAiReasoning = officialOpenAi && /^(?:o[134](?:-|$)|gpt-5(?:[.-]|$))/i.test(body.model);
  return {
    model: body.model, stream: body.stream === true,
    ...(responses
      ? { input, max_output_tokens: Math.max(16, body.max_tokens), store: false }
      : { messages: input, [officialOpenAi ? 'max_completion_tokens' : 'max_tokens']: body.max_tokens }),
    ...(!responses && body.stream === true ? { stream_options: { include_usage: true } } : {}),
    ...(!openAiReasoning && typeof body.temperature === 'number' ? { temperature: body.temperature } : {}),
    ...(!openAiReasoning && typeof body.top_p === 'number' ? { top_p: body.top_p } : {}),
    ...(!responses && !openAiReasoning && array(body.stop_sequences).length ? { stop: body.stop_sequences } : {}),
    ...(functions.length ? {
      tools: functions.map((fn) => responses ? { type: 'function', ...fn } : { type: 'function', function: fn }),
      ...(choice ? { tool_choice: choice } : {}),
      ...(body.tool_choice?.disable_parallel_tool_use === true ? { parallel_tool_calls: false } : {}),
    } : {}),
  };
}

function stopReason(finish, tool) {
  if (finish === 'length' || finish === 'max_output_tokens') return 'max_tokens';
  if (finish === 'content_filter') return 'refusal';
  if (tool || finish === 'tool_calls' || finish === 'function_call') return 'tool_use';
  return 'end_turn';
}

function usage(raw) {
  const cached = tokens(raw?.prompt_tokens_details?.cached_tokens ?? raw?.input_tokens_details?.cached_tokens);
  return {
    input_tokens: Math.max(0, tokens(raw?.prompt_tokens ?? raw?.input_tokens) - cached),
    output_tokens: tokens(raw?.completion_tokens ?? raw?.output_tokens),
    ...(cached ? { cache_read_input_tokens: cached } : {}),
  };
}

function toolBlock(id, name, args) {
  if (!text(id) || !text(name)) throw badReply();
  let input;
  try { input = JSON.parse(text(args) || '{}'); } catch (_) { throw badReply(); }
  if (!object(input)) throw badReply();
  return { type: 'tool_use', id, name, input };
}

function completeReply(raw, protocol, model, fallbackID) {
  if (!object(raw) || raw.error) throw badReply();
  const result = [];
  const addText = (value) => { if (text(value)) result.push({ type: 'text', text: value }); };
  let finish;
  if (protocol === 'responses') {
    if (!Array.isArray(raw.output) || !['completed', 'incomplete', undefined].includes(raw.status)) throw badReply();
    for (const item of raw.output) {
      if (item?.type === 'message') {
        for (const part of array(item.content)) addText(part?.text ?? part?.refusal);
      } else if (item?.type === 'function_call') {
        result.push(toolBlock(item.call_id, item.name, item.arguments));
      }
    }
    finish = raw.incomplete_details?.reason;
  } else {
    const choice = array(raw.choices)[0];
    if (!object(choice?.message)) throw badReply();
    const message = choice.message;
    if (text(message.reasoning_content)) result.push({ type: 'thinking', thinking: message.reasoning_content, signature: '' });
    addText(message.content ?? message.refusal);
    for (const call of array(message.tool_calls)) result.push(toolBlock(call?.id, call?.function?.name, call?.function?.arguments));
    finish = choice.finish_reason;
  }
  return { id: text(raw.id) || fallbackID, type: 'message', role: 'assistant', model, content: result,
    stop_reason: stopReason(finish, result.some((part) => part.type === 'tool_use')),
    stop_sequence: null, usage: usage(raw.usage) };
}

// An event is streamed as soon as its delimiter arrives, not at end-of-body.
async function* events(body, signal, onBytes) {
  let pending = '';
  let data = [];
  let size = 0;
  const decoder = new TextDecoder();
  for await (const bytes of body) {
    signal.throwIfAborted();
    onBytes();
    pending += decoder.decode(bytes, { stream: true });
    let offset = 0;
    for (let nl; (nl = pending.indexOf('\n', offset)) !== -1; offset = nl + 1) {
      let line = pending.slice(offset, nl);
      if (line.endsWith('\r')) line = line.slice(0, -1);
      if (line.startsWith('data:')) {
        const value = line[5] === ' ' ? line.slice(6) : line.slice(5);
        size += value.length + 1;
        if (size > MAX_EVENT) throw badReply();
        data.push(value);
      } else if (!line && data.length) {
        yield data.join('\n');
        data = [];
        size = 0;
      } else if (line.startsWith(':')) {
        yield null; // upstream heartbeat
      }
    }
    pending = pending.slice(offset);
    if (pending.length + size > MAX_EVENT) throw badReply();
  }
  if (data.length || pending.trim()) throw badReply();
}

// Shared Anthropic event writer for both upstream protocols.
class MessageStream {
  constructor(model, id, write) {
    this.model = model;
    this.id = id;
    this.write = write;
    this.started = false;
    this.nextIndex = 0;
    this.open = new Map();
    this.seen = new Set();
    this.calls = new Map();
  }
  event(type, fields = {}) { return this.write({ type, ...fields }); }
  async start(used) {
    if (this.started) return;
    this.started = true;
    await this.event('message_start', { message: { id: this.id, type: 'message', role: 'assistant', model: this.model,
      content: [], stop_reason: null, stop_sequence: null, usage: { ...usage(used), output_tokens: 0 } } });
  }
  async block(key, block) {
    await this.start();
    if (this.open.has(key)) return this.open.get(key);
    if (this.nextIndex >= 1024) throw badReply();
    const index = this.nextIndex++;
    this.open.set(key, index);
    this.seen.add(key);
    await this.event('content_block_start', { index, content_block: block });
    return index;
  }
  async close(key) {
    const index = this.open.get(key);
    if (index == null) return;
    this.open.delete(key);
    await this.event('content_block_stop', { index });
  }
  async delta(key, value, thinking = false) {
    if (!text(value)) return;
    const index = await this.block(key, thinking
      ? { type: 'thinking', thinking: '', signature: '' }
      : { type: 'text', text: '' });
    await this.event('content_block_delta', { index, delta: thinking
      ? { type: 'thinking_delta', thinking: value }
      : { type: 'text_delta', text: value } });
  }
  async tool(key, id, name, fragment, finalArgs) {
    if (!this.calls.has(key) && this.calls.size >= 256) throw badReply();
    const call = this.calls.get(key) ?? { id: '', name: '', args: '' };
    if (id) call.id = id;
    if (name) call.name = name;
    this.calls.set(key, call);
    const add = text(fragment) || (call.args ? '' : text(finalArgs));
    call.args += add;
    if (call.args.length > MAX_EVENT) throw badReply();
    if (add && this.open.has(key)) {
      await this.event('content_block_delta', { index: this.open.get(key), delta: { type: 'input_json_delta', partial_json: add } });
    } else if (call.id && call.name && (call.args || finalArgs != null) && !this.seen.has(key)) {
      const index = await this.block(key, { type: 'tool_use', id: call.id, name: call.name, input: {} });
      if (call.args) await this.event('content_block_delta', { index, delta: { type: 'input_json_delta', partial_json: call.args } });
    }
  }
  async finish(reason, used) {
    for (const [key, call] of this.calls) {
      toolBlock(call.id, call.name, call.args); // never report partial arguments as completed
      if (!this.seen.has(key)) await this.tool(key, '', '', '', '{}');
    }
    await this.start();
    for (const key of this.open.keys()) await this.close(key);
    await this.event('message_delta', { delta: { stop_reason: stopReason(reason, this.calls.size > 0), stop_sequence: null }, usage: usage(used) });
    await this.event('message_stop');
  }
}

async function relayStream(upstream, stream, protocol, signal, onBytes) {
  let finish;
  let used;
  let terminal = false;
  for await (const payload of events(upstream, signal, onBytes)) {
    if (payload == null) { await stream.event('ping'); continue; }
    if (payload === '[DONE]') {
      if (protocol !== 'chatCompletions' || (!finish && !stream.started)) throw badReply();
      terminal = true;
      break;
    }
    const chunk = JSON.parse(payload);
    if (!object(chunk) || chunk.error || chunk.type === 'error' || chunk.type === 'response.failed') throw badReply();
    if (protocol === 'chatCompletions') {
      if (!Array.isArray(chunk.choices)) throw badReply();
      used = chunk.usage ?? used;
      const choice = chunk.choices[0];
      if (choice == null) continue;
      const part = choice.delta;
      finish = choice.finish_reason ?? finish;
      if (text(part?.reasoning_content)) await stream.delta('thinking', part.reasoning_content, true);
      if (text(part?.content ?? part?.refusal)) {
        await stream.close('thinking');
        await stream.delta('text', part.content ?? part.refusal);
      }
      for (const call of array(part?.tool_calls)) {
        await stream.close('thinking');
        await stream.close('text');
        await stream.tool(`tool:${call.index ?? 0}`, call.id, call.function?.name, call.function?.arguments);
      }
    } else {
      const key = `text:${chunk.output_index ?? 0}:${chunk.content_index ?? 0}`;
      const tool = `tool:${chunk.output_index ?? 0}`;
      if (chunk.type === 'response.output_text.delta' || chunk.type === 'response.refusal.delta') {
        await stream.delta(key, chunk.delta);
      } else if (chunk.type === 'response.output_text.done' || chunk.type === 'response.refusal.done') {
        if (!stream.seen.has(key)) await stream.delta(key, chunk.text ?? chunk.refusal);
        await stream.close(key);
      } else if (chunk.type === 'response.reasoning_summary_text.delta') {
        await stream.delta(`thinking:${chunk.output_index ?? 0}:${chunk.summary_index ?? 0}`, chunk.delta, true);
      } else if (chunk.type === 'response.reasoning_summary_text.done') {
        const thinkingKey = `thinking:${chunk.output_index ?? 0}:${chunk.summary_index ?? 0}`;
        if (!stream.seen.has(thinkingKey)) await stream.delta(thinkingKey, chunk.text, true);
        await stream.close(thinkingKey);
      } else if (chunk.type === 'response.output_item.added' || chunk.type === 'response.output_item.done') {
        const item = chunk.item;
        if (item?.type === 'function_call') {
          await stream.tool(tool, item.call_id, item.name, '', chunk.type.endsWith('.done') ? item.arguments : undefined);
          if (chunk.type.endsWith('.done')) await stream.close(tool);
        }
      } else if (chunk.type === 'response.function_call_arguments.delta' || chunk.type === 'response.function_call_arguments.done') {
        if (chunk.type.endsWith('.done')) await stream.tool(tool, '', '', '', chunk.arguments);
        else await stream.tool(tool, '', '', chunk.delta);
      } else if (chunk.type === 'response.completed' || chunk.type === 'response.incomplete') {
        if (!object(chunk.response) || chunk.response.error) throw badReply();
        used = chunk.response.usage;
        finish = chunk.response.incomplete_details?.reason;
        // Some compatible gateways send content only on the final event.
        for (const [index, item] of array(chunk.response.output).entries()) {
          if (item?.type === 'function_call') {
            await stream.tool(`tool:${index}`, item.call_id, item.name, '', item.arguments);
          } else if (item?.type === 'message') {
            for (const [partIndex, part] of array(item.content).entries()) {
              const itemKey = `text:${index}:${partIndex}`;
              if (!stream.seen.has(itemKey)) await stream.delta(itemKey, part?.text ?? part?.refusal);
            }
          }
        }
        terminal = true;
        break;
      }
    }
  }
  if (!terminal && !(protocol === 'chatCompletions' && finish)) throw badReply();
  await stream.finish(finish, used);
}

async function readJson(body, status) {
  const chunks = [];
  let size = 0;
  for await (const raw of body) {
    const chunk = Buffer.from(raw);
    size += chunk.length;
    if (size > MAX_BODY) throw new GatewayError(status, 'The request or reply is too large.');
    chunks.push(chunk);
  }
  try {
    const parsed = JSON.parse(Buffer.concat(chunks).toString('utf8'));
    if (object(parsed)) return parsed;
  } catch (_) { /* use the fixed diagnostic below */ }
  throw new GatewayError(status, 'Expected a JSON object.');
}

async function loadGateway(settingsFile, port) {
  const fs = require('node:fs');
  const handle = await fs.promises.open(settingsFile, fs.constants.O_RDONLY | fs.constants.O_NOFOLLOW | fs.constants.O_NONBLOCK);
  try {
    const stat = await handle.stat();
    if (!stat.isFile() || stat.size > 1024 * 1024) return null;
    const settings = JSON.parse(await handle.readFile('utf8'));
    const selected = settings?.ocPlusClaudeBridge;
    const token = text(settings?.env?.ANTHROPIC_AUTH_TOKEN);
    if (!object(selected) || !Object.hasOwn(paths, selected.protocol) || !KEY.test(token) ||
        settings?.env?.ANTHROPIC_BASE_URL !== `http://127.0.0.1:${port}`) return null;
    const root = new URL(selected.baseUrl);
    const key = text(selected.key);
    if (!['https:', 'http:'].includes(root.protocol) || root.username || root.password || root.search || root.hash ||
        !key || key.length > 4096 || /[\x00-\x20\x7f]/.test(key)) return null;
    root.pathname = root.pathname.replace(/\/+$/, '') + paths[selected.protocol];
    const models = array(settings.modelPicker?.options).slice(0, 500).map((entry) => text(entry?.model)).filter((id) => MODEL.test(id));
    if (!models.length) return null;
    const headers = new Headers({ authorization: `Bearer ${key}`, 'content-type': 'application/json' });
    for (const [name, value] of Object.entries(object(selected.headers) ? selected.headers : {})) {
      if (typeof value === 'string' && !/^(?:host|content-length|content-type|accept|connection|transfer-encoding|upgrade|proxy-.*)$/i.test(name)) {
        headers.set(name, value);
      }
    }
    return { token, url: root, protocol: selected.protocol, headers, models: new Set(models) };
  } finally {
    await handle.close();
  }
}

function sendJson(res, status, payload) {
  res.writeHead(status, { 'content-type': 'application/json', 'cache-control': 'no-store' });
  res.end(JSON.stringify(payload));
}

function errorBody(status, message) {
  const type = ({ 400: 'invalid_request_error', 401: 'authentication_error', 403: 'permission_error',
    404: 'not_found_error', 413: 'request_too_large', 429: 'rate_limit_error' })[status] || 'api_error';
  return { type: 'error', error: { type, message } };
}

function startBridge({ settingsFile, port = PORT }) {
  const { createServer } = require('node:http');
  const { randomUUID, timingSafeEqual } = require('node:crypto');
  const { once } = require('node:events');
  // No CORS, arbitrary destinations, redirects, or credential logging.
  const server = createServer({ requestTimeout: 60_000, headersTimeout: 10_000 }, async (req, res) => {
    const controller = new AbortController();
    const { signal } = controller;
    const stop = () => controller.abort();
    res.once('close', stop);
    let idle;
    let deadline;
    const timedOut = () => controller.abort(new GatewayError(504, 'The provider did not respond in time.'));
    const onBytes = () => { clearTimeout(idle); idle = setTimeout(timedOut, 120_000); };
    const write = async (event) => {
      signal.throwIfAborted();
      if (!res.write(`event: ${event.type}\ndata: ${JSON.stringify(event)}\n\n`)) {
        await once(res, 'drain', { signal });
      }
    };
    try {
      const path = text(req.url).split('?')[0];
      if (req.method === 'HEAD' && path === '/api/hello') { res.writeHead(204).end(); return; }
      const localPort = server.address().port;
      const auth = text(req.headers.authorization);
      const localToken = auth.startsWith('Bearer ') ? auth.slice(7) : '';
      if (req.headers.origin || !KEY.test(localToken)) throw new GatewayError(401, 'Invalid local credential.');
      const gateway = await loadGateway(settingsFile, localPort).catch(() => null);
      if (!gateway || !timingSafeEqual(Buffer.from(localToken), Buffer.from(gateway.token))) {
        throw new GatewayError(401, 'Claude Code provider changed. Reopen the session and try again.');
      }
      if (req.method === 'GET' && path === '/v1/models') {
        sendJson(res, 200, { data: [...gateway.models].map((id) => ({ id, type: 'model', display_name: id, created_at: '1970-01-01T00:00:00Z' })), has_more: false });
        return;
      }
      if (req.method !== 'POST' || path !== '/v1/messages') throw new GatewayError(404, 'Endpoint not available.');
      if (Number(req.headers['content-length']) > MAX_BODY) throw new GatewayError(413, 'The request is too large.');
      const body = await readJson(req, 400);
      if (!gateway.models.has(body.model)) throw new GatewayError(404, 'The requested model is not enabled for this provider.');
      const upstreamBody = toUpstream(body, gateway.protocol, gateway.url);
      gateway.headers.set('accept', body.stream ? 'text/event-stream, application/json' : 'application/json');
      idle = setTimeout(timedOut, 175_000);
      deadline = setTimeout(timedOut, 590_000);
      const response = await fetch(gateway.url, { method: 'POST', headers: gateway.headers,
        body: JSON.stringify(upstreamBody), redirect: 'error', signal });
      if (!response.ok) {
        const retryAfter = response.headers.get('retry-after');
        if (retryAfter && /^\d{1,4}$/.test(retryAfter)) res.setHeader('retry-after', retryAfter);
        throw new GatewayError(response.status, `The provider rejected the request (HTTP ${response.status}).`);
      }
      onBytes();
      const id = `msg_${randomUUID()}`;
      const sse = (response.headers.get('content-type') || '').includes('text/event-stream');
      if (body.stream === true) {
        res.writeHead(200, { 'content-type': 'text/event-stream; charset=utf-8', 'cache-control': 'no-store' });
        res.flushHeaders();
        const stream = new MessageStream(body.model, id, write);
        if (sse) {
          await relayStream(response.body, stream, gateway.protocol, signal, onBytes);
        } else {
          const raw = await readJson(response.body, 502);
          const reply = completeReply(raw, gateway.protocol, body.model, id);
          await stream.start(raw.usage);
          for (const [index, part] of reply.content.entries()) {
            const block = `body:${index}`;
            if (part.type === 'tool_use') await stream.tool(block, part.id, part.name, '', JSON.stringify(part.input));
            else await stream.delta(block, part.text ?? part.thinking, part.type === 'thinking');
            await stream.close(block);
          }
          const finish = reply.stop_reason === 'max_tokens' ? 'length' : reply.stop_reason === 'refusal' ? 'content_filter' : null;
          await stream.finish(finish, raw.usage);
        }
        res.end();
      } else {
        sendJson(res, 200, completeReply(await readJson(response.body, 502), gateway.protocol, body.model, id));
      }
    } catch (raw) {
      if (res.destroyed) return;
      const error = raw instanceof GatewayError ? raw : signal.reason instanceof GatewayError ? signal.reason : badReply();
      const body = errorBody(error.status, error.message);
      if (res.headersSent) res.end(`event: error\ndata: ${JSON.stringify(body)}\n\n`);
      else {
        if (error.status < 500 && error.status !== 429) res.setHeader('x-should-retry', 'false');
        sendJson(res, error.status, body);
      }
    } finally {
      clearTimeout(idle);
      clearTimeout(deadline);
      res.removeListener('close', stop);
      stop();
    }
  });
  server.listen(port, '127.0.0.1');
  return server;
}

// Paseo 0.11.x forks this npm entry. NODE_OPTIONS is inherited by the
// supervisor so the bridge follows worker restarts, not other agent CLIs.
if (process.env.CLAUDE_CONFIG_DIR && process.argv[1]?.endsWith('/@getpaseo/server/dist/server/server/daemon-worker.js')) {
  const path = require('node:path');
  startBridge({ settingsFile: path.join(process.env.CLAUDE_CONFIG_DIR, 'settings.json') })
    .on('error', () => process.stderr.write('The local Claude Code adapter could not listen.\n'))
    .unref();
}

module.exports = { startBridge, toUpstream };
