# Friends' test accounts

Five email logins for friends to use on their own iPhones, without a real Gmail or bank. They are
different from the simulator-only people in [test-accounts.md](test-accounts.md).

| Login | Bank accounts at "First Platypus Bank" |
| --- | --- |
| friend1@friends.groomoney.example | Everyday Checking $1,840.25, Rainy Day Savings $5,200.00 |
| friend2@friends.groomoney.example | Everyday Checking $620.40, Rainy Day Savings $1,100.00 |
| friend3@friends.groomoney.example | Everyday Checking $3,275.90, Rainy Day Savings $12,400.00 |
| friend4@friends.groomoney.example | Everyday Checking $285.15, Rainy Day Savings $450.00 |
| friend5@friends.groomoney.example | Everyday Checking $2,110.70, Rainy Day Savings $8,050.00 |

This repository is public, so the passwords are not here. They are in Sean's private logins file.

## How it works

- The logins are ordinary Firebase email sign-ups. The app doesn't ask people to verify their email,
  so made-up addresses work. A password reset email has nowhere to go, so keep the logins file.
- `.example` is a reserved ending. Nobody can own one of these addresses.
- The app sends these logins to a separate test bank server (`backend/wrangler.test-bank.jsonc`),
  which only talks to Plaid Sandbox. Every other login still uses the live bank server.
- A test login refuses real bank data, and a normal login refuses test bank data.
- Each friend starts with no budget. The bank accounts bring about eight weeks of made-up purchases.
- AI Connections works as it does for anyone: each friend connects their own Claude or ChatGPT.

Older builds don't know about the test bank. On build 18 or earlier, a test login reaches the live
bank server, so give friends only a build that includes this change.

## Put the test bank online

On the Mac, with Wrangler signed in to Cloudflare:

1. Save the logins file as `Documents/Groo Money friend logins.json`.
2. Run `zsh scripts/set-up-test-bank.zsh` and paste the two Plaid Sandbox keys when it asks.

It is safe to run again. It leaves the live bank server alone.

## Try the bank login page too

A friend can also add another made-up bank. In the app, choose Import Bank Account via Plaid, pick
First Platypus Bank, and use the username `user_good` and the password `pass_good`.
