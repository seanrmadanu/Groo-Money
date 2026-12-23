# Test accounts

Two made-up people for trying sign-in, sign-out and switching accounts. They work only in a debug
build in the iPhone simulator. Nothing reaches Firebase, the cloud copy, a bank or Gmail, and the
real sign-in and ledger on that simulator aren't touched.

## Try it in Xcode

1. Open `Tender.xcodeproj`.
2. In the toolbar, choose the **Test Accounts** scheme and any iPhone simulator, then press Run.
3. On the welcome page, tap **Sign in as Avery Test** or **Sign in as Jordan Test**. You can also
   choose **Continue with email** and type the details below.
4. To sign out, open Settings (top right on Home) and tap **Sign Out**.

| Person | Email | Password | Starts with |
| --- | --- | --- | --- |
| Avery Test | avery@example.invalid | avery-test-only | $2,400.00 checking, Avery’s Bakery |
| Jordan Test | jordan@example.invalid | jordan-test-only | $310.55 savings, Jordan’s Books |

"Create Account" also works, with any made-up email. The line "Waiting on this phone" shows whether
anything from the last person is left behind. It should read 0 reminders and 0 requests after a sign-out.

## Try a problem

In Product > Scheme > Edit Scheme > Run > Arguments, add one of these after `--test-accounts`:

- `--test-accounts-offline`: no internet.
- `--test-accounts-expired`: the saved sign-in is no longer accepted, so Home asks you to sign in again.
- `--test-accounts-reset`: start over with fresh data each time.

## Try AI Connections

This runs the AI server on your Mac with a pretend Claude and ChatGPT. Nothing reaches the real ones.

1. In `backend`, run `npm ci`, then `node local-ai-server.mjs /tmp/groo-ai-cert`. Leave it running.
2. Trust its certificate in the simulator: `xcrun simctl keychain booted add-root-cert /tmp/groo-ai-cert/localhost.pem`.
3. Add `--test-accounts-local-ai` after `--test-accounts` and run the app.
4. For Claude, open `https://localhost:8798/claude` in the simulator's Safari. For ChatGPT, open
   `https://localhost:8798/chatgpt` on the Mac and type the code from Get My Code in the simulator.

The server forgets everything when it stops.

Google sign-in and connecting a bank aren't part of the test accounts.
The code is in `Tender/Services/TestAccounts.swift` and isn't compiled into a release build.
