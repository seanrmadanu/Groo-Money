# Tender: development status and user workflows

Reviewed November 9, 2026; automated audit completed November 10 · Active app: `Current/Tender.xcodeproj`

Tender is at the **personal testing and validation stage**. The main money-management flows are implemented. Broader release still needs real-device and real-account validation, plus the release gaps below. This is an assessment of the evidence, not a completion percentage.

Use the [master feature checklist](Tender-Feature-Checklist.md) for the detailed feature scope and the matching [workflow test checklist](Tender-Workflow-Test-Checklist.md) to test every workflow below. Older October status tables describe earlier revisions and should not be used as the current feature inventory.

## Where development stands

| Area | Current position | Evidence and limits |
| --- | --- | --- |
| Active source | `Current/`; version **0.1.0 (10)** | Version/build checked in the Xcode project. `Merged/` and `Archives/` are separate copies. |
| Last recorded phone delivery | Build 10 installed and launched November 2 | Recorded in the change log. No new build, installation or physical-screen inspection was performed in this review. |
| Money logic | **174/174 core tests passed today** | Expanded negative/boundary tests cover all 17 core source modules; measured line coverage is 95.82%. Includes regression fixes for duplicate/invalid writes and cloud data preservation. |
| Backend | **309/309 backend tests passed today** | Includes mocked bank/auth services, all 19 tool contracts and local Cloudflare runtime integration. Direct coverage across 12 modules is 99.20% lines; Worker entrypoints are outside that collector. |
| Phone interface | Existing simulator UI tests and prior focused pass records | The UI suite was inspected, not rerun today. Historical passes are separate from fresh verification. |
| iOS services | **68/68 native simulator unit tests passed November 10** | Includes image processing, real client behavior against loopback HTTP, local save/restore and synthetic credential/data reset. Overall app unit-run line coverage is 17.07%; UI and live-provider paths remain separate. |
| Bank service | Signed-in, per-user bank bridge implemented; deployment recorded October 25 | Successful saved linked-bank data exists. A complete new sign-in → bank link → transaction import test on the current phone build remains to be recorded. Capital One remains unresolved. |
| ChatGPT connection | Connected read access works | A real read-only context request succeeded today. The 19 tools are available. A real AI write → phone sync → edit/archive/restore round trip still needs testing. |
| Personal data | Unchanged | The automated audit used synthetic records, temporary files and a disposable simulator. It did not change the personal ledger, bank links or AI grants. |

Latest evidence: [unit/performance results and limits](Tender-Test-Results-2026-11-09.md), [core log](Current/build/test-audit-2026-11-09/evidence/core-final.log), [backend log](Current/build/test-audit-2026-11-09/evidence/backend-final.log). Generated logs are local verification artifacts. The initial 98/73-test run remains recorded in the workflow checklist as historical evidence from earlier today.

## User workflow inventory

**Built** means the implementation exists. **Setup/device check** means a provider, physical device or real-account path still needs verification. Neither label means that the matching manual tests have passed.

### Start using Tender

| ID | What the user does | Where / expected behavior | Status |
| --- | --- | --- | --- |
| W01 | Create an email account, sign in or reset a password | Welcome → Continue with email; signup name supplies the profile | Built; live auth check |
| W02 | Sign in with Google | Welcome → Continue with Google; Gmail permission is separate | Built/configured; live OAuth check |
| W03 | Reopen a saved session, sign out or switch accounts | Saved identity opens its own local ledger; another login has separate data | Built; real two-account check |
| W04 | Open the app online, offline or after a slow refresh | Loading balances waits for startup refresh; failure/offline opens saved data with a warning | Built; simulator evidence recorded |

### Accounts and budgets

| ID | What the user does | Where / expected behavior | Status |
| --- | --- | --- | --- |
| W05 | Add/edit an offline account or cash balance | Settings → Accounts & Cash Wallet; updating cash replaces its balance | Built |
| W06 | Connect banks, reconnect a login or disconnect | Accounts → Import Bank Account via Plaid; links belong to the signed-in user | Built; live bank check; Capital One unresolved |
| W07 | Receive bank balance/activity updates | Startup, foreground and active refreshes; stale/error states retain saved information | Built; live freshness check |
| W08 | Reveal/hide wallet balances, swipe cards, choose primary or remove a card | Home wallet and account details; card removal keeps restorable history | Built |
| W09 | Reserve fixed monthly expenses | Budgets → Fixed expenses; reserving money does not pay a bill | Built |
| W10 | Set the monthly budget and distribute envelope allocations | Budgets → Edit → total pencil; total is capped by balances minus unpaid fixed reserves; envelope sum can be lower than total | Built |
| W11 | Create, edit or remove categories | Budgets; removing an envelope preserves purchase history and supports restoration | Built |

### Purchases and receipts

| ID | What the user does | Where / expected behavior | Status |
| --- | --- | --- | --- |
| W12 | Record a manual purchase | Home → Record Purchase; select funding account and whether the balance already includes it | Built |
| W13 | Correct, recategorize or remove a purchase | Purchase detail; only an applicable balance deduction is adjusted/reversed | Built |
| W14 | Categorize imported bank purchases or match existing receipts | Budgets → Review monthly payments; bank/manual matches count once | Built; live reconciliation check |
| W15 | Add notes or receipts to a bank transaction | Bank transaction detail; annotation alone creates no expense | Built |
| W16 | Photograph/import a receipt and review recognized details | Purchase receipt controls; editable merchant, total, date and line items; PDF attachment support | Built; real capture/OCR check |

### Shopping and groceries

| ID | What the user does | Where / expected behavior | Status |
| --- | --- | --- | --- |
| W17 | Check whether a proposed purchase fits | Home → Check a purchase; shows category and recorded cash estimates after commitments | Built |
| W18 | Add something to the cart, then record buying it | Shopping Mode → Add to Cart saves a plan; Record Purchase separately records spending | Built |
| W19 | Plan groceries by day and edit the plan | Groceries; quantity, unit, store, date/time and optional reminder; planned total excludes unknown prices | Built |
| W20 | Save grocery prices or scan a shelf label | Grocery detail / Shopping Mode; review price/name suggestions and retain price history | Built; real shelf-photo check |
| W21 | Type or dictate a shopping plan | Grocery entry; review inferred item/store/date/time before saving | Built; microphone/device check |
| W22 | Enable, edit or disable reminders | Settings → Bank Updates & Reminders and individual plans/bills | Built; notification-delivery check |

### Bills and spending history

| ID | What the user does | Where / expected behavior | Status |
| --- | --- | --- | --- |
| W23 | Track recurring bills, mark paid or record cancellation | Activity recurring area; marking paid records an expense and advances the due date; cancellation records status in Tender | Built |
| W24 | Review possible subscriptions found in purchase history | Recurring suggestions; two matching charges can produce an Early hint; review before saving | Built; real-history check |
| W25 | Paste a trial/renewal/cancellation notice and confirm it | Subscription Emails; review extracted amount, date and matching subscription | Built; real-notice check |
| W26 | Connect Gmail mailboxes and scan subscription notices | Settings → Subscription Emails; optional, separate mailbox consent and disconnect | Built/configured; provider consent and live OAuth unverified |
| W27 | Review spending, filter purchases and export summaries | Activity; monthly/7-day totals, daily chart/calendar, categories and saved transaction history | Built; live-data comparison check |

### Settings, recovery and AI

| ID | What the user does | Where / expected behavior | Status |
| --- | --- | --- | --- |
| W28 | Change profile name/photo and adjust the photo crop | Home profile → Settings → Profile; fixed frame with crop, zoom, rotate, re-edit and remove controls | Built; physical appearance check |
| W29 | Choose account-card artwork or use standard styling | Account → Card design; unavailable designs use the standard card | Partial: framework built; no approved issuer artwork bundled |
| W30 | Restore removed records | Settings → Archive; expenses, envelopes, fixed expenses, groceries, recurring items and account history | Built |
| W31 | Save/restore a complete backup or export analysis files | Settings → Backup & Restore; Files/iCloud Drive, JSON, CSV and summaries | Built; real Files/attachment round trip pending |
| W32 | Enable cloud connections, approve an assistant or revoke access | Settings → AI Connections; ChatGPT and Claude approvals are separate | Built; ChatGPT read verified; Claude live connection unverified |
| W33 | Ask an approved assistant to read/update supported app data | 19 tools covering purchases, budgets, groceries, recurring items, reports, settings and ordinary Archive actions; source badges persist | Built; real write/sync round trip pending |
| W34 | Sync phone/AI changes and resolve a conflict | AI Connections; independent edits merge; conflicts ask which version to use | Built; real concurrent/offline-device check |
| W35 | Use permissions, larger text, VoiceOver and Reduce Motion | Contextual camera/photo/mic/notification access and accessible UI controls | Built controls; full accessibility/device audit pending |
| W36 | Wipe bank data, delete Tender data or reset the app | Settings → Privacy & Delete Data / Reset App; backup-first choice and confirmation | Built; disposable-installation verification pending |
| W37 | Upgrade existing data, recover from a storage error or clean demo data | Protected local persistence/recovery; sample cleanup only for demo data | Built; migration/recovery checks partly automated |
| W38 | Open Shopping Mode from a shortcut or Back Tap | Shopping Shortcut setup / `tender://shopping`; iPhone gesture configured by user | Built route; physical Back Tap check |

## Work still open

| Priority | Remaining work | What would close it |
| --- | --- | --- |
| First | Test the current iPhone build through a real purchase/planning day | Complete the smoke sequence and relevant manual tests; record results with build/date. |
| First | Prove AI writes reach the phone correctly | Use a disposable test ledger to create a grocery/purchase, sync, edit, archive and restore; confirm totals and source badges. |
| First | Validate real auth, banking and account separation | Two test users; successful sign-in/link/import, repair/offline recovery and no cross-account data. |
| First | Validate physical inputs and recovery | Camera/receipt/shelf OCR, microphone, notification delivery, Files backups and attached-image restore. |
| Next | Investigate Capital One with actual safe diagnostics | Reproduce with the current build, identify the cause, then verify a successful link or a clear supported limitation. |
| Next | Validate Gmail OAuth and real email interpretation | Confirm consent/test-user setup, connect, scan, review duplicates and disconnect. |
| Before broader release | Complete account lifecycle/revocation review | Existing AI grants are not proactively revoked solely by disabling a Firebase user in its console. Verify the supported disconnect/deletion paths and decide the release behavior. |
| Before broader release | Finish accessibility, privacy and failure-path acceptance | Pass the device/accessibility/recovery checklist on disposable data; keep evidence. |
| Deferred feature | Apple and phone sign-in | Provider/capability work and real implementation/validation; current buttons explain setup. |
| Deferred feature | Native automatic iCloud sync | Current Files backups are manual. AI Connections provides a separate optional cloud-ledger sync; it does not sync receipt/photo bytes. |
| Deferred feature | Official issuer-card artwork | Obtain approved assets and populate the currently empty catalog. |
| Deferred feature | Delete the online Firebase identity from inside Tender | Reset/deletion clears Tender data as described; it does not delete the Firebase user account. |
| Polish | AI report range errors and Archive edit metadata | Invalid/reversed/future report ranges can return empty data; Archive events do not add a new item-level edit timestamp. |

Automatic bill payments, external subscription cancellation, guaranteed background monitoring, general multi-currency support and full credit-card debt/income/transfer modeling are outside the implemented personal feature set. Displaying a bank transfer is different from managing transfers.

## Suggested order for the next development pass

1. Run the short smoke sequence in the [test checklist](Tender-Workflow-Test-Checklist.md).
2. Record failing cases with the workflow/test ID and fix reproduced failures.
3. Finish the real AI write/sync and real auth/bank tests.
4. Complete camera, voice, reminders, backup/restore and accessibility checks.
5. Address release/lifecycle gaps before adding more feature scope.

## Evidence used

- Current SwiftUI screens/services, core and backend code, and existing test files.
- [Change log](Tender-change-log.log), especially the November 1–2 funding, startup and AI updates and final build-10 launch record.
- [AI connection behavior and verification limits](Current/docs/ai-connections.md).
- [Budget funding rules](Current/docs/budget-funding.md).
- [Signed-in bank bridge verification](Current/docs/account-bank-verification.md).
- [Firebase authentication](Current/docs/firebase-auth.md), [Gmail subscriptions](Current/docs/gmail-subscriptions.md), [card artwork](Current/docs/card-artwork.md).
- November 9 read-only connected Tender context: authenticated app sections and saved linked/offline account data were returned. Saved balances are snapshots; this did not refresh Plaid.
