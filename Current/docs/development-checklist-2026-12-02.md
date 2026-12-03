# Tender development checklist · December 2, 2026

Tested the working copy of Current at 5c4637a, including its existing uncommitted changes. The iOS run used the dedicated Tender Service Tests simulator with iOS 26.2. All figures below use synthetic data.

## Verified in this run

- [x] Swift core · 232 tests passed. Coverage includes account-scoped purchases, monthly allocations, receipt and grocery workflows, archive validation, atomic bank refresh and Nova query handling. [Log](../build/audit-2026-12-02/tender-dec-core.log)
- [x] Backend · 392 tests passed. Coverage includes bank provider budgets, authentication fixtures, assistant operations and local Worker integration. [Log](../build/audit-2026-12-02/tender-dec-backend.log)
- [x] Simulator build and native services · 80 tests passed. Coverage includes local persistence, account requests, image processing, Nova audio fixtures and local reset on the dedicated simulator.
- [x] Trace tooling · both Python tests passed. [Log](../build/audit-2026-12-02/tender-dec-trace.log)
- [x] Performance · 66 benchmark cases completed their correctness checks. At 10,000 records, median saved-ledger load was 146 ms, Swift monthly summary 283 ms, cloud merge 572 ms, backend monthly report 794 ms and backend purchase page 652 ms. Build and simulator activity overlapped this run. Use these host measurements to prioritize profiling. [All timings and fixture sizes](../build/audit-2026-12-02/performance-results.md)

## Simulator UI coverage

The interrupted run recorded six failures before the last progress check. Observed passes included monthly allocations across relaunch, next-month isolation, cash versus checking, archive/restore, fixture Plaid import and offline relaunch, and Nova partial dictation and cancellation. The final simulator log and result bundle were in temporary storage and were unavailable on December 3. The total pass/fail count for the 59-test UI suite is unknown.

- [ ] Repeat the full UI suite with the result bundle and log written directly into the project’s build/audit directory. Reconcile all failures with the six investigations below.

## Acceptance work before sharing a build

- [ ] **Verify account isolation and deletion in staging.** With two disposable accounts, sign in, switch, revoke access and attempt a stale read/write. Exercise online deletion through identity, ledger, bank and assistant services. Record which data and sessions survive and implement any missing cleanup.
- [ ] **Verify bank onboarding.** With an authorized test institution, complete sign-in → link → import → offline relaunch → reconnect. Confirm repeated refresh preserves balances and avoids duplicate purchases. Reproduce Capital One separately and capture the redacted provider diagnostic.
- [ ] **Verify an assistant write end to end.** Grant access for a disposable ledger, review and save one change, sync to the phone, edit it, then revoke access and confirm subsequent requests are denied.
- [ ] **Run a physical iPhone acceptance pass.** Record build and device. Check Nova first-use permissions, Siri wake, interrupted dictation and audio routing. Scan a receipt and shelf label, receive a scheduled reminder and restore a Files backup with an attachment.
- [ ] **Check accessibility on the primary workflows.** Complete a purchase, edit a budget and review a Nova change with VoiceOver and maximum Dynamic Type. Check focus order, clipped totals/buttons and Reduce Motion.

## Performance and product development

- [ ] **Profile reports and sync first.** Repeat the 10k fixture on an idle host and profile report generation, purchase-page filtering and ledger merge. On iPhone, measure home-to-interactive time and main-thread stalls during save and sync. Re-run identical fixtures after any change and check monetary totals, merge results and redaction.
- [ ] **Measure multiuser capacity before rollout.** Exercise staggered and simultaneous startups in staging. Record errors, latency, sync bytes and provider calls. Use these results to size request coalescing and global provider limits.
- [ ] **Implement the selected Daily clarity Home design.** Verify the monthly summary, primary recording action, pending review and balance freshness against a populated and empty ledger.
- [ ] **Resolve provider-dependent features.** Verify Gmail consent/import and Apple/phone sign-in against configured test providers. Decide whether automatic iCloud attachment sync is needed beyond Files backup and optional cloud ledger sync.

The [feature inventory](../../Tender-Feature-Checklist.md) and [workflow scenarios](../../Tender-Workflow-Test-Checklist.md) contain the longer product scope. Their earlier test counts apply to their respective builds.

### First backend profiling target

In `backend/assistant-ledger.mjs`, `readAppSection` calls `findPurchases` solely to validate the date range. That call walks the ledger, converts bank dates, redacts purchase details and sorts a page whose contents the report discards. The report then walks the ledger again. Extract shared date-boundary validation and benchmark both paths. Preserve local-midnight and daylight-saving handling, the purchase page's 100-row limit and full-period report totals.

A second run with Node's sampling CPU profiler recorded 6,975 samples across the backend benchmarks. The call stack included `findPurchases` in 4,915 samples and `bankDate` in 4,389. These inclusive counts overlap. After removing the discarded purchase-page calculation, measure the cost of creating a time-zone formatter for each bank date.

## UI failures to work through

- [ ] **Budget selection.** The test enters Edit, taps the first category and finds Delete disabled. Monthly allocation editing and persistence passed. Check whether the bottom action bar intercepts the row tap, then assert the selected row and selected count before Delete. Exercise archive and restore from a populated budget.
- [ ] **Cloud retry.** The injected-timeout test fails while looking for a transient Home warning. Verify the fixture received a second upload and the remote revision contains the saved account. Keep a separate assertion for the warning while the failed upload is held.
- [ ] **Reminder conflict.** The test reaches conflict resolution but cannot verify its initial count of one pending reminder. Inspect notification authorization and pending identifiers before and after resolving the conflict. The removal assertion is downstream of the failure.
- [ ] **Cart price.** The test requests “Price per unit (USD, optional)”, while the Shopping Item form exposes “Price (optional)”. Update the locator, then finish the test through relaunch, price history and the absence of an expense.
- [ ] **Typed grocery plans.** The future-cart test expects a sentence-entry field in Add item. The current form offers item name, dictation, store and date. Decide whether sentence entry belongs here or in Nova, then cover the supported route through save, future date selection and edit.
- [ ] **Installed version.** Settings UI test expects 0.1.0 (10) while the Xcode project builds 0.1.0 (11). Replace the hard-coded expectation with the built app's metadata and update the screenshot name, which still says build 7.
