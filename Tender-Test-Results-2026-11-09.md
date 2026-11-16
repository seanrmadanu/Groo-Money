# Tender: unit and performance test results

Audit started November 9, 2026; final simulator verification completed November 10 · Current source 0.1.0 (10) · Local verification only

The expanded financial-core and backend suites pass. A new simulator unit target exercises iOS services, persistence, image processing and client contracts. All 17 financial-core source modules now have executed unit coverage. The [entity/module matrix](Current/build/test-audit-2026-11-09/entity-coverage.md) gives the measured coverage and the remaining service boundaries.

These results cover implemented code. They do not complete the [106 manual acceptance cases](Tender-Workflow-Test-Checklist.md), implement pending features, or establish real-provider/physical-device success.

## Automated results

| Suite | Passed | Failed | Evidence |
| --- | ---: | ---: | --- |
| Financial/core XCTest | 174 | 0 | [Final log](Current/build/test-audit-2026-11-09/evidence/core-final.log) |
| Backend unit and local runtime integration | 309 | 0 | [Final log](Current/build/test-audit-2026-11-09/evidence/backend-final.log) |
| iOS service XCTest | 68 | 0 | [Final log](Current/build/test-audit-2026-11-09/evidence/service-final.log); disposable iOS 26.2 simulator |
| Total automated tests | **551** | **0** | No skipped cases in the recorded final runs |

The core suite grew from 98 to 174 tests. Backend tests grew from 73 to 309, including contracts for all 19 AI tools. New tests cover financial/boolean/date boundaries, record references, duplicate actions, archive/restore, source attribution, encrypted storage corruption and rollback, token/scope rejection, pagination limits, receipt/email/plan parsing, image pixels, HTTP failures and local persistence.

The 68 simulator service tests include local reset of synthetic credentials/data, permission-free speech guard/stop behavior, image processing, loopback HTTP and persistence/recovery. Relative to the original 171 core/backend tests, this audit added 380 automated test cases.

## Coverage and limits

- **Core:** 95.82% executable lines, 91.97% functions and 90.42% regions across all 17 files. Baseline core line coverage was 90.40%. The matrix inventories 56 top-level core type declarations; many record types are exercised through their parent-ledger and backup relationships.
- **Backend:** 99.20% lines, 93.03% branches and 91.69% functions across 12 directly instrumented modules. The Worker entrypoints run in local Cloudflare runtime integration tests and are outside Node's parent-process coverage collector; the 99.20% figure excludes them.
- **iOS service run:** ProfilePhotoProcessing 100%, AppReset 90.62%, BankClient 88.50%, LedgerStore 39.63%, ShoppingSpeech 12.77%, AccountAuth 9.97%, GmailSubscriptions 9.05%, AIConnectionsClient 8.00% executable lines. Speech coverage is guard/stop behavior rather than actual dictation. The [full per-service matrix](Current/build/test-audit-2026-11-09/entity-coverage.md) and [coverage JSON](Current/build/test-audit-2026-11-09/evidence/service-coverage.json) show the precise boundaries.
- **Overall app coverage from the service-unit run is 17.07%**, including largely untouched UI views. This is not an exhaustive app test or 100% entity-path coverage. The higher core/backend percentages must not be applied to the whole app.
- UI tests and physical-device acceptance are separate. Real Firebase/Google/Gmail/Plaid/AI sessions, microphone/camera hardware, notification delivery and real concurrent-device sync still require their appropriate acceptance checks.
- Unit coverage does not prove every calendar/locale/input combination. Extreme maximum attachment/record ceilings, multilingual/fuzz inputs and authenticated service orchestration are not exhaustively covered.

## Bugs reproduced and fixed

Each production fix followed a failing regression. Evidence preserves the original failures and successful final suites.

1. **Duplicate expense IDs could deduct twice.** Recording rejects a duplicate expense or already-linked bank transaction before changing the ledger.
2. **Invalid new purchase details could leave a deduction/invalid record in memory.** Recording now validates a copied next state and commits only on success, including unsafe attachments and invalid receipt quantities.
3. **Rejected bank annotations could remain in memory.** Notes/attachments now validate before replacing the current ledger.
4. **Matching a bank purchase to an unknown category could corrupt a manual receipt reference.** Category existence is checked before mutation.
5. **Identical cloud snapshots bypassed validation.** Inputs are validated before the equality fast path.
6. **First cloud connection could overlook local archived/email/settings data.** Existing records/preferences and customized envelopes now require explicit conflict review rather than being overwritten.
7. **A local reorder could drop a new cloud record.** Merge order includes additions from both sides and uses a set to avoid repeated membership scans.
8. **Malformed optional boolean fields could pass server validation but fail native decoding.** Account, purchase, grocery and recurring flags are checked against their Swift types.
9. **Impossible provider dates could reach the native ledger.** Bank normalization now checks a real Gregorian date in the supported year range, including leap-day behavior.
10. **Report duplicate matching performed quadratic scans and rebuilt date formatters per comparison.** Matching is indexed by account, amount, local day and normalized merchant, preserving ambiguous-match behavior.

Red evidence: [core integrity](Current/build/test-audit-2026-11-09/evidence/core-integrity-before.log), [core boundaries](Current/build/test-audit-2026-11-09/evidence/core-boundaries-before.log), [backend validation](Current/build/test-audit-2026-11-09/evidence/backend-validation-before.log), [report complexity](Current/build/test-audit-2026-11-09/evidence/report-complexity-before.log). A read-only independent review found no additional production correctness issue; its benchmark fixture-size reporting correction was applied.

## Performance measurements

**57 benchmark cases completed with correctness assertions:** 30 Release Swift cases and 27 Node cases. Histories contain 100, 1,000 and 10,000 matched purchases represented by equally sized manual and bank arrays. Attachment backup cases use 1, 10 and 40 MB; the 40 MB case uses four files within per-file limits.

Environment: Apple M4 host, 10 processors, 16 GiB RAM; optimized Swift compilation and Node v22.21.1. Each final case has one warmup and seven timed samples. Fixture construction and correctness verification are outside the timed section unless serialization/copying is the operation being measured. Node requests/storage/providers are local mocks. No WAN, production Cloudflare, bank delay or iPhone UI latency is included.

| Operation | Workload | Median | Sample p95 |
| --- | --- | ---: | ---: |
| Load and validate saved ledger | 10,000 matched purchases | 65.2 ms | 65.3 ms |
| Native spending summary | 10,000 matched purchases | 111.3 ms | 112.8 ms |
| Record one manual purchase | Existing 10,000-purchase history | 9.5 ms | 9.6 ms |
| Apply bank activity | 10,000 imported rows | 9.2 ms | 9.3 ms |
| Merge independent phone/cloud record edits | 10,000-purchase history | 448.4 ms | 453.3 ms |
| Ledger backup encode/decode/validate | 10,000-purchase history | 129.8 ms | 134.0 ms |
| Backup attachment encode/decode/validate | 40 MB / four files | 143.9 ms | 147.4 ms |
| Backend monthly spending report | 10,000 matched purchases | 594.3 ms | 605.1 ms |
| Backend redacted purchase search/page | 10,000-purchase history | 348.2 ms | 355.3 ms |
| Backend phone-ledger upload processing | 10,000-purchase history | 65.7 ms | 66.1 ms |
| Encrypted vault save / load | 10,000 bank rows | 10.5 / 4.8 ms | 10.8 / 4.9 ms |
| Mock provider pagination/normalization | 10,000 bank rows | 6.9 ms | 7.0 ms |

With only seven samples, nearest-rank p95 is the slowest sample, not a statistically robust production tail-latency estimate. No user-agreed latency gate exists; these measurements establish a baseline rather than a universal performance pass/fail.

The same 100-purchase backend report fixture improved from **452.6 ms to 6.7 ms median** in the five-sample before/after check. A separate regression demonstrated 5,000 formatter constructions for 50 records before the fix; it now enforces bounded formatter creation and linear date-formatting work. [Before](Current/build/test-audit-2026-11-09/evidence/backend-small-before.jsonl) / [after](Current/build/test-audit-2026-11-09/evidence/backend-small-after.jsonl).

Peak process RSS for the complete run was approximately **645 MiB Swift** and **549 MiB Node**. This includes the whole sequence and allocator retention, including large backups; it is not per-operation peak memory. Physical-iPhone memory and responsiveness still need measurement before claiming those workloads are comfortable on a phone. Large-history report/search and full-record cloud merges remain the slower measured operations.

Full [performance table](Current/build/test-audit-2026-11-09/performance/performance-results.md), [Swift samples](Current/build/test-audit-2026-11-09/performance/swift-results.jsonl) and [backend samples](Current/build/test-audit-2026-11-09/performance/backend-results.jsonl) include operation-specific fixture sizes. Generated raw artifacts are local build output.

## Repeat the checks

From `Current/`, run the core suite:

```sh
CLANG_MODULE_CACHE_PATH=/private/tmp/tender-core-cache \
SWIFTPM_MODULECACHE_OVERRIDE=/private/tmp/tender-core-cache \
swift test --enable-code-coverage --scratch-path /private/tmp/tender-core-audit --disable-sandbox
```

From `Current/backend/`, run tests with coverage (the runtime tests need local-listener access):

```sh
node --test --experimental-test-coverage \
  --test-coverage-include='*.mjs' \
  --test-coverage-exclude='*.test.mjs' \
  --test-coverage-exclude='test-auth-helper.mjs'
```

From `Current/`, run the performance harness while other builds/tests are idle:

```sh
bash scripts/run-performance-tests.sh
```

It writes `build/performance-latest/`. Optional `TENDER_PERF_OUTPUT`, `TENDER_BENCHMARK_SAMPLES` (minimum five) and `TENDER_BENCHMARK_SIZES` configure location and workload. Backend sizes must remain within the current 10,000-row per-item import cap. This command uses synthetic records/temp files and makes no external requests.

The shared Xcode scheme contains `TenderServiceTests`. Select only that target for simulator service unit tests; its test action uses `--ui-testing` storage/network isolation. Reset-specific cases require both the uniquely named disposable audit simulator and its exact UUID and skip elsewhere. Keep real-device/manual acceptance separate.

The final service command, run from the project root, used:

```sh
xcodebuild -project Current/Tender.xcodeproj -scheme Tender -configuration Debug \
  -destination 'platform=iOS Simulator,id=F272BAA6-C304-4ACF-8887-EB4AFEB72087' \
  -derivedDataPath /private/tmp/tender-service-final-20261110 \
  -clonedSourcePackagesDirPath Current/build/DerivedData/SourcePackages \
  -disableAutomaticPackageResolution -only-testing:TenderServiceTests \
  -parallel-testing-enabled NO -enableCodeCoverage YES \
  CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- test
```

Local ad-hoc simulator signing is required for the synthetic Keychain/reset case. Building the test bundle under Documents caused a Finder-metadata signing failure; rebuilding in the temporary directory succeeded. The [final retained result bundle](Current/build/test-audit-2026-11-09/service-final-verified-2026-11-10.xcresult) and log show 68 passing tests, including reset, with no skips. The earlier signing failure is an environment/build-artifact issue, not a failing app assertion.

## Delivery state

All fixes and tests are local source changes. No bank/AI service deployment, personal-ledger mutation, physical-phone installation, git commit or push was performed. A new verified app installation and appropriate backend deployment are required before these fixes affect the user's live app/services.
