import Foundation
import Darwin

// Compile with the production Core sources using -O. No personal files or network.
struct BenchmarkFailure: Error { let message: String }
func check(_ condition: @autoclosure () -> Bool, _ message: String) throws {
    if !condition() { throw BenchmarkFailure(message: message) }
}
func uuid(_ value: Int) -> UUID {
    UUID(uuidString: String(format: "00000000-0000-4000-8000-%012llX", Int64(value)))!
}
let benchmarkDate = ISO8601DateFormatter().date(from: "2026-11-01T12:00:00Z")!
let sampleCount = max(5, Int(ProcessInfo.processInfo.environment["TENDER_BENCHMARK_SAMPLES"] ?? "7") ?? 7)
let sizes = ProcessInfo.processInfo.environment["TENDER_BENCHMARK_SIZES"]?.split(separator: ",").compactMap { Int($0) } ?? [100, 1_000, 10_000]
func emit(_ value: [String: Any]) throws {
    let bytes = try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
    print(String(decoding: bytes, as: UTF8.self))
    fflush(stdout)
}
func measure<T>(_ operation: String, records: Int, bytes: Int, work: () throws -> T, verify: (T) throws -> Void) throws {
    try verify(work()) // Warmup and correctness are outside reported samples.
    var durations: [Double] = []
    for _ in 0..<sampleCount {
        let start = DispatchTime.now().uptimeNanoseconds
        let value = try work()
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
        try verify(value)
        durations.append(elapsed)
    }
    let sorted = durations.sorted()
    try emit(["runtime": "swift-release", "operation": operation, "records": records,
              "fixture_bytes": bytes, "samples_ms": durations,
              "median_ms": sorted[sorted.count / 2], "p95_ms": sorted[Int(ceil(Double(sorted.count) * 0.95)) - 1],
              "min_ms": sorted.first!, "max_ms": sorted.last!])
}
func fixture(_ count: Int) throws -> Ledger {
    var ledger = Ledger.empty()
    ledger.freshStartVersion = 1
    ledger.monthlyAllocation = 100_000
    ledger.categories[0].limit = 100_000
    let account = Account(id: uuid(1), name: "Synthetic benchmark account", available: 10_000_000,
                          updated: benchmarkDate, source: "Synthetic", snapshotAt: benchmarkDate,
                          bankAccountKey: "production:benchmark-account")
    ledger.accounts = [account]
    ledger.expenses = (0..<count).map { index in
        Expense(id: uuid(index + 100), merchant: "Benchmark merchant \(index)", amount: 100,
                categoryID: ledger.categories[0].id, accountID: account.id, date: benchmarkDate)
    }
    ledger.bankActivity = [BankActivityItem(id: "benchmark-item", checkedAt: benchmarkDate, transactions: (0..<count).map { index in
        BankTransaction(id: "production:benchmark-item:\(index)", accountKey: "production:benchmark-account",
                        merchant: "Benchmark merchant \(index)", amountCents: 100, currency: "USD",
                        date: "2026-11-01", pending: false, category: "FOOD_AND_DRINK_GROCERIES", isTransfer: false)
    })]
    return try ledger.validated()
}

do {
    try check(!sizes.isEmpty && sizes.allSatisfy { (2...100_000).contains($0) }, "Use record sizes between 2 and 100,000")
    try emit(["type": "environment", "runtime": "swift-release", "os": ProcessInfo.processInfo.operatingSystemVersionString,
              "processor_count": ProcessInfo.processInfo.processorCount, "physical_memory_bytes": ProcessInfo.processInfo.physicalMemory,
              "samples": sampleCount, "warmups": 1, "sizes": sizes,
              "note": "Host-only Release timings; setup and correctness assertions excluded; synthetic matched manual/bank records."])
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("TenderBench-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    for count in sizes {
        let ledger = try fixture(count)
        let voiceInput = [
            "I spent twelve dollars and fifty cents at Costco for Groceries from Checking",
            "Add two oat milks to groceries", "Set Groceries budget to $100",
            "Open subscriptions", "Change oat milk quantity to 3"
        ]
        try measure("parse_voice_commands", records: count, bytes: voiceInput.joined().utf8.count, work: { try (0..<100).map { try VoiceCommand.parse(voiceInput[$0 % voiceInput.count]) } }) {
            try check($0.count == 100 && $0[1] == .addGrocery("oat milks", 2) && $0[3] == .open(.subscriptions), "Voice command parse changed")
        }
        var groceryLedger = ledger
        groceryLedger.groceries = (0..<min(count, 10_000)).map { GroceryItem(name: "Benchmark item \($0)") }
        let first = groceryLedger.groceries[0].name
        let rename = try VoiceCommand.parse("Rename \(first) to oat milk")
        try measure("resolve_voice_grocery_edit", records: groceryLedger.groceries.count, bytes: first.utf8.count, work: { try rename.change(in: groceryLedger) }) {
            try check($0.detail.hasSuffix("→ oat milk"), "Voice edit target changed")
        }
        try measure("prepare_item_dictation", records: groceryLedger.groceries.count, bytes: first.utf8.count, work: {
            let context = ItemDictation.vocabulary(current: "LaCroix", recent: groceryLedger.groceries.reversed().lazy.map(\.name))
            return ItemDictation.choices(recognized: ["lacroix.", "La Croix"], vocabulary: context)
        }) { try check($0 == ["LaCroix", "La Croix"], "Recognition choices changed") }
        let json = try JSONEncoder.tender.encode(ledger)
        let directory = root.appendingPathComponent(String(count))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("ledger.json")
        try json.write(to: file)
        let modified = try file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        try measure("validate_ledger", records: count, bytes: json.count, work: { try ledger.validated() }) {
            try check($0.expenses.count == count, "Validation lost records")
        }
        try measure("encode_ledger_json", records: count, bytes: json.count, work: { try JSONEncoder.tender.encode(ledger) }) {
            try check($0.count == json.count, "Encoded size changed")
        }
        try measure("decode_and_validate", records: count, bytes: json.count, work: { try JSONDecoder.tender.decode(Ledger.self, from: json).validated() }) {
            try check($0.expenses.count == count && $0.bankActivity?.first?.transactions.count == count, "Decode lost history")
        }
        try measure("load_saved_ledger", records: count, bytes: json.count, work: { try LedgerPersistence.load(root: directory, now: benchmarkDate) }) {
            try check($0.expenses.count == count, "Startup lost history")
        }
        let afterLoad = try file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        try check(afterLoad == modified, "Startup rewrote unchanged data")
        let interval = ledger.month(at: benchmarkDate)
        try measure("monthly_spending_summary", records: count, bytes: json.count, work: { SpendingSummary(entries: ledger.spendingEntries(in: interval)) }) {
            try check($0.entries.count == count && $0.total == Int64(count) * 100, "Bank/manual matches double-counted")
        }
        let purchase = Expense(id: uuid(count + 100_000), merchant: "New synthetic purchase", amount: 100,
                               categoryID: ledger.categories[0].id, accountID: ledger.accounts[0].id, date: benchmarkDate)
        try measure("record_manual_purchase", records: count, bytes: json.count, work: { () throws -> Ledger in
            var updated = ledger
            try updated.record(purchase)
            return updated
        }) { try check($0.expenses.count == count + 1 && $0.accounts[0].available == ledger.accounts[0].available - 100, "Purchase count/deduction changed") }
        let bank = ledger.bankActivity!
        try measure("apply_bank_activity", records: count, bytes: json.count, work: { () throws -> Ledger in
            var updated = ledger
            try updated.receiveBankActivity(bank)
            return updated
        }) { try check($0.expenses.count == count && $0.bankActivity?.first?.transactions.count == count, "Bank import duplicated history") }
        var local = ledger, remote = ledger
        local.expenses[0].note = "Independent phone edit"
        remote.expenses[count - 1].merchant = "Independent cloud edit"
        try measure("merge_independent_record_edits", records: count, bytes: json.count, work: { try CloudLedgerMerge.merge(base: ledger, local: local, remote: remote) }) {
            try check($0.expenses[0].note == "Independent phone edit" && $0.expenses[count - 1].merchant == "Independent cloud edit", "Merge lost an independent edit")
        }
        try measure("backup_ledger_roundtrip", records: count, bytes: json.count, work: { () throws -> LedgerArchive in
            let data = try JSONEncoder.tender.encode(LedgerArchive(ledger: ledger, attachments: [:]).validated())
            return try JSONDecoder.tender.decode(LedgerArchive.self, from: data).validated()
        }) { try check($0.ledger.expenses.count == count, "Backup lost history") }
    }
    for megabytes in [1, 10, 40] {
        var ledger = try fixture(100)
        var attachments: [String: Data] = [:]
        let files = megabytes == 40 ? 4 : 1
        let perFile = megabytes * 1_000_000 / files
        for index in 0..<files {
            let name = "benchmark-\(index).jpg"
            ledger.expenses[index].attachment = name
            attachments[name] = Data(repeating: UInt8(index + 1), count: perFile)
        }
        let archive = try LedgerArchive(ledger: ledger, attachments: attachments).validated()
        try measure("backup_attachment_roundtrip", records: files, bytes: megabytes * 1_000_000, work: { () throws -> LedgerArchive in
            let bytes = try JSONEncoder.tender.encode(archive)
            return try JSONDecoder.tender.decode(LedgerArchive.self, from: bytes).validated()
        }) { try check($0.attachments == attachments && $0.ledger.attachmentNames.count == files, "Backup changed attachment bytes") }
    }
    var resources = rusage()
    if getrusage(RUSAGE_SELF, &resources) == 0 {
        try emit(["type": "process_memory", "runtime": "swift-release", "peak_rss_bytes": resources.ru_maxrss,
                  "note": "Darwin process peak RSS for the complete run, not per-operation memory."])
    }
} catch {
    fputs("Benchmark correctness failure: \(error)\n", stderr)
    exit(1)
}
