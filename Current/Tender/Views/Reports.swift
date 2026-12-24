import SwiftUI
import Charts
import UniformTypeIdentifiers

struct ReportView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(LedgerStore.self) private var store
    @State private var weekly = false
    @Environment(\.settingsShortcut) private var settingsShortcut
    @State private var monthOffset = 0
    @State private var weekOffset = 0
    @State private var selectedDay: Date?
    @State private var export = false
    @State private var document = ExportDocument(data: Data())
    private var calendar: Calendar { .current }
    private var month: Date { calendar.date(byAdding: .month, value: monthOffset, to: Date())! }
    private var periodOffset: Int { weekly ? weekOffset : monthOffset }
    private var interval: DateInterval {
        let now = Date()
        let period = weekly ? CalendarPeriod.weekInterval(offset: weekOffset, endingOn: now, calendar: calendar) : store.ledger.month(at: month)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? period.end
        return DateInterval(start: period.start, end: min(period.end, tomorrow))
    }
    private var days: [Date] { let count = calendar.dateComponents([.day], from: interval.start, to: interval.end).day ?? 0; return (0..<count).compactMap { calendar.date(byAdding: .day, value: $0, to: interval.start) } }
    var body: some View {
        let summary = TenderTrace.measure(.report) { SpendingSummary(entries: store.ledger.spendingEntries(in: interval)) }
        PaperScreen {
            PaperSegments(title: "Summary period", selection: $weekly, options: [(false, "Monthly"), (true, "Last 7 days")])
            PaperPeriodHeader {
                if weekly {
                    let start = interval.start.formatted(.dateTime.month(.abbreviated).day())
                    let end = interval.end.addingTimeInterval(-1).formatted(.dateTime.month(.abbreviated).day())
                    Text("\(start) – \(end)").font(.title2.weight(.semibold))
                        .foregroundStyle(Ink.heading).accessibilityAddTraits(.isHeader)
                } else {
                    PaperMonthTitle(month: month, calendar: calendar)
                }
            } controls: {
                HStack(spacing: 0) {
                    PaperPeriodArrow(symbol: "chevron.backward", label: weekly ? "Previous week" : "Previous month") { changePeriod(-1) }
                    Button { setPeriodOffset(0) } label: {
                        PaperPeriodPill(title: (weekly ? CalendarPeriod.week : .month).label(offset: periodOffset))
                    }.buttonStyle(.plain).accessibilityHint(weekly ? "Return to the last seven days" : "Return to the current month")
                    PaperPeriodArrow(symbol: "chevron.forward", label: weekly ? "Next week" : "Next month") { changePeriod(1) }
                        .disabled(periodOffset >= 0)
                }
            }
            PaperCard {
                Text("TOTAL SPENT").font(.footnote.weight(.semibold)).tracking(1).foregroundStyle(Ink.muted).padding(.bottom, -8)
                MoneyText(amount: summary.total).font(.largeTitle.bold()).tracking(-0.8).foregroundStyle(Ink.heading)
                    .accessibilityIdentifier("activity-total-spent")
                PaperDivider()
                spendingChart(summary)
                Text("Posted USD purchases and manual expenses. Pending charges, transfers, and credits are excluded.")
                    .font(.caption).foregroundStyle(Ink.muted)
            }
            if !summary.categories.isEmpty { PaperCard {
                SectionHeading(title: "Envelope spending")
                PaperDivider()
                PaperRows(items: store.ledger.categories.filter { summary.categories[$0.id] != nil }.sorted { (summary.categories[$0.id] ?? 0) > (summary.categories[$1.id] ?? 0) }) { category in
                    let value = summary.categories[category.id] ?? 0
                    NavigationLink { CategoryReviewView(scope: .envelope(category.id), interval: interval) } label: {
                        HStack(spacing: Gap.item) {
                            CategoryIcon(symbol: category.symbol, tinted: true)
                            VStack(alignment: .leading, spacing: Gap.small) {
                                Text(category.name).font(.subheadline)
                                ProgressView(value: Double(value), total: Double(max(1, summary.envelopeTotal - summary.unassigned))).tint(CategoryTile.color(category.symbol))
                            }
                            Spacer()
                            Text(Money.format(value)).font(.subheadline.weight(.semibold)).monospacedDigit()
                        }.frame(minHeight: 44).padding(.vertical, Gap.row).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            } }
            if summary.fixed > 0 {
                NavigationLink { CategoryReviewView(scope: .fixed, interval: interval) } label: { AmountRow(label: "Fixed expense payments", amount: summary.fixed) }
            }
            if summary.unassigned > 0 {
                NavigationLink { CategoryReviewView(scope: .unassigned, interval: interval) } label: { AmountRow(label: "Needs an envelope", amount: summary.unassigned) }.accessibilityIdentifier("activity-unassigned")
            }
            NavigationLink { MonthlyPaymentsReview(initialMonth: interval.start) } label: { Label("Review monthly payments", systemImage: "list.bullet.rectangle") }.accessibilityIdentifier("activity-review-payments")
            PaperCard {
                Text(insight(summary)).font(.subheadline).foregroundStyle(Ink.muted)
            }
            Button { document = ExportDocument(data: Data(reportText(summary).utf8)); export = true } label: { Label("Export This Summary", systemImage: "square.and.arrow.up") }.buttonStyle(PrimaryButton())
            Text("Save to iCloud Drive in Files, or share the exported text with Claude or ChatGPT for analysis.").font(.footnote).foregroundStyle(Ink.muted)
        }.paperTitle("Activity")
            .toolbar { SettingsToolbarButton(shortcut: settingsShortcut) }
            .pullToRefresh(.accounts)
            .paperPeriodSwipe(changePeriod)
            .onChange(of: weekly) { _, _ in selectedDay = nil }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: weekly)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: periodOffset)
            .fileExporter(isPresented: $export, document: document, contentType: .plainText, defaultFilename: "\(AppName.text)-\(weekly ? "Weekly" : month.formatted(.dateTime.month(.wide)))-Summary.txt") { result in if case .failure = result { store.error = "The summary couldn’t be exported. Try another location in Files." } }
    }
    private func changePeriod(_ delta: Int) {
        setPeriodOffset(periodOffset + delta)
    }

    private func setPeriodOffset(_ offset: Int) {
        guard offset <= 0 else { return }
        if weekly { weekOffset = offset }
        else { monthOffset = offset }
        selectedDay = nil
    }

    private func spendingChart(_ summary: SpendingSummary) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Chart(days, id: \.self) { day in
                let fixed = summary.fixedByDay[day] ?? 0
                let unassigned = summary.unassignedByDay[day] ?? 0
                let envelopes = (summary.days[day] ?? 0) - fixed - unassigned
                BarMark(x: .value("Day", day, unit: .day), y: .value("USD", Double(envelopes) / 100))
                    .foregroundStyle(by: .value("Spending", "Envelopes"))
                BarMark(x: .value("Day", day, unit: .day), y: .value("USD", Double(fixed) / 100))
                    .foregroundStyle(by: .value("Spending", "Fixed expenses"))
                BarMark(x: .value("Day", day, unit: .day), y: .value("USD", Double(unassigned) / 100))
                    .foregroundStyle(by: .value("Spending", "Needs review"))
            }
            .chartXSelection(value: $selectedDay)
            .chartForegroundStyleScale(["Envelopes": Ink.accent, "Fixed expenses": Ink.heading, "Needs review": Ink.warning])
            .chartXScale(range: .plotDimension(endPadding: 12))
            .chartXAxis { AxisMarks(values: .stride(by: .day, count: weekly ? 1 : 7)) { _ in AxisValueLabel(format: .dateTime.day()) } }
            .chartYAxis { AxisMarks(position: .leading) { _ in AxisGridLine(); AxisValueLabel(format: .currency(code: "USD").precision(.fractionLength(0))) } }
            .frame(height: 180).accessibilityLabel("Daily spending in US dollars")
            if let selectedDay {
                let day = calendar.startOfDay(for: selectedDay)
                AmountRow(label: day.formatted(.dateTime.month(.abbreviated).day()), amount: summary.days[day] ?? 0)
            }
        }
    }
    private func insight(_ summary: SpendingSummary) -> String {
        guard summary.total > 0 else { return "No posted spending in this period yet. Bank purchases and manual entries will appear here." }
        guard let top = store.ledger.categories.max(by: { (summary.categories[$0.id] ?? 0) < (summary.categories[$1.id] ?? 0) }), let total = summary.categories[top.id], total > 0 else {
            return summary.unassigned > 0 ? "\(Money.format(summary.unassigned)) in purchases needs an envelope." : "Fixed expense payments total \(Money.format(summary.fixed)) this period."
        }
        let count = summary.entries.filter { $0.categoryID == top.id && $0.fixedExpenseID == nil }.count
        return "\(top.name) is your largest category this period at \(Money.format(total)) across \(count) purchases."
    }
    private func reportText(_ summary: SpendingSummary) -> String {
        var lines = ["\(AppName.text) — \(weekly ? "Weekly" : "Monthly") Summary", "\(interval.start.formatted(date: .abbreviated, time: .omitted)) – \(min(interval.end.addingTimeInterval(-1), Date()).formatted(date: .abbreviated, time: .omitted))", store.ledger.isDemo ? "SAMPLE DATA" : "Posted bank purchases and recorded expenses · USD", "", "Spent: \(Money.format(summary.total))"]
        for category in store.ledger.categories { lines.append("\(category.name): \(Money.format(summary.categories[category.id] ?? 0))") }
        lines.append("Fixed expense payments: \(Money.format(summary.fixed))")
        lines.append("Needs an envelope: \(Money.format(summary.unassigned))")
        lines.append("\n" + insight(summary))
        return lines.joined(separator: "\n")
    }
}
