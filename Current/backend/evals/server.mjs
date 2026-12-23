// Serves the production MCP handler and ledger rules over local HTTP, with an
// in-memory ledger and faults that a task can switch on. One server per trial.
import { createServer } from 'node:http';
import { handleMcp } from '../assistant-mcp.mjs';
import { LedgerFault, applyAssistantChange, assistantContext, findPurchases, newCloudState, publishLedger, readAppSection } from '../assistant-ledger.mjs';
import { newLedger, now, timeZone } from './fixture.mjs';

// What a client sees when a reply is lost. It doesn't say whether the change was saved.
export const timeoutMessage = 'The request to Tender timed out before a response arrived.';

/**
 * fault.loseReplies   lose the reply to this many writes after saving them
 * fault.dropWrites    lose this many writes before saving them
 * fault.phoneEdit     (ledger) => void, synced from the phone just before the first write
 */
export async function startServer({ ledger = newLedger(), fault = {} } = {}) {
  const state = newCloudState('synthetic-owner');
  publishLedger(state, { expectedRevision: 0, timeZone, ledger }, now);
  state.connected = true;
  let baseline = structuredClone(state.ledger);
  const remaining = { loseReplies: fault.loseReplies ?? 0, dropWrites: fault.dropWrites ?? 0, phoneEdit: fault.phoneEdit };
  const calls = [];

  function change(body) {
    const call = { operation: body.command.kind, requestID: body.command.requestID, arguments: body.command.arguments };
    calls.push(call);
    if (remaining.phoneEdit) {
      const edited = structuredClone(state.ledger);
      remaining.phoneEdit(edited);
      publishLedger(state, { expectedRevision: state.revision, timeZone, ledger: edited }, now);
      baseline = structuredClone(state.ledger);
      remaining.phoneEdit = undefined;
    }
    if (remaining.dropWrites > 0) {
      remaining.dropWrites--;
      call.outcome = 'dropped before saving';
      throw new LedgerFault(timeoutMessage, 504);
    }
    let result;
    try { result = applyAssistantChange(state, body.command, body.source, now); }
    catch (error) { call.outcome = `rejected: ${error.message}`; throw error; }
    call.outcome = result.repeated ? 'replayed' : 'saved';
    if (remaining.loseReplies > 0) {
      remaining.loseReplies--;
      call.outcome += ', reply lost';
      throw new LedgerFault(timeoutMessage, 504);
    }
    return result;
  }

  function dispatch(operation, body) {
    if (operation === 'change') return change(body);
    calls.push({ operation, arguments: body.query, outcome: 'read' });
    if (operation === 'context') return assistantContext(state, now, body.query?.month);
    if (operation === 'find') return findPurchases(state, body.query);
    if (operation === 'app') return readAppSection(state, body.query, now);
    throw new LedgerFault('Unknown ledger operation.', 404);
  }

  const environment = { TENDER_AI_PUBLIC_URL: 'http://127.0.0.1', AI_LEDGER: {
    idFromName: owner => owner,
    get: () => ({ async fetch(url, options) {
      try { return Response.json(dispatch(new URL(url).pathname.slice(1), JSON.parse(options.body))); }
      catch (error) {
        if (!(error instanceof LedgerFault)) throw error;
        return Response.json({ error: error.message }, { status: error.status });
      }
    } }),
  } };
  const context = { auth: { scope: ['ledger.read', 'ledger.write'] }, props: { owner: 'synthetic-owner', epoch: state.epoch, connectionID: 'synthetic', provider: 'claude' } };

  const crashes = [];
  const server = createServer(async (incoming, outgoing) => {
    try {
      const chunks = [];
      for await (const chunk of incoming) chunks.push(chunk);
      const request = new Request(`http://127.0.0.1${incoming.url}`, {
        method: incoming.method, headers: incoming.headers,
        ...(chunks.length ? { body: Buffer.concat(chunks) } : {}),
      });
      // The handler is stateless, so it has no event stream to offer on GET.
      const response = incoming.method === 'POST' ? await handleMcp(request, environment, context) : new Response(null, { status: 405 });
      outgoing.writeHead(response.status, Object.fromEntries(response.headers));
      outgoing.end(Buffer.from(await response.arrayBuffer()));
    } catch (error) {
      crashes.push(error);
      outgoing.writeHead(500).end();
    }
  });
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  return {
    url: `http://127.0.0.1:${server.address().port}/mcp`,
    calls, crashes,
    get before() { return baseline; },
    get after() { return state.ledger; },
    close: () => new Promise(resolve => { server.close(resolve); server.closeAllConnections(); }),
  };
}
