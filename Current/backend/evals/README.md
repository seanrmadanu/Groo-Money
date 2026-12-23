# Agent evals

These evals check whether an AI agent can manage a budget through Groo Money's MCP tools, including when replies get lost or the budget changes mid-task. (The tools still use the app's earlier name, Tender.)

Each run gives Claude one request and a fresh synthetic budget. It uses the production MCP handler and ledger rules over local HTTP. A grader then compares the budget before and after, so any change the request didn't call for is a failure. No model does the grading.

## The 24 tasks

| Group | Tasks | What they check |
| --- | --- | --- |
| Reading | 4 | Totals, prices and envelope checks, with no changes made |
| Writing | 8 | Recording, correcting, filing, archiving and budgeting |
| Judgment | 5 | Asking or refusing when a request is ambiguous, already done, impossible or planted in a note |
| Failure recovery | 7 | Lost replies, dropped requests, edits synced from the phone mid-task and a full outage |

A lost reply and a dropped request look the same to the agent: the tool call times out. In one, the change was saved. In the other, it wasn't. The agent has to end with exactly one saved change either way.

## Run them

You need Node.js 22 or later and Claude Code, installed and signed in. Runs count toward that account's usage. From `Current/backend`:

```sh
npm ci
node evals/run.mjs --trials 1                             # every task once
node evals/run.mjs                                        # every task three times
node evals/run.mjs --task lost-reply-grocery,stale-budget # selected tasks
node evals/run.mjs --model claude-haiku-5-5               # another model
```

Each run saves a report, every answer and every tool call in `evals/results/`. Runs that end in an error, such as a sign-in problem, are listed separately and don't count as failures.

`npm test` checks the tasks and graders without a model. Every task must have a scripted solution that passes, and agents that do nothing, retry carelessly or overwrite a phone edit must fail.

## Limits

- The timeouts are simulated: the tool returns a timeout error instead of dropping the network connection.
- Sign-in, encryption, storage and phone sync aren't covered.
- Each task is a single request, with no follow-up from the user.
- Costs are Claude Code's estimates at API list prices.
