# Claude and ChatGPT directory listings

Nothing has been submitted. Submitting, publishing and choosing the public name and contact are the owner's decisions.

## Settings on the AI connection server

Each one is off until it is set in `backend/wrangler.ai.jsonc` or as a Worker secret.

- `PUBLISHER_NAME` and `SUPPORT_EMAIL`: turn on `/privacy`, `/terms` and `/support`. Both are public.
- `REVIEW_OWNERS`: account values printed by `scripts/review-account.mjs`. Only these accounts can say yes on the web page with an email and password. Everyone else says yes in the iPhone app. Clear it when no review is open.
- `OPENAI_CHALLENGE`: the token OpenAI gives during its address check.

## Before submitting

1. Move to the final server address. OpenAI doesn't allow the address to change after publishing. Existing connections have to be made again after a move.
2. Decide whether the tool names, which start with `tender_`, should change at the same time.
3. Deploy, run `scripts/review-account.mjs`, set `REVIEW_OWNERS`, then connect as the reviewer and try every tool.
