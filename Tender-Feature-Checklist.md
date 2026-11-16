# Tender: master feature checklist

Reviewed November 9, 2026 · Current source: 0.1.0 (10)

This is the consolidated feature scope from the requested changes and current app. It includes unfinished requested capabilities. Use it alongside the [38 user workflows](Tender-Development-Status.md) and [106 manual test cases](Tender-Workflow-Test-Checklist.md).

The [expanded unit/performance audit](Tender-Test-Results-2026-11-09.md) records automated coverage, reproduced/fixed defects and local benchmark results. Manual/provider acceptance states below remain separate.

**Built** = implementation exists; acceptance testing still applies. **Verify** = implementation exists, with a material real-device/provider check still open. **Partial** = only part of the requested feature is available or its known problem remains unresolved. **Pending** = not implemented as a working capability. These are feature states, not claims that every acceptance test passed. Workflow IDs map each row to the detailed test checklist.

## 1. Account access

| ID | Feature | State | Tests |
| --- | --- | --- | --- |
| F001 | Email account creation with the person's full name | Verify | W01 |
| F002 | Email/password sign-in and password reset | Verify | W01 |
| F003 | Google sign-in, separate from optional Gmail permission | Verify | W02 |
| F004 | Apple sign-in | Pending | W01–W02; add successful provider acceptance when implemented |
| F005 | Phone-number sign-in | Pending | W01–W02; add successful provider acceptance when implemented |
| F006 | Remembered login and access to the saved local ledger while offline | Built | W03–W04 |
| F007 | Sign out, switch users and keep each user's data separate | Verify | W03 |

## 2. Bank connections, accounts and wallet

| ID | Feature | State | Tests |
| --- | --- | --- | --- |
| F008 | Signed-in Plaid onboarding without ordinary users entering developer credentials | Verify | W06 |
| F009 | Link supported bank accounts and retain multiple separate banks/accounts | Verify | W06–W07 |
| F010 | Import bank balances and transaction activity | Verify | W06–W07 |
| F011 | Automatic startup/foreground/active-session bank updates | Verify | W04, W07 |
| F012 | Wait for startup balance refresh; recover to saved data on failure/offline | Built | W04 |
| F013 | Freshness timestamps, saved-balance warnings and bank-specific errors | Verify | W07 |
| F014 | Repair/reconnect an existing bank login without duplicate accounts | Verify | W06 |
| F015 | Disconnect a bank while preserving the intended recorded history | Verify | W06 |
| F016 | Reliable Capital One connection | Partial — diagnostics exist; original failure unresolved | W06 |
| F017 | Add/edit offline accounts and manually maintain their balances | Built | W05 |
| F018 | Add/update a cash wallet without creating duplicate cash | Built | W05 |
| F019 | Swipeable wallet cards, separate balances, reveal/hide and account details | Built | W08 |
| F020 | Select/persist the primary account and show its related history | Built | W08 |
| F021 | Remove/restore a wallet card with its related saved history | Built | W08, W30 |

## 3. Budgets and fixed expenses

| ID | Feature | State | Tests |
| --- | --- | --- | --- |
| F022 | Set an independent overall monthly budget | Built | W10 |
| F023 | Distribute that total among envelopes and leave some unallocated | Built | W10 |
| F024 | Create/edit envelope names, icons and allocations | Built | W11 |
| F025 | Show monthly/category spending, remaining amounts and budget meters | Built | W10–W11, W27 |
| F026 | Reserve fixed expenses before calculating available budget capacity | Built | W09 |
| F027 | Reject an unfunded total or envelope allocations above the permitted total | Built | W09–W10 |
| F028 | Save/Cancel a complete allocation edit together | Built | W10 |
| F029 | Link fixed payments, release the paid reserve and avoid a second charge | Built | W09, W14 |
| F030 | Reset monthly planning/reserve calculations by calendar month | Built | W09–W10 |
| F031 | Review monthly payments and apply optional category suggestions | Built | W14 |
| F032 | Remove/restore categories or fixed reserves while retaining purchase history | Built | W09, W11, W30 |

## 4. Purchases and bank activity

| ID | Feature | State | Tests |
| --- | --- | --- | --- |
| F033 | Record purchases with merchant, amount, date, category, note and payment account | Built | W12 |
| F034 | Cash purchases deduct only from the chosen cash wallet | Built | W12 |
| F035 | History-only entry for a purchase already included in the saved balance | Built | W12 |
| F036 | Correct a manual purchase and adjust only its applicable balance difference | Built | W13 |
| F037 | Recategorize an existing purchase without charging it again | Built | W13–W14 |
| F038 | Display bank activity on Home and open saved full/account history | Verify | W07, W27 |
| F039 | Handle pending-to-posted, changed and removed imported transactions | Verify | W14 |
| F040 | Count posted purchases while excluding pending entries, credits and transfers from purchase totals | Built | W14, W27 |
| F041 | Match manual receipts with imported purchases and review ambiguous duplicates | Verify | W14 |
| F042 | Add/edit bank transaction notes or receipt attachments without creating an expense | Built | W15 |
| F043 | Filter purchase records by month, category, merchant/note and attachment presence | Built | W27 |
| F044 | Archive/restore purchases with balance-snapshot-aware deductions | Built | W13, W30 |

## 5. Receipts and documents

| ID | Feature | State | Tests |
| --- | --- | --- | --- |
| F045 | Capture receipt photos with the camera | Verify | W16, W35 |
| F046 | Import selected receipt images from Photos or Files | Verify | W16 |
| F047 | Recognize merchant, total, date and payment details on device | Verify | W16 |
| F048 | Review/correct structured receipt line items, quantities and prices | Built | W16 |
| F049 | Retain/reopen the original receipt image and preview attached PDFs | Verify | W15–W16 |
| F050 | Clear stale recognized details when the receipt image is replaced/removed | Built | W16 |

## 6. Shopping Mode

| ID | Feature | State | Tests |
| --- | --- | --- | --- |
| F051 | Check a proposed cost against the chosen envelope and recorded funds | Built | W17 |
| F052 | Include quantity and upcoming tracked recurring commitments in shopping estimates | Built | W17 |
| F053 | Scan a shelf label from Shopping Mode and review suggestions | Verify | W20 |
| F054 | Add a name-only or price-only cart item without extra required account/category forms | Built | W18 |
| F055 | Keep Add to Cart as planning, with no spending record or deduction | Built | W18 |
| F056 | Record buying a cart item separately, carrying quantity/total and linking one purchase | Built | W18 |

## 7. Groceries, prices and shopping plans

| ID | Feature | State | Tests |
| --- | --- | --- | --- |
| F057 | Organize past, today and future grocery records by date | Built | W19 |
| F058 | Navigate days with arrows/swipes and return to today | Built | W19 |
| F059 | Save/edit item name, quantity, unit, optional store and planned date/time | Built | W19 |
| F060 | Distinguish planned/purchased state and retain linked purchase information | Built | W18–W19 |
| F061 | Show a planned total based on known prices, explaining unknown-price exclusions | Built | W19–W20 |
| F062 | Save observed prices with optional stores and retain price/photo history | Built | W20 |
| F063 | Suggest shelf-label product, price and package details without silently guessing ambiguous offers | Verify | W20 |
| F064 | Parse typed plans into reviewable item/store/day/time fields | Built | W21 |
| F065 | Dictate plans on supported devices, retain speech across pauses and allow correction | Verify | W21 |
| F066 | Archive/restore grocery items with their retained price history | Built | W30 |

## 8. Reminders

| ID | Feature | State | Tests |
| --- | --- | --- | --- |
| F067 | Global reminder preference and notification permission request | Verify | W22 |
| F068 | Optional shopping reminder one hour before the confirmed time | Verify | W22 |
| F069 | Recurring reminder the previous day at 9 AM | Verify | W22 |
| F070 | Trial reminder three days before at 9 AM | Verify | W22, W25 |
| F071 | Update/remove stale reminders after edits, payment, cancellation, archive, sign-out or preference changes | Verify | W03, W22, W34 |
| F072 | Explain denied permission/too-late times and schedule the nearest 60 future requests | Verify | W22 |

## 9. Recurring bills and subscriptions

| ID | Feature | State | Tests |
| --- | --- | --- | --- |
| F073 | Manually track weekly, monthly and yearly bills/subscriptions | Built | W23 |
| F074 | Show next due date, monthly equivalent and estimated upcoming commitments | Built | W23 |
| F075 | Mark Paid records the chosen account's purchase and advances the due date | Built | W23 |
| F076 | Preserve renewal-day behavior across shorter months/leap years | Built | W23 |
| F077 | Record cancellation/resumption while keeping purchase history | Built | W23 |
| F078 | Suggest repeats from available bank/manual purchase history, including a two-charge Early hint | Verify | W24 |
| F079 | Review/confirm, ignore and revisit possible recurring suggestions | Built | W24 |
| F080 | Flag possible later charges after a tracked cancellation for review | Verify | W25 |

## 10. Subscription emails and trials

| ID | Feature | State | Tests |
| --- | --- | --- | --- |
| F081 | Optional Gmail connection, separately for multiple mailboxes | Verify | W26 |
| F082 | Manual/foreground checks with documented mailbox scan limits | Verify | W26 |
| F083 | Recognize possible renewal, trial and cancellation notices | Verify | W25–W26 |
| F084 | Review/correct extracted amount/frequency; explicitly confirm dates and matching subscription | Built | W25 |
| F085 | Track a trial with unknown price without inventing a cost | Built | W25 |
| F086 | Paste a notice for review without connecting Gmail | Built | W25 |
| F087 | Deduplicate reviewed evidence and disconnect individual mailbox access | Verify | W26 |

## 11. Activity and reports

| ID | Feature | State | Tests |
| --- | --- | --- | --- |
| F088 | Monthly and last-seven-days spending summaries | Built | W27 |
| F089 | Daily spending chart and tappable calendar heatmap | Built | W27 |
| F090 | Category totals/drilldowns and unassigned-purchase review | Built | W14, W27 |
| F091 | Browse prior months and saved transaction history | Built | W27 |
| F092 | Deterministic spending observations and exportable text summaries | Built | W27 |

## 12. Profile, design and usability

| ID | Feature | State | Tests |
| --- | --- | --- | --- |
| F093 | Editable profile name and membership date from account creation | Verify | W28 |
| F094 | Choose/capture/import a profile photo | Verify | W28, W35 |
| F095 | Crop, reposition, zoom, rotate, reset crop, re-edit or remove the photo | Built | W28 |
| F096 | Fixed profile frame; consistent ivory/green engraved styling and dedicated cash-note artwork | Built | W08, W28, W35 |
| F097 | Card-artwork selection framework with safe standard-card fallback | Built | W29 |
| F098 | Approved official issuer-card artwork in the normal app | Pending — catalog is empty | W29 |
| F099 | Home/Budgets/Groceries/Activity/Settings navigation with Settings subpages and reachable Add actions | Built | W35 |
| F100 | Whole-field tapping and decimal entry that replaces zero/existing amounts correctly | Built | W05, W35 |
| F101 | Light/dark appearance, large-text layouts, VoiceOver controls and Reduce Motion support | Verify — full accessibility acceptance remains open | W35 |

## 13. Storage, Archive, backups and exports

| ID | Feature | State | Tests |
| --- | --- | --- | --- |
| F102 | Protected per-user local records, offline access and compatible data migration | Built | W03–W04, W37 |
| F103 | Archive/restore envelopes, purchases, fixed expenses, groceries, recurring items and account history | Built | W30 |
| F104 | Complete backup including referenced receipts/PDFs, price photos and profile photos | Verify | W31 |
| F105 | Save backups to Files, including a user-selected iCloud Drive location | Verify | W31 |
| F106 | Validate/restore complete or legacy backups while retaining recovery data | Verify | W31, W37 |
| F107 | Require fresh bank/mail authorization where appropriate after restore | Verify | W06, W26, W31 |
| F108 | Export ledger JSON, expense CSV and weekly/monthly text summaries | Built | W27, W31 |
| F109 | Preserve unreadable data and recovery copies rather than silently replacing records | Built | W37 |
| F110 | Explicit sample-data review/cleanup; fresh personal ledgers start without invented records | Built | W37 |
| F111 | Native automatic iCloud synchronization | Pending — manual Files backups and separate AI cloud-ledger sync exist | No successful native-sync case until implemented |

## 14. AI connections and optional cloud sync

| ID | Feature | State | Tests |
| --- | --- | --- | --- |
| F112 | Opt in to private cloud-ledger sharing and approve each assistant connection | Verify | W32 |
| F113 | Separate ChatGPT/Claude authorization and visible connected-access management | Verify — ChatGPT read confirmed; Claude live connection unverified | W32 |
| F114 | AI reads of supported settings, accounts, budgets, purchases, groceries/prices, bills, Archive and receipt line items | Built — connected context read verified; broader reads covered by tests | W33 |
| F115 | AI purchase creation/editing, bank categorization and transaction-note edits | Verify | W33 |
| F116 | AI changes to fixed reserves, funded budgets/envelopes and offline accounts, plus read-only Settings instructions | Verify | W33 |
| F117 | AI grocery/observed-price/recurring-record changes and ordinary archive/restore | Verify | W33 |
| F118 | AI reports and affordability checks | Built | W33 |
| F119 | Persistent source badges and recent AI-change records | Verify | W33 |
| F120 | One-time phone-screen handoffs for actions completed by the user | Verify | W33, W38 |
| F121 | Save authorized changes immediately; handle duplicate retries and stale edits | Built | W33 |
| F122 | Sync independent phone/cloud changes and review conflicting edits with recovery copies | Verify | W34 |
| F123 | Disconnect one/all AI grants and stop their future access | Verify | W32 |
| F124 | Keep bank numbers/credentials and payment/reset/delete-all controls outside AI access | Built boundary; continued acceptance/security checks apply | W32–W33 |
| F125 | Proactively revoke existing AI grants when a Firebase user is disabled externally | Pending — supported in-app Disconnect/privacy paths exist | W32; add external-lifecycle case when implemented |

## 15. Privacy, permissions and shortcuts

| ID | Feature | State | Tests |
| --- | --- | --- | --- |
| F126 | Wipe bank information with the intended remote revocation and retained offline-data behavior | Verify | W36 |
| F127 | Delete Tender data with confirmation and optional backup-first flow | Verify | W36 |
| F128 | Reset App, clear all local Tender-account data and return to login | Verify | W36 |
| F129 | Delete the online Firebase user identity from inside Tender | Pending — reset/data deletion does not delete that identity | W36; add identity-deletion case when implemented |
| F130 | Request camera/microphone/notification access when relevant; selected-photo/file access and denial recovery | Verify | W16, W21–W22, W35 |
| F131 | Open Shopping Mode from an App Shortcut or `tender://shopping` | Built | W38 |
| F132 | User-configured iPhone Triple Back Tap opens Shopping Mode | Verify | W38 |

## What remains to finish

1. Execute the existing [manual acceptance checklist](Tender-Workflow-Test-Checklist.md), starting with its smoke sequence and Critical cases.
2. Close the real sign-in/bank/two-user isolation checks, Capital One issue and real AI write/sync round trip.
3. Complete physical camera/shelf/receipt recognition, speech, notification delivery, Files backup/restore and accessibility checks.
4. Complete setup/implementation for Apple sign-in, phone sign-in, native iCloud sync, issuer artwork and online identity deletion when taking those requested features forward.
5. Resolve the external account-disable/AI-grant lifecycle gap before broader release.
6. Track the smaller existing AI report-range validation and Archive edit-timestamp polish items from the development-status document.

## Scope boundaries

This inventory does not add automatic bill payment, external subscription cancellation, money transfers, guaranteed background/live monitoring, multi-currency accounting, full income tracking or credit-card debt management to the agreed feature set. Recurring and fixed-expense entries track/plan commitments; they do not move money. The current bank import is limited to supported depository accounts and eligible USD balances. Receipt/photo files remain on the device unless included in an explicit complete backup; AI cloud-ledger sync does not transfer their bytes.

## Corrections to earlier notes

The profile-frame resize slider was removed in favor of a fixed frame. Photo crop/zoom/rotation remain. Older October notes saying sign-in, per-user bank authorization or transaction import are entirely absent are historical; current implementation and verification states are captured here.
