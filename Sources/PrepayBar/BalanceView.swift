import Charts
import PrepayCore
import SwiftUI

extension Color {
    static let credit = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 0.24, green: 0.78, blue: 0.62, alpha: 1)
            : NSColor(srgbRed: 0.05, green: 0.52, blue: 0.40, alpha: 1)
    })
}

/// Balance, runway and recent spend. Shared by the menu bar popover and the window.
struct BalanceView: View {
    let store: Store

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let error = store.error { ProblemView(error: error, store: store) }
            if let snapshot = store.snapshot {
                balance(snapshot)
                if let spend = snapshot.spend, !spend.days.isEmpty {
                    Divider()
                    SpendView(spend: spend, store: store)
                }
            } else if store.error == nil {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("Reading your balance…").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 120)
            }
        }
    }

    @ViewBuilder
    private func balance(_ snapshot: Snapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(snapshot.selection.account.name)
                    .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    .help("\(snapshot.selection.user.email), \(snapshot.selection.account.shortID)")
                if let balance = snapshot.page.balance {
                    Text(balance.formatted())
                        .font(.system(size: 40, weight: .semibold, design: .rounded))
                        .monospacedDigit().minimumScaleFactor(0.5).lineLimit(1)
                        .foregroundStyle(store.isLow ? Color.red : Color.primary)
                        .contentTransition(.numericText())
                        .accessibilityLabel("Credit balance \(balance.formatted())")
                } else {
                    Text("No prepaid credit").font(.title2.weight(.semibold))
                    Text("This billing account pays after use, so there is no balance to watch. Pick another account in Settings.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            if let level = store.level, let capacity = store.capacity {
                LevelBar(level: level, marks: store.preferences.alertsOn
                    ? store.thresholds.map { NSDecimalNumber(decimal: $0).doubleValue / capacity } : [], isLow: store.isLow)
                VStack(alignment: .leading, spacing: 3) {
                    if let forecast = store.forecast {
                        Text(Store.runway(forecast.days)).font(.callout.weight(.medium))
                            .help("Based on \(store.money(forecast.perDay)) a day over the last 7 finished days")
                    }
                    if let line = topUpLine(snapshot.page) {
                        Text(line).font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func topUpLine(_ page: PortalPage) -> String? {
        var parts: [String] = []
        if let topUp = page.lastTopUp { parts.append("\(topUp.formatted()) added \(page.lastTopUpDate ?? "")".trimmingCharacters(in: .whitespaces)) }
        if let auto = page.autoReload { parts.append("Auto-reload \(auto ? "on" : "off")") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// The tank. Notches show where the alerts sit.
struct LevelBar: View {
    let level: Double
    let marks: [Double]
    let isLow: Bool

    var body: some View {
        GeometryReader { space in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule().fill(isLow ? Color.red : Color.credit)
                    .frame(width: level > 0 ? max(space.size.width * level, 10) : 0)
                ForEach(marks.filter { $0 > 0 && $0 < 1 }, id: \.self) { mark in
                    Rectangle().fill(Color(nsColor: .windowBackgroundColor))
                        .frame(width: 2).offset(x: space.size.width * mark - 1)
                }
            }
        }
        .frame(height: 10)
        .accessibilityElement()
        .accessibilityLabel("Credit left")
        .accessibilityValue(level.formatted(.percent.precision(.fractionLength(0))))
    }
}

struct SpendView: View {
    let spend: SpendReport
    let store: Store
    @State private var selected: Date?

    private var highlighted: DailySpend? {
        selected.flatMap { date in spend.days.first { PageParser.pacific.isDate($0.day, inSameDayAs: date) } }
    }

    /// One label a week, kept clear of both edges so none is cut off.
    private var labelledDays: [Date] {
        let last = spend.days.count - 1
        return spend.days.enumerated().filter { (last - $0.offset) % 7 == 3 }.map { noon($0.element.day) }
    }

    private func noon(_ day: Date) -> Date { day.addingTimeInterval(12 * 3600) }

    private var dayStyle: Date.FormatStyle {
        var style = Date.FormatStyle.dateTime.day().month(.abbreviated)
        style.timeZone = PageParser.pacific.timeZone
        return style
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(highlighted.map { $0.day.formatted(dayStyle) } ?? "Spent this month").foregroundStyle(.secondary)
                Spacer()
                Text(store.money(highlighted?.amount ?? spend.monthToDate())).fontWeight(.medium).monospacedDigit()
            }
            .font(.callout)
            Chart(spend.days) { day in
                BarMark(x: .value("Day", day.day, unit: .day, calendar: PageParser.pacific),
                        y: .value("Spend", day.amount), width: .ratio(0.7))
                    .foregroundStyle(Color.credit.opacity(highlighted == nil || highlighted == day ? 1 : 0.35))
                    .cornerRadius(1.5)
            }
            .chartXSelection(value: $selected)
            .chartYAxis(.hidden)
            .chartXAxis {
                AxisMarks(values: labelledDays) { _ in AxisValueLabel(format: dayStyle, anchor: .top) }
            }
            .environment(\.timeZone, PageParser.pacific.timeZone)
            .frame(height: 84)
            .accessibilityLabel("Daily Gemini API spend, last 30 days")
        }
    }
}

struct ProblemView: View {
    let error: PrepayError
    let store: Store

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(error.errorDescription ?? "Something went wrong.", systemImage: "exclamationmark.triangle.fill")
                .font(.callout.weight(.medium)).symbolRenderingMode(.multicolor)
                .fixedSize(horizontal: false, vertical: true)
            if let advice = error.advice {
                Text(advice).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                switch error {
                case .needsFullDiskAccess:
                    Button("Open Full Disk Access") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
                    }
                    Button("Relaunch") { AppDelegate.relaunch() }
                case .signedOut:
                    Button("Open AI Studio") { store.openBilling() }
                default: EmptyView()
                }
            }
            .controlSize(.small)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quinary, in: .rect(cornerRadius: 10))
    }
}
