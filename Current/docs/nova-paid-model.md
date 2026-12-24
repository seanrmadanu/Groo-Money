# Nova's paid model

Status, 2026-12-23: the server is online at `groo-money-nova.tender-bank-bridge.workers.dev`, with the owner's approval. The app does not call it yet. It was checked once with the real model on 26 made-up questions: 25 passed, for $0.00446 in total, and the slowest took 2.0 seconds. The one miss was the check being too strict about a capital letter ("Chase"), which the app ignores; the check now ignores it too. With the chat guardrails, 43 of 44 passed for $0.00993. After two fixed replies were added, 45 of 46 passed for $0.01033. No blocked subject got a chat reply. The category rule was made clearer after that and still needs a check and a deploy.

## How a question is answered

1. Nova's own rules try first, then Apple's on-device model where the iPhone has it. Both are free.
2. Only a question neither can answer goes to `backend/nova-worker.mjs`, which asks Claude Haiku 5.5 to sort it into a fixed form: topic, period, store, category and so on (`backend/nova-plan.mjs`).
3. The app looks up the answer from the ledger with `Tender/Core/NovaPlan.swift`. The model never sees the ledger, and its form has no way to request a change. The only text it writes itself is a short chat reply.
4. If the paid model is off, over a limit or unsure, the server replies with `unavailable` and a reason, and Nova stays on its free answers.

## What leaves the phone

The question, the previous question for follow-ups, today's date and the names of the budget categories. Balances, purchases, stores, notes and account names stay on the phone unless the person types them in the question. The server keeps no questions, and Anthropic deletes API inputs and outputs within 30 days by default. The app must get a clear yes before the first question is sent (App Review Guideline 5.1.2(i)); the server refuses requests without `consent: 1`.

## What Nova may talk about

Nova answers questions about the person's own money, bills and shopping. It may also greet people, tell clean jokes and answer simple, settled general-knowledge questions. It must not touch politics, religion, identity, sex, violence, drugs, medical, legal, tax or investment advice, opinions about real people, or anything else likely to make someone uncomfortable.

- The instructions tell the model to use `off_topic` for all of these and whenever it isn't sure. The app then shows a fixed sentence, not the model's words.
- `chat` is the only topic whose text the model writes. The server drops it if the question or the reply contains a word from a blocked list, if it has a link, if it passes 300 characters, or if it claims to know the person's records or to have done something. The list errs towards blocking.
- Questions that suggest self-harm get a fixed message with the US 988 line. The clearest wordings are caught before the paid call, so no limit can hide it. A possible emergency gets a fixed message to call 911.

No filter is perfect. Add any slip to `backend/nova-real-check.mjs` and run it again.

## Limits

| Limit | Setting | Highest the code accepts |
| --- | --- | --- |
| Everyone together, per calendar month (UTC) | `NOVA_MONTHLY_USD`, $5 | $25 |
| Everyone together, per day | a fifth of the month | |
| One person, per day | `NOVA_USER_DAILY`, 20 questions | 50 |
| One person, per month | `NOVA_USER_MONTHLY`, 200 questions | 500 |
| One person, per minute | 5 questions | |
| One network, per day | 100 questions | |
| One question | 300 characters, one model call, 1,024 answer tokens, no retries | |

Before each call, the server sets aside the most that call could cost. It replaces that with the real cost afterwards. If the reply is lost, the full amount stays counted. A missing or too-high monthly amount turns the paid model off. Prices are in `backend/nova-budget.mjs` next to the model name: change both together.

## Turning it on

Each step needs the owner's approval.

1. In a separate Anthropic Console workspace, set the workspace's monthly spend limit to $5 and create an API key that works only there. Use that key for this server and nothing else: each server counts only its own spending, so a second one would get a second $5. Buy a small prepaid balance and leave auto-reload off. When the balance reaches zero, calls stop.
2. On the Mac, open `Set up Nova key.command`. It saves the key in the Keychain through a hidden prompt, then tries 46 made-up questions on the real model for 5 cents at most. Fix wrong readings before going on. Never put the key in the app, in Git or in a chat.
3. Set `NOVA_ENABLED` to `on`, then in `backend` run `npx wrangler deploy -c wrangler.nova.jsonc`. Without a key, the server still answers `off`.
4. Pass the key to Cloudflare without showing it: `security find-generic-password -a "$USER" -s groo-money-nova-anthropic-key -w | npx wrangler secret put ANTHROPIC_API_KEY -c wrangler.nova.jsonc`. `/health` then says `"ready": true`.
5. Release an app build that asks for consent, calls the server, and shows how Nova read the question.

## Turning it off

Set `NOVA_ENABLED` to `off` in the Cloudflare dashboard, or disable the API key in the Anthropic Console. Either one is enough. The free Nova keeps working.
