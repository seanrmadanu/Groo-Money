# Tender: user workflow test checklist

Prepared November 9, 2026 · Baseline source: **0.1.0 (10)**

This checklist matches all 38 workflows in the [development status and workflow inventory](Tender-Development-Status.md). The [master feature checklist](Tender-Feature-Checklist.md) includes the finer feature scope and pending capabilities. Every unchecked item is a test still to execute for this acceptance pass. Existing code or an old test result does not mark a manual case passed.

## Test setup and result tracking

- Use a simulator/debug test ledger or a disposable test installation/account. The current personal ledger was not changed to prepare this list.
- Run reset/delete-all tests only in a separate disposable installation: Reset App clears **all** local Tender account directories, not just the currently signed-in test account.
- Use test bank connections for link/revoke tests and two distinct test users for isolation. Never use real banking credentials in notes, screenshots or bug reports.
- Record: device/iOS, installed version/build, test ID, Pass / Fail / Blocked, date, and a short observation or screenshot. Check a box only after observing its expected result. If a prerequisite is missing, record Blocked.
- For arithmetic tests, begin with an offline account of **$500**, a cash wallet of **$100**, and no purchases. When a case says “isolated $500 fixture,” omit/archive cash and other accounts first in that test ledger.
- Use fixed expenses, recurring bills and manual purchases as distinct records; creating a reserve or tracking a subscription does not itself charge money.

## Automated evidence for this review

- [x] A01 — November 9 financial/core suite: **98 passed, 0 failed**. [Log](Current/build/workflow-audit-2026-11-09/core-tests.log).
- [x] A02 — November 9 backend suite: **73 passed, 0 failed**, including local runtime integration with mocked providers. [Log](Current/build/workflow-audit-2026-11-09/backend-tests.log). Local-server permission was required for the final run.
- [x] A03 — Connected ChatGPT read-only Tender context succeeded November 9. This verifies current connected reads, not bank freshness or AI writes reaching the phone.
- [ ] A04 — Run the simulator UI suite on the target revision and record its result. Existing tests are in `Current/UITests/TenderUITests.swift`; they were not rerun in this review.
- [ ] A05 — Verify the installed phone version/build and inspect the current screens. Build 10's November 2 installation/launch is historical evidence.
- [x] A06 — Expanded financial/core audit: **174 passed, 0 failed**, with executed coverage in all 17 core files. [Results](Tender-Test-Results-2026-11-09.md).
- [x] A07 — Expanded backend audit: **309 passed, 0 failed**, including all 19 AI-tool contracts, financial/privacy/storage boundaries and local runtime integration. [Log](Current/build/test-audit-2026-11-09/evidence/backend-final.log).
- [x] A08 — **57 synthetic performance cases** completed with correctness assertions; host timings and coverage limits are in the [audit report](Tender-Test-Results-2026-11-09.md). These establish a baseline; no universal latency threshold is claimed.
- [x] A09 — Final November 10 native simulator service suite: **68 passed, 0 failed, 0 skipped**, including isolated reset/Keychain cleanup. [Log](Current/build/test-audit-2026-11-09/evidence/service-final.log). This does not mark the manual device/provider cases below passed.

## Short smoke sequence

Run these before the complete checklist; use the detailed cases below to investigate failures.

1. Sign in, close and reopen Tender, then confirm the saved account/ledger appears.
2. Create a $500 offline account and $100 cash wallet in the test ledger.
3. Add $200 of unpaid fixed expenses: total envelope capacity should be $400 across those $600 balances.
4. Set a $300 monthly total and allocate $150 to Groceries and $100 to another envelope; $50 remains unallocated.
5. Record a $20 cash grocery purchase: cash becomes $80; the offline account remains $500.
6. Add a grocery plan with quantity 2 at $3 each: planned total $6; no new expense or balance deduction.
7. Record buying that planned item: one expense, the item linked to it, and one applicable deduction.
8. Ask connected ChatGPT to add a clearly named test grocery; sync Tender and confirm one item plus its source badge. Use the test connection/account.
9. Archive and restore an ordinary test purchase; verify the balance is reversed/reapplied only once when the snapshot is current.
10. Export a complete backup, restore into disposable test data, then relaunch offline and compare records and attachments.

## Start using Tender

### W01 — Email signup, sign-in and password reset · Critical

- [ ] T01.1 — Create an account with a full name; the correct profile name appears and the fresh ledger has no invented transactions or balances.
- [ ] T01.2 — Sign out, sign back in, then try an incorrect password; correct login restores the account and invalid login shows an error without opening another ledger.
- [ ] T01.3 — Request a password reset and complete it through the real provider; the new password works and the old one fails. Missing provider/email setup means Blocked.

### W02 — Google sign-in · Critical

- [ ] T02.1 — Complete Google sign-in and return to Tender; profile/account identity is correct and optional Gmail access is not required.
- [ ] T02.2 — Cancel Google sign-in or interrupt the callback; Tender stays on a recoverable login screen and does not create a fake signed-in session.

### W03 — Saved session, sign-out and user switching · Critical

- [ ] T03.1 — Relaunch with saved identity, including offline/expired-token conditions; the correct local ledger opens, while remote operations still require valid authorization.
- [ ] T03.2 — Give users A and B different records; sign out/switch/relaunch each. No accounts, purchases, receipts, Gmail registrations or AI connections leak between them.
- [ ] T03.3 — Sign out while normal tasks are idle; the ledger view closes and that user's reminders stop. A delayed old-user response must not populate the next user's ledger.

### W04 — Startup loading and fallback · Critical

- [ ] T04.1 — Launch with a fast, then deliberately slow bank fixture; Loading balances remains until the refresh finishes and the first Home uses the new saved data.
- [ ] T04.2 — Launch offline or with a failed bank request; loading ends, saved values remain and the app shows an appropriate freshness/error warning.
- [ ] T04.3 — Launch a cash/offline-only account; it opens without an unnecessary bank request. Empty data is an understandable empty state.

## Accounts and budgets

### W05 — Offline accounts and cash · Critical

- [ ] T05.1 — Add two differently named offline accounts and relaunch; identities and balances stay separate. Editing one leaves the other untouched.
- [ ] T05.2 — Add $100 cash, then update to $125; exactly one cash wallet remains, holding $125. Cancel an edit and confirm the saved value is unchanged.
- [ ] T05.3 — Replace zero with 50, then 75.25; numeric input replaces the old value cleanly. Invalid precision/text is rejected without a partial save.

### W06 — Plaid linking, repair and disconnect · Critical / real bank setup

- [ ] T06.1 — Sign in and link a test bank through Plaid; return to Tender and confirm separate imported accounts and saved balances without duplicate cards on retry.
- [ ] T06.2 — Cancel/fail a link, then retry; no phantom connection appears. Repair an existing login and confirm it keeps the same account/history identity.
- [ ] T06.3 — Disconnect a disposable link; remote access stops while retained recorded purchase history follows the intended disconnect behavior.
- [ ] T06.4 — Reproduce Capital One on the current build with safe diagnostics; record success or the actual error. Until resolved, keep this case Fail/Blocked rather than assuming it works.

### W07 — Bank updates, stale data and reconnect · Critical

- [ ] T07.1 — Refresh a test bank twice; balances/activity update without duplicate transactions, manual cash changes or lost notes/receipts.
- [ ] T07.2 — Lose connectivity and return online; saved values/timestamps survive failure and updates resume according to the active refresh rules.
- [ ] T07.3 — Make one of two bank connections fail; the working bank remains visible and the failed bank preserves its saved data with a useful error.

### W08 — Wallet and primary account · Normal

- [ ] T08.1 — Swipe between cards, Reveal and Hide, then open details; the correct balance/account appears and Hide does not accidentally open details.
- [ ] T08.2 — Set the primary account and relaunch; the choice persists and account-specific history/suggestions use that account.
- [ ] T08.3 — Remove a card and restore it from Archive; it leaves active balances while removed, retains its history, and returns once without duplicate data.

### W09 — Fixed-expense reserves · Critical

- [ ] T09.1 — In the isolated $500 fixture, add $200 rent; capacity becomes $300, balance stays $500, and no expense is created just by saving the reserve.
- [ ] T09.2 — Record a $200 fixed payment with the appropriate deduction; balance becomes $300, unpaid reserve becomes zero, and envelope capacity remains $300. An imported payment must not deduct again.
- [ ] T09.3 — Change months in a controlled fixture; fixed reserves restart for the new month. Archive/restore a fixed expense and confirm its payments remain intact.

### W10 — Monthly total and allocations · Critical

- [ ] T10.1 — With $300 capacity, save a $250 monthly total and envelope amounts totaling $200; both persist and $50 remains available to allocate.
- [ ] T10.2 — Try a total above capacity or envelopes above the total; the complete invalid change is rejected and all prior amounts/balances remain intact.
- [ ] T10.3 — Edit several amounts then Cancel; nothing changes. Save valid edits, leave Edit mode and relaunch; amounts persist and navigation returns normally.

### W11 — Envelope/category management · Critical

- [ ] T11.1 — Create/rename an envelope, change its icon and valid allocation; the changes appear consistently in budgets and purchase/category pickers.
- [ ] T11.2 — Remove an envelope that has purchases/recurring links, then restore it; history is retained and assignments recover without changing account balances or the monthly total unexpectedly.

## Purchases and receipts

### W12 — Record a purchase · Critical

- [ ] T12.1 — Record $20 against a $100 cash wallet; cash becomes $80 and another account is unchanged. One expense appears in the intended category.
- [ ] T12.2 — Record a purchase already included in a bank snapshot with Deduct from current balance off; spending history changes and the account balance does not.
- [ ] T12.3 — Cancel or submit an invalid amount; no purchase/deduction is saved. Verify exact cents and the selected account/date/category on a successful save.

### W13 — Correct, recategorize and archive purchases · Critical

- [ ] T13.1 — Change a current-snapshot manual purchase from $20 to $25; only the $5 difference affects its account. Merchant/date/note changes persist and receipts/source are retained.
- [ ] T13.2 — Change only its category; category totals change and account balances do not. Cancel an edit and verify the original stays saved.
- [ ] T13.3 — Archive/restore a manual purchase before and after replacing its balance snapshot; current deductions reverse/reapply once, while older-snapshot history changes never inflate or charge today's balance.

### W14 — Imported purchases and receipt matching · Critical

- [ ] T14.1 — Assign a posted USD bank purchase to an envelope or fixed expense; it appears in spending once, with no second bank deduction. Repeat the action and confirm idempotence.
- [ ] T14.2 — Match a bank purchase with its existing same-account manual receipt; preserve the receipt and show one combined purchase total. Ambiguous candidates require review.
- [ ] T14.3 — Load pending, posted, modified, removed, credit and transfer fixtures; only eligible posted purchases enter spending totals and pending-to-posted changes do not duplicate purchases.

### W15 — Bank notes and receipt attachments · Normal

- [ ] T15.1 — Add/edit a bank note and receipt without categorizing it; the note/attachment persist after refresh and no manual expense is created by annotation alone.
- [ ] T15.2 — Move a fixture from pending to posted, then reopen; notes, receipt linkage and source follow it. A missing local attachment gives a useful recovery message.

### W16 — Receipt capture and review · Normal / physical device

- [ ] T16.1 — Capture/import a real receipt; review/correct merchant, date, total and line-item quantities/prices before saving. The original image remains viewable after relaunch.
- [ ] T16.2 — Replace/remove that image; stale recognized fields do not remain associated with it. Import a PDF and confirm it previews as an attachment without assuming image OCR.
- [ ] T16.3 — Try blurry/ambiguous text and cancel the form; the app permits manual correction and creates no fabricated purchase or orphaned saved expense.

## Shopping and groceries

### W17 — Affordability check · Critical

- [ ] T17.1 — Check a priced quantity against a selected envelope; total price and post-purchase estimates reflect quantity and the implemented commitment reserves.
- [ ] T17.2 — Try insufficient funds/envelope and missing account/category cases; guidance is understandable and checking alone creates no expense, reservation or balance change.

### W18 — Add to Cart versus Record Purchase · Critical

- [ ] T18.1 — Add a name-only item, then a price-only item, without an account/category; each saves once to today's plan, with no expense or deduction.
- [ ] T18.2 — Add quantity 2 at $3; plan total is $6. Record Purchase carries quantity/total, links the cart item and creates one applicable deduction.
- [ ] T18.3 — Re-tap Add to Cart or return to the saved item; the UI avoids duplicate insertion. Removing its linked purchase correctly reopens the plan where applicable.

### W19 — Dated grocery plans · Normal

- [ ] T19.1 — Add an item on a future selected day; it appears on that day. Edit name/store/quantity/date/time, save and relaunch; the plan remains correct.
- [ ] T19.2 — Use arrows, left/right swipes and Return to Today; displayed relative/calendar dates and items agree. Unknown-price items are excluded from the estimated total and explained.

### W20 — Price observations and shelf scan · Normal / physical device

- [ ] T20.1 — Add two observed prices with optional stores, reopen the item and check history/estimate; saving a price creates no purchase or deduction.
- [ ] T20.2 — Scan a clear shelf label; review name/price/package suggestions. Try two prices or a multi-buy promotion; ambiguous pricing requires correction rather than a silent guess.
- [ ] T20.3 — Save a price photo and reopen it; the image is retained. Cancel an unsaved price draft and verify the discard/keep-editing flow.

### W21 — Typed and spoken plans · Normal / physical device

- [ ] T21.1 — Type a plan with item/store/day/time; review and change the parsed fields before saving. A time without a day uses the selected grocery day.
- [ ] T21.2 — Dictate, pause, continue, stop and resume after an error; recognized words stay reviewable and only the confirmed plan is saved.
- [ ] T21.3 — Deny microphone/speech permission or use an unsupported device; typed entry remains usable and no reminder is silently guessed from ambiguous language.

### W22 — Reminder scheduling and delivery · Normal / physical device

- [ ] T22.1 — Enable reminders and grant notifications; a future shopping reminder is scheduled one hour before, a regular renewal one day before at 9 AM, and a trial three days before at 9 AM.
- [ ] T22.2 — Edit, cancel, archive or mark a plan/bill paid; stale requests disappear or move correctly. Disabling reminders, including through cloud conflict resolution, clears scheduled notifications.
- [ ] T22.3 — Deny permission and test too-near/past times plus the nearest-60 scheduling limit; status stays honest. Observe delivery of a deliberately scheduled test reminder on the phone.

## Bills and activity

### W23 — Recurring bills and paid/cancelled state · Critical

- [ ] T23.1 — Create/edit weekly, monthly and yearly bills; forecasts/next-due dates persist, and merely saving a tracked bill creates no payment.
- [ ] T23.2 — Mark paid against the chosen account; one expense/deduction is recorded and the due date advances correctly, including month-end and leap-year fixtures.
- [ ] T23.3 — Record cancellation/resumption in Tender; cancelled entries leave future costs/reminders while history remains. Confirm the UI does not imply it cancelled with the external provider.

### W24 — Subscription suggestions · Normal

- [ ] T24.1 — Supply two similarly priced regular charges from one merchant/account; an Early hint may appear, but no subscription is created until reviewed and saved.
- [ ] T24.2 — Ignore a suggestion, reopen ignored suggestions and refresh history; the queue behaves consistently, and missing bank history is distinguished from no matches.

### W25 — Pasted subscription notices and trials · Normal

- [ ] T25.1 — Paste a renewal/trial notice; explicitly confirm date and correct amount/frequency before accepting. An unknown trial price stays unknown and is excluded from cost totals.
- [ ] T25.2 — Paste a cancellation notice and choose the existing subscription; history remains and costs/reminders stop. A later merchant-matched charge is a possible-charge warning for review.

### W26 — Optional Gmail mailboxes · Normal / provider setup

- [ ] T26.1 — Connect two approved test mailboxes and scan; consent is independent of Tender login, results are mailbox-scoped and repeat scans do not duplicate reviewed evidence.
- [ ] T26.2 — Cancel/deny OAuth, expire access and disconnect one mailbox; errors are recoverable and only the intended mailbox's access/evidence is removed while confirmed subscriptions remain.
- [ ] T26.3 — Check a real English/USD notice and an ambiguous/non-USD one; inferred data requires review. Verify the documented last-year/500-message-per-mailbox limit rather than expecting complete inbox monitoring.

### W27 — Spending reports and history · Critical

- [ ] T27.1 — Compare a known fixture against monthly/7-day totals, daily chart, calendar, category totals and unassigned spending; bank/manual matches count once and pending/credits/transfers stay out of purchase totals.
- [ ] T27.2 — Open full account history, change month/category/search/attachment filters and follow category/payment links; displayed records match the filter and account.
- [ ] T27.3 — Export a summary and compare it with the visible period/totals. Check month/day and daylight-saving boundaries using fixtures in the app's time zone.

## Settings, recovery and AI

### W28 — Profile identity and photos · Normal

- [ ] T28.1 — Open Profile from Home, go back to Settings, edit the name and relaunch; name and account-created membership date are correct.
- [ ] T28.2 — Choose/capture, crop, zoom, rotate, save, re-edit, cancel and remove a photo; saved state survives relaunch and the fixed profile frame stays within its card at supported text sizes.

### W29 — Card artwork and standard fallback · Polish / partial feature

- [ ] T29.1 — On the normal build, confirm the empty approved issuer catalog uses the standard display without a broken image or a claim that issuer designs are installed.
- [ ] T29.2 — In the artwork debug fixture, select a compatible design, relaunch/archive/restore, then remove its availability; selection persists while valid and falls back safely when unavailable.

### W30 — Archive and restoration · Critical

- [ ] T30.1 — Archive/restore each supported kind: envelope, expense, fixed expense, grocery with prices, recurring bill and whole account/card with history. Related records, attachments and AI origin remain correct.
- [ ] T30.2 — Repeat restore/archive requests and try restoring under a changed balance/funding cap; no duplicate refund, lost history or invalid silent allocation is introduced. Invalid restores explain the problem.

### W31 — Complete backups, restore and analysis exports · Critical

- [ ] T31.1 — Save a complete backup with receipt, PDF, price photo and profile photo to Files/iCloud Drive; restore in a disposable installation and compare all referenced data/attachments.
- [ ] T31.2 — Import legacy ledger-only JSON, then malformed/missing/oversized attachment backups; valid data restores with appropriate missing-file messaging, while invalid complete restore preserves the original ledger.
- [ ] T31.3 — Export ledger JSON, Expenses CSV and summaries; files open and contain the expected scope. Bank/Gmail authorization is not restored from them; reconnect is required and photos do not arrive through AI cloud sync.

### W32 — AI approval and disconnection · Critical

- [ ] T32.1 — Begin with cloud connections off; records stay local until consent. Enable and approve the intended client/account/domain/scope; cancelling or using an expired code grants no access.
- [ ] T32.2 — Test ChatGPT and Claude separately if both are wanted; each needs its own grant. Disconnect one/all and confirm revoked tools cannot continue reading/writing that ledger.
- [ ] T32.3 — In synthetic provider tests, attempt cross-user access, spoofed source and insufficient scope; authorization is denied without changing data. Record the Firebase-console-disable lifecycle limitation separately.

### W33 — Supported AI actions and boundaries · Critical

- [ ] T33.1 — Read each supported area: settings, accounts, envelopes, reserves, purchases, groceries/prices, recurring items, receipt line items, Archive and reports/shopping checks; verify redacted output against test data.
- [ ] T33.2 — In a disposable ledger, create/edit purchases, fixed expenses, allocations, envelopes, groceries/prices, recurring records and offline accounts. Sync and compare exact values on the phone. Read Settings instructions through MCP and verify the named controls on the phone.
- [ ] T33.3 — Exercise bank categorization/note updates, ordinary archive/restore, unchanged retries, duplicate-looking purchases and stale revisions; no double charge or silent stale overwrite occurs, and source badges survive edits/restoration.
- [ ] T33.4 — Request a phone screen and confirm one-time navigation only. Requests to pay money, change linked bank balances, expose credentials/numbers, reset or delete all data cannot execute through AI tools.

### W34 — Phone/cloud sync and conflicts · Critical

- [ ] T34.1 — Make independent phone and AI changes, including while the phone is closed; reopen/foreground/sync and confirm both are retained with correct source. Do not expect guaranteed iOS background delivery.
- [ ] T34.2 — Edit the same record and delete-versus-edit it concurrently; sync pauses for explicit review. Test both resolution choices and retained recovery copies using disposable data.
- [ ] T34.3 — Make offline edits, reconnect and interrupt a local save/sync; unsynced records survive. If testing a second device, confirm receipt/profile-photo bytes still require complete backup transfer.

### W35 — Permissions, usability and accessibility · Normal

- [ ] T35.1 — On first launch, verify no unrelated camera/mic/photo prompt; open each relevant feature, grant/deny/cancel access and confirm useful recovery plus manual alternatives.
- [ ] T35.2 — Visit all five tabs/forms at large accessibility text sizes with VoiceOver and Reduce Motion; labels/order, wallet controls, Save/Cancel and content remain reachable/readable.
- [ ] T35.3 — Test light/dark appearance, keyboard/decimal entry and full-field tap targets on the phone; totals/error states are legible and no controls overlap or lose the draft unexpectedly.

### W36 — Bank wipe, data deletion and reset · Critical / disposable installation only

- [ ] T36.1 — Cancel each destructive confirmation and backup picker; records remain. In a separate disposable installation, complete Save Backup, Then Delete and verify the exported backup is usable.
- [ ] T36.2 — Wipe a test bank's information; linked records/recovery data and supported cloud bank data are removed, offline data is retained, and prior AI access is blocked according to the implemented deletion path.
- [ ] T36.3 — Test remote-revocation failure; deletion does not pretend revocation succeeded or silently discard retryable state. Missing remote credentials show the documented uncertainty.
- [ ] T36.4 — Delete all Tender data and separately Reset App in a disposable installation; verify local/cloud handling, credentials/reminders and login state against the actual operation. Reset clears all local account directories and returns to Welcome; exported files and Firebase's user identity remain.

### W37 — Migration, storage recovery and samples · Critical

- [ ] T37.1 — Upgrade representative older ledger/backup fixtures and relaunch twice; accounts/history remain, migrations run once and new optional fields do not break older data.
- [ ] T37.2 — Use a corrupt/unreadable ledger and failed-save fixture; preserve the original file/recovery copy, show a useful error and avoid silently replacing it with an empty ledger.
- [ ] T37.3 — Load explicit demo data and use sample cleanup; only intended sample data is removed. A fresh personal installation never receives demo balances/purchases automatically.

### W38 — Shortcut, deep link and Back Tap · Normal / physical device

- [ ] T38.1 — Open `tender://shopping` and Tender's Shopping shortcut from closed/open states; the correct Shopping Mode opens once, and signed-out state never bypasses login.
- [ ] T38.2 — Configure Triple Back Tap in iPhone Settings and invoke it; Tender opens Shopping Mode on the actual phone. Document OS gesture setup as a prerequisite.

## Features that cannot receive a working-feature pass yet

- Apple and phone sign-in: current setup-dependent entry points are not completed authentication features.
- Native automatic iCloud sync: only manual Files backups are implemented for iCloud; AI cloud-ledger sync is a separate feature with local-only image bytes.
- Official issuer-card art: approved production catalog is empty; only standard styling and debug fixtures can be tested now.
- In-app deletion of the Firebase user identity: Reset App does not do this.
- Guaranteed closed-app bank/mail monitoring, bill payment and provider-side subscription cancellation: outside the current implementation.

## Completion criteria for this pass

All Critical cases need observed Pass results on the tested build or an explicit unresolved blocker. Normal/device cases need results before relying on those features. Record every failure as `test ID → steps → expected → actual → evidence`, then rerun the failed case and directly affected flows after a fix. A green automated suite alone does not complete this checklist.
