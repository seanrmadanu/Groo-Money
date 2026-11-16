# Tender voice control implementation plan

Voice Mode and Siri use the same command parser and the current signed-in LedgerStore. Voice Mode presents one editable transcript. Direct edits show the resolved item and proposed change before saving. Purchases, subscriptions, and device-specific tasks open their existing forms. Siri uses App Intents. It can confirm and save supported changes when the signed-in ledger is already available, or hand the transcript to Tender in memory for review.

- [x] Add command parsing and ledger tests for unambiguous edits, stale records, and existing budget rules.
- [x] Add Voice Mode to Home and Quick Actions. Register Siri commands and preserve existing shortcuts.
- [x] Improve grocery item dictation with local vocabulary, recognition alternatives, and explicit replacement of the item name. Keep shopping-plan interpretation available.
- [x] Run core/backend tests, simulator flows, and Release benchmarks for parsing, target resolution, and item-name processing.
