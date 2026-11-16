# Tender unit and performance audit

**Goal:** Execute unit tests across implemented app entities and backend operations, fill meaningful gaps, and measure repeatable performance without touching personal data or live providers.

**Scope:** Existing 132-feature inventory and 38 user workflows. Tests do not implement the explicitly pending providers/features or establish real-device/provider acceptance.

**Approach:** Expand the existing Swift/XCTest and Node test suites; add a small simulator-only service test target for iOS-only deterministic behavior. Keep benchmarks separate from normal unit runs. Use generated records, temporary files and mocked providers. Preserve the current checkout's uncommitted documentation and private configuration.

**Execution:** Core tests, backend tests and iOS service tests are independent workstreams with separate file ownership. Performance measurements run after concurrent builds/tests finish to reduce interference. No deployment or physical-phone installation.

## Tasks

- [x] Inventory core entities, service boundaries and backend modules; run coverage baselines.
- [x] Add missing core boundary/negative/relationship tests and reproduce any discovered bug before a minimal fix.
- [x] Add missing backend entity, authorization, privacy and storage tests.
- [x] Add and execute isolated simulator service unit tests without external network or personal data.
- [x] Add repeatable Release Swift and Node benchmarks with warmup, repeated samples, median/p95, record sizes and correctness assertions.
- [x] Run full final suites and capture coverage. Identify instrumented versus uninstrumented modules and genuinely untestable/pending capabilities.
- [x] Run benchmarks without competing test/build work; record host/environment and classify any slow scaling as observed performance rather than guessed iPhone timing.
- [x] Publish a results/coverage matrix with reproduction commands, pass/fail evidence, timings and open device/provider gaps.

Completed November 10. [Results](../../../Tender-Test-Results-2026-11-09.md): 551 tests passed, 57 performance cases measured. Full app-path/device/provider acceptance is not claimed.

## Review focus

- Invalid data and failed saves must leave prior records intact.
- Duplicate requests and stale revisions must never double-charge or overwrite newer data.
- Archive, attachment and account relationships must survive restore and sync.
- Authentication/privacy failures must reject access and preserve retryable state.
- Large histories must be benchmarked with correctness checks; test fixtures and setup costs must not be mistaken for operation latency.
