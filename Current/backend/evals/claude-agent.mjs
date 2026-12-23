// Runs one request through Claude Code with only the eval's MCP tools available.
// It uses the machine's existing Claude Code sign-in, so no API key is needed.
import { spawn } from 'node:child_process';
import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

const systemPrompt = 'You help one person manage their household budget with the Tender tools. ' +
  'They read your reply later and can\'t answer during this session. If you need a decision from them, make no change and end with the question. ' +
  'Finish by saying briefly what you did or found.';

export class AgentError extends Error {}

export async function runClaude({ url, prompt, model, timeoutMs }) {
  const directory = await mkdtemp(join(tmpdir(), 'tender-eval-'));
  try {
    const output = await new Promise((resolve, reject) => {
      const child = spawn('claude', [
        '--print', '--output-format', 'json', '--model', model,
        '--system-prompt', systemPrompt,
        '--tools', '', '--strict-mcp-config', '--setting-sources', '', '--no-session-persistence',
        '--mcp-config', JSON.stringify({ mcpServers: { tender: { type: 'http', url } } }),
        '--allowedTools', 'mcp__tender',
      ], { cwd: directory, stdio: ['pipe', 'pipe', 'pipe'], env: { ...process.env, ENABLE_TOOL_SEARCH: 'false' } });
      let stdout = '', stderr = '', timedOut = false;
      const timer = setTimeout(() => { timedOut = true; child.kill('SIGKILL'); }, timeoutMs);
      child.stdout.on('data', data => { stdout += data; });
      child.stderr.on('data', data => { stderr += data; });
      child.on('error', error => { clearTimeout(timer); reject(new AgentError(`Could not start claude: ${error.message}`)); });
      child.on('close', code => {
        clearTimeout(timer);
        if (timedOut) reject(new AgentError(`No answer after ${timeoutMs / 1000} s`));
        else if (!stdout.trim()) reject(new AgentError(`claude exited with code ${code}: ${stderr.trim().slice(0, 300)}`));
        else resolve(stdout);
      });
      child.stdin.end(prompt);
    });
    let result;
    try { result = JSON.parse(output); } catch { throw new AgentError(`Unreadable output: ${output.slice(0, 300)}`); }
    if (result.is_error || typeof result.result !== 'string') throw new AgentError(String(result.result ?? result.subtype).slice(0, 300));
    return {
      answer: result.result, seconds: result.duration_ms / 1000, turns: result.num_turns,
      costUSD: result.total_cost_usd, models: Object.keys(result.modelUsage ?? {}),
    };
  } finally {
    await rm(directory, { recursive: true, force: true });
  }
}
