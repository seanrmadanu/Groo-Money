// A small MCP client for the scripted solutions that check the tasks and graders.
import { randomUUID } from 'node:crypto';

export function connect(url) {
  async function call(name, args) {
    const response = await fetch(url, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Accept: 'application/json, text/event-stream' },
      body: JSON.stringify({ jsonrpc: '2.0', id: 1, method: 'tools/call', params: { name, arguments: args } }),
    });
    const { result, error } = await response.json();
    if (error) throw new Error(error.message);
    return { ok: !result.isError, value: result.structuredContent ?? result.content?.[0]?.text };
  }
  async function read(name, args = {}) {
    const { ok, value } = await call(name, args);
    if (!ok) throw new Error(JSON.stringify(value));
    return value;
  }
  // Builds one change from a fresh read. Send the same change again to retry it.
  async function prepare(args) {
    const { revision, now } = await read('tender_context');
    return { ...args, requestID: randomUUID(), issuedAt: now, expectedRevision: revision };
  }
  async function write(name, args) { return call(name, await prepare(args)); }
  return { call, read, prepare, write };
}
