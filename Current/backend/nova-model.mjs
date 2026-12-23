import Anthropic from '@anthropic-ai/sdk';
import { zodOutputFormat } from '@anthropic-ai/sdk/helpers/zod';
import { MODEL, worstCaseNanos, actualNanos } from './nova-budget.mjs';
import { LIMITS, instructions, planSchema } from './nova-plan.mjs';

const format = zodOutputFormat(planSchema);
// Text can't have more tokens than bytes. The extra allowance covers what the
// API adds around the request.
const fixedTokens = Buffer.byteLength(instructions) + Buffer.byteLength(JSON.stringify(format)) + 1000;

// The most one question can cost.
export const mostNanos = content => worstCaseNanos(fixedTokens + Buffer.byteLength(content), LIMITS.outputTokens);

export async function ask(apiKey, content) {
  // No retries: each paid attempt needs its own reserved amount.
  const client = new Anthropic({ apiKey, maxRetries: 0, timeout: 10000 });
  try {
    const message = await client.messages.create({
      model: MODEL.id, max_tokens: LIMITS.outputTokens, system: instructions,
      output_config: { effort: 'low', format },
      messages: [{ role: 'user', content }],
    });
    const text = message.stop_reason === 'end_turn' ? message.content.find(block => block.type === 'text')?.text : undefined;
    return { nanos: actualNanos(message.usage), text };
  } catch (error) {
    // A rejected or overloaded request isn't charged. After a timeout, a dropped
    // connection or a gateway error we can't know, so the hold stays.
    const refused = error instanceof Anthropic.APIError && (error.status >= 400 && error.status < 500 || error.status === 529);
    return { nanos: refused ? 0 : null };
  }
}
