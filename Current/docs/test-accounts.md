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
- `--test-icloud-full`: iCloud has no space left.
- `--test-icloud-signed-out`: the iPhone isn't signed in to iCloud.
- `--test-icloud-off`: a build without iCloud.

Test accounts save to a made-up iCloud, a folder in the simulator. It outlives Reset App, so you can
try bringing data back.

Google sign-in and connecting a bank aren't part of the test accounts.
The code is in `Tender/Services/TestAccounts.swift` and isn't compiled into a release build.
