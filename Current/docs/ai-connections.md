# ChatGPT and Claude connections

**Expanded access:** November 2, 2026. Build 0.1.0 (10).

**Verified status:** All 73 backend tests, all 98 Swift core tests and three focused simulator screen tests pass. The expanded AI Worker is deployed (version `e7256c7f-20c7-40a6-9474-07a34500013c`). The actual connected ChatGPT account passed a read-only context check with private account fields omitted. Its tool catalog was refreshed in the browser; a new chat loads new bindings. Signed build 10 is now installed and confirmed by read-only iPhone app metadata. After the user unlocked the iPhone, build10 launched successfully. Physical-screen appearance and a live write/sync smoke test remain unverified. No real ledger write was used for verification.

AI-requested changes save immediately. There is no special Undo flow: purchases and fixed expenses use Tender’s normal edit, delete and Archive controls. A source badge identifies the AI that created an item; for an originally manual item, it identifies its latest AI edit. Editing an item does not erase its original source. Recent AI changes also list their provider in Settings.

## Connect an account

Everything starts in Settings → AI Connections. There is no separate step to turn on sharing: Allow does it, after saying that an online copy of the budget will be kept.

**On the iPhone**

1. Tap Connect beside Claude or ChatGPT, then Open. The AI's own page opens inside the app in Apple's browser view (`SFSafariViewController`), so the app can't read the page or what is typed. It doesn't share Safari's or Chrome's sign-in, so people usually sign in once.
2. Claude's form is already filled in: tap Add, then Connect. ChatGPT has no link that fills in its form, so the bar above the page copies the name and address: tap Add, then Add custom MCP server, paste both, tick the box and tap Create as a plugin.
3. Our sign-in page opens. Tap Open Groo Money, check what is shared, and tap Allow. That screen appears over the page, because closing the page would stop it from finishing.

**On a computer**

1. In the app, tap Get My Code under Connecting from a computer, choose the AI, then tap Allow and Show Code.
2. Type the 6-character code on our page that the AI opens.

ChatGPT's phone form was seen working in Chrome on an iPhone on 2026-12-22. The whole flow in the in-app browser hasn't been tried with the real services yet.

Steps inside Claude and ChatGPT (their sign-in, Add or Create, Connect, and turning the connection on in a chat) can't be removed by this app. Being listed in their directories would remove the steps that add the address. Which plans can add a connection is decided by each product.

After Allow, the row waits for the AI's own page to finish, then says Connected. The list is checked again whenever the app comes back to the front. To disconnect, tap Connected, then Disconnect.

A connection ends 30 days after it is made; the screen shows the date. Connecting again uses the same steps.

### Setup pages and codes

- `GET /connect/claude` and `GET /connect/chatgpt` are public instruction pages with no account information.
- `POST /v3/codes` with `{"provider":"claude"}` needs a signed-in phone that is already sharing. It answers with a code of letters and numbers that are hard to mix up. The code stands for that account and that AI, works once, and ends after 10 minutes or when a newer one is made. An account can make 20 an hour.
- `POST /oauth/code` is our own page sending what was typed. It must come from the browser that started the request. A page allows 10 tries, and one internet address 60 an hour.
- `GET /v3/codes/<code>` tells the phone that made the code whether it is `waiting`, `used`, or needs `approve`. The last one is for an app whose maker nobody has confirmed: the phone shows the Allow screen, and nothing connects before that.
- Anyone who gets an unused code can connect their own Claude or ChatGPT to that budget, so the code screen says never to share it.
- The phone flow uses the `tender://ai-connect` link and `/v3/authorize/<request>`, as before.
- Deploy the Worker together with the app build that has Get My Code. Builds up to 19 can still connect on the phone, but their scanner and code entry have nothing to read on the new page.

### A new phone, or after reinstalling

The AI stays connected on the server while the new phone isn't sharing yet. The screen says so and offers Share from This Phone. If the phone and the online copy can't be combined, the person picks which budget to keep, and a spare copy of each is saved first. The same choice appears inside the Allow screen.

To try all of this with made-up people, see [test-accounts.md](test-accounts.md).

Server address: `https://tender-ai-connections.tender-bank-bridge.workers.dev/mcp`

## Supported actions

| Tool | Behavior |
| --- | --- |
| tender_context | Read saved balances, accounts, fixed reserves, time zone, time and revision. Pass a `YYYY-MM` month to read that month's envelope plan. |
| tender_find_purchases | Find bank/manual purchases by merchant, account and dates; up to 100 newest matches. |
| tender_record_purchase | Record a manual USD purchase and optionally complete its grocery link in the same save. |
| tender_categorize_transaction | Assign a posted USD bank purchase to an envelope or fixed expense, matching an existing manual receipt where applicable. |
| tender_transaction_note | Replace the selected bank transaction’s note while preserving receipt references. |
| tender_fixed_expense | Add or update a fixed reserve shared by all months. |
| tender_monthly_allocations | Set the envelope total and all envelope amounts for a `YYYY-MM` month. Current-month writes use the balance after unpaid fixed expenses as the cap. |

Additional app tools:

| Tool | Behavior |
| --- | --- |
| tender_app_data | Read Settings instructions, grocery plans, recurring schedules, subscription suggestions and extracted notice details, accounts, Archive and receipt lines. |
| tender_report | Read spending totals, category allocations/comparisons, daily totals and unassigned spending for a date range. |
| tender_shopping_check | Compare a proposed cost with its envelope and available funds after fixed reserves. |
| tender_open_screen | Queue a one-time phone screen handoff, including profile/photos, accounts, backup, privacy and other app areas. |
| tender_save_envelope | Create or edit a shared envelope and set its allocation within the selected month's total. |
| tender_edit_purchase | Edit selected purchase fields or assign or clear a fixed expense. A manual amount edit adjusts a still-current deduction by the difference. |
| tender_save_receipt_line | Add or correct a confirmed receipt line on a saved purchase while preserving its recorded amount and attachments. |
| tender_save_grocery | Create or edit grocery quantities, units, stores, dates and reminders. Use null to clear a saved store. |
| tender_grocery_price | Add an observed unit price to grocery history without creating a purchase. |
| tender_grocery_purchase | Link, replace or unlink a posted bank purchase, or link an existing manual purchase. |
| tender_save_recurring | Track or edit subscriptions, bills and trials, including trials with an unknown renewal price. |
| tender_mark_recurring_paid | Record an already-made payment and advance its due date in one save. |
| tender_set_recurring_tracking | Record a provider cancellation in Tender or resume tracking. |
| tender_review_subscription_suggestion | Ignore or reopen suggestions from purchase history. |
| tender_confirm_subscription_suggestion | Save a recurring schedule from a reviewed purchase-history suggestion. |
| tender_ignore_subscription_notice | Dismiss a pending subscription notice in Tender. |
| tender_confirm_subscription_notice | Save reviewed renewal or trial details to a new or matched schedule. |
| tender_confirm_subscription_cancellation | Record a reviewed cancellation notice against a matched schedule. |
| tender_save_offline_account | Create/update a cash/offline account and manual balance. Cannot modify linked bank balances or connections. |
| tender_archive_item | Archive or restore ledger items and accounts, including saved linked-card history. |

There are 27 tools. For a Settings change, read `tender_app_data` with `{"section":"settings"}` and show the user the relevant menu path and steps. The user makes the change on their iPhone. Screen requests expire after 24 hours and are consumed once per account/device.

To edit December 2026, call `tender_context` with `{"month":"2026-12"}` and use the returned revision, time and envelope IDs with `tender_monthly_allocations`. Send the same month and preserve amounts the user did not request to change. Omitting the month selects the current month in the ledger's time zone. The total is the amount available for envelopes after fixed expenses. A future plan starts at zero and syncs to the phone like other ledger edits.

No tool transfers money, reveals bank credentials, uploads receipt images, permanently deletes records or replaces the full ledger. Balances are saved snapshots; the AI service does not independently refresh Plaid while the phone is closed. Duplicate-looking purchases require resolution, and bank categorization never deducts the balance twice. Pending purchases, credits and transfers cannot be categorized as posted spending.

## Workflow coverage

| App area | Available through MCP | Phone workflow |
| --- | --- | --- |
| Sign-in and Settings | Read saved preferences and Settings instructions. Queue screen navigation if requested. | Sign-in, password reset, profile, card design, notifications, AI approval and disconnection, backups, restore, reset, privacy controls and shortcuts. |
| Accounts | Create and edit offline accounts and cash balances. Archive and restore offline accounts and linked-card history. Read linked bank names, saved balances and purchases. | Plaid connection, repair, disconnection and live refresh. |
| Budgets | Edit monthly plans, envelope names/icons/allocations and shared fixed reserves. Archive and restore envelopes and fixed reserves. | A fixed reserve is shared across months in the app. |
| Purchases | Record or edit a purchase, assign or clear a fixed expense, categorize a bank purchase, match a receipt, edit notes or receipt lines, and archive or restore. | Capture, attach or replace receipt files. |
| Shopping and groceries | Check affordability, save plans and observations, clear a store, link or unlink a posted charge, and record a manual purchase with its grocery link. | Scan labels, dictate plans and attach price photos. |
| Recurring and subscription email | Save schedules and unknown-price trials, record a payment and advance the due date, record cancellation or resumption, and review suggestions and synced notices. | Connect or scan Gmail, paste notices into Tender for extraction, and grant notifications. |
| Activity and navigation | Find purchases and read reports by date. | Swipe dates and filters in the UI, export to Files and request a live bank refresh. |

The MCP contract suite sends each advertised write through the MCP server to a disposable ledger and checks the saved change. It also tests read-only Settings guidance and all six supported Archive record types.

## Sync and recovery

A dedicated Worker (`wrangler.ai.jsonc`) is separate from the existing bank bridge. Firebase’s verified UID defines ownership. The encrypted ledger Durable Object serializes per-account writes; revision checks reject stale requests. Idempotency IDs return the original result for unchanged retries instead of creating duplicate purchases.

The phone keeps its protected local ledger. Local changes are saved immediately and synced after a short debounce. Startup retrieves cloud changes before the forced bank refresh, and foreground sync runs on activation and every 30 seconds. Background UI delivery is not guaranteed by iOS. The server can save an authorized AI change while the phone is closed.

Three-way merging preserves independent changes. Conflicting edits, deletions or ordering changes pause sync for explicit review. Initial opt-in and conflict resolution save protected recovery copies. A concurrent phone edit made during a network request is merged again before replacing local storage. Ledger data is written before advancing the local sync base, so an interrupted save cannot silently discard unsynced edits. Receipt and profile-photo bytes stay local; their ledger metadata may be synced. Current cloud ledger limit: 8 MB.

## Bank-data boundary

AI reads use field allowlists rather than raw ledger serialization. Linked accounts expose an opaque Tender record ID, institution name and saved balance with basic freshness/type metadata. Card/account/routing numbers, masks, provider account/transaction/item IDs, bankDetails and credentials are excluded. Bank transactions use stable opaque aliases that resolve only within the authenticated user’s ledger. The bank connection vault is separate and is never exposed to these tools.

Merchant, profile, note, grocery, recurring and receipt-item text is scrubbed for known active/archived bank identifiers, credential labels and long number patterns. Receipt payment fields and file paths/bytes are not returned. This is not a claim that arbitrary unlabelled secrets typed by a user can always be recognized. The structured bank credential/identifier boundary is enforced separately from free-text redaction.

## Identity and source badges

OAuth 2.1/PKCE and resource/scopes are handled by the maintained Cloudflare Workers OAuth provider. Native approval uses a short-lived, browser-bound authorization request, a one-time completion proof and verified Firebase identity. Tender does not collect the AI product’s password. Access tokens last 15 minutes; refresh grants and ledger connection registrations expire after 30 days. Disconnecting a grant blocks it immediately in the ledger service as well as revoking the OAuth grant. Disconnect all increments the account epoch. Privacy deletion clears cloud bank data or the complete cloud ledger and disables prior AI access.

A model cannot supply its source or owner. ChatGPT/Claude attribution requires a provider-hosted Client ID Metadata Document validated by the OAuth library. A dynamically registered client’s name and redirect host are not proof of its brand; unverified clients receive a generic AI badge. Native consent displays the actual client domain and return host. Phone uploads cannot forge or replace verified source fields. Attribution follows archive/restore and pending-to-posted transaction transitions.

Badge assets are unmodified official application icons converted from the locally installed ChatGPT and Claude macOS app icon resources (`/Applications/ChatGPT.app/Contents/Resources/electron.icns` and `/Applications/Claude.app/Contents/Resources/electron.icns`). They identify the source; they do not imply endorsement. No bank card artwork is added by this feature.

## Operations

From `Current/backend`, install the locked dependencies and run `npm test`. Build the deployment package with `npx wrangler deploy --dry-run --config wrangler.ai.jsonc`. Publish only this configuration to deploy the AI service; the existing bank Worker configuration is separate. The new Worker owns its OAuth KV namespace and two SQLite Durable Object classes.

Required configuration: TENDER_AI_PUBLIC_URL, FIREBASE_PROJECT_ID, FIREBASE_API_KEY, APPLE_BUNDLE_ID, AI_LEDGER, AI_AUTH, OAUTH_KV and the secret AI_ENCRYPTION_KEY. The encryption key is 32 random bytes encoded as base64. Provision it privately once; never overwrite an existing key without an explicit data migration and recovery plan. Ledger storage uses AES-256-GCM with the owner hash as associated data. Financial payload logging and Worker observability are disabled. The service fails closed when configuration or storage is unavailable.

OAuth grants are independent delegated credentials. Native private endpoints check live Firebase account status. Disabling a Firebase user in the Firebase console is not yet wired to proactively revoke previously issued AI grants; use Tender’s Disconnect or privacy deletion to revoke them. Public release needs an account-lifecycle revocation review.

## Verification and limits

The original baseline was 52 backend and 94 Swift core tests. Expanded tests cover new tools, privacy projections, settings, offline account history and grocery/receipt restoration; final counts are in the change log. The new AI source/edit/delete UI test passes; focused monthly-allocation, profile-route and decimal-keyboard regressions also pass. Dependency audit reports zero known vulnerabilities. Evidence is under `Current/build/nov1-ai-*` (UI suite result: `nov1-ai-source-final-ui.xcresult`).

The synthetic Cloudflare runtime test exercises Firebase verification, browser-bound PKCE approval, encrypted storage, tool discovery, immediate writes, idempotency, source authenticity, two-user isolation, insufficient scope, revocation and disconnection. Domain tests cover funding caps, duplicate matching, notes, archive provenance, time-zone boundaries and bank-only privacy cleanup. Shared funding fixtures are checked by both Swift and Node. Core tests also cover conflicts, offline merges, source persistence and snapshot-aware manual expense editing.

The user already enabled and connected ChatGPT; a real read-only context call succeeded after deployment. No personal ledger writes, extra AI grant approvals, bank relinks or real deletions were performed. Broader writes are covered by synthetic runtime tests; a live signed-in iPhone write/sync test remains outstanding. Claude was outside this expansion request.

## Official references

- [OpenAI custom MCP servers](https://developers.openai.com/api/docs/guides/custom-mcp-server)
- [OpenAI MCP authentication](https://developers.openai.com/plugins/build/auth)
- [ChatGPT plugin availability](https://learn.chatgpt.com/docs/plugins)
- [Claude custom connectors](https://support.claude.com/en/articles/11175166-get-started-with-custom-connectors-using-remote-mcp)
- [Cloudflare Workers OAuth provider](https://github.com/cloudflare/workers-oauth-provider)

Client features and account restrictions can change. Verify both target AI products before describing the integration as tested with real accounts.

## Refresh an existing ChatGPT connection

In ChatGPT’s Tender plugin details, refresh the tools to pull the new schemas and descriptions, then start a new chat and select Tender. Existing OAuth grants and the encryption key are preserved; adding ordinary app actions does not require reconnecting the bank. If a client still shows seven tools, it has the earlier tool list cached. Use `tender_context` or `tender_app_data` first; do not create a fake purchase as a connection test.

## Known deferred polish

Reversed/future report intervals can return zero spending instead of an invalid-range error. Archive actions preserve original attribution and have an AI event, but do not stamp a new entity-level last-edit field until restoration. Neither issue changes balances or exposes private bank data.

## Final verification details — November 2

- Backend: 73/73 (`build/nov2-ai-backend-final.log`), including old-phone uploads retaining new settings and explicit current-client field clearing.
- Core: 98/98 in `build/nov2-ai-core-expanded.log` and again after unlock in `build/nov2-ai-core-unlock-retry.log`. The earlier locked-host rerun was 97/98; `LedgerPersistenceTests.testLegacyMigrationPreservesDataAndOnlyRunsOnce` failed with NSCocoaError513/EPERM while replacing a protected file. CUA confirmed the Mac was locked; no file-protection checks were bypassed.
- Screens: all three tests passed in `build/nov2-ai-final-ui.xcresult`: synced profile/reminders/groceries and one-time navigation; normal AI purchase editing/deletion; cloud conflict resolution clearing a real scheduled simulator notification. The notification test first reproduced a pending request remaining at1, then verified removal to0 after the fix.
- Independent review: private-ID/labelled-credential text leaks, offline card history restore, grocery snapshot aliasing and reminder refresh were reproduced and fixed with regressions. Archived receipt inspection was also repaired. Remaining minor items are listed above.
- Deployment and probes: `build/nov2-ai-deploy-final.log`, `build/nov2-ai-public-probes-final.json`. Existing OAuth storage, grants and encryption secret preserved; bank Worker unchanged. Older phone clients retain fields they cannot encode; build10 marks app-settings support explicitly.
- Device: `build/nov2-ai-device-build-final.log` and successful deep/strict codesign. After reconnection, installation succeeded (`build/nov2-ai-device-install-unlocked.json`); read-only installed metadata confirms build10 (`build/nov2-ai-device-version-unlocked.json`). After an initial screen-lock denial, the final launch succeeded (`build/nov2-ai-device-launch-final.json`).
- Workspace: existing dirty feature branch retained to preserve earlier work; no commit, merge or push. Implementation decisions and review dispositions: `build/nov2-ai-access-progress.md`.

The step pictures are drawn in `backend/assistant-pictures.mjs`. Pictures of Groo Money's own screens are in `backend/assistant-screens.mjs`. The web pages use them directly. After changing one, run `node scripts/draw-connection-pictures.mjs` to update the app's copies.
