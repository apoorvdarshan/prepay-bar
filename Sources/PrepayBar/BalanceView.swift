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
    let tankHeight: CGFloat
    var showsDetails = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if let error = store.error { ProblemView(error: error, store: store) }
            if let snapshot = store.snapshot {
                tank(snapshot)
                if let spend = snapshot.spend, !spend.days.isEmpty { SpendView(spend: spend, store: store) }
                if showsDetails { details(snapshot) }
            } else if store.error == nil {
                Tank(level: nil, marks: [], isLow: false, animated: false) {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small).environment(\.colorScheme, .dark)
                        Text("Reading your balance…")
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(height: tankHeight)
            }
        }
    }

    private func tank(_ snapshot: Snapshot) -> some View {
        Tank(level: store.level, marks: marks, isLow: store.isLow, animated: store.isLive) {
            VStack(alignment: .leading, spacing: 0) {
                Text(snapshot.selection.account.name)
                    .font(.callout).opacity(0.8).lineLimit(1)
                    .help("\(snapshot.selection.user.email), \(snapshot.selection.account.shortID)")
                if let balance = snapshot.page.balance {
                    Text(balance.formatted())
                        .font(.system(size: 46, weight: .bold, design: .rounded))
                        .monospacedDigit().minimumScaleFactor(0.5).lineLimit(1)
                        .contentTransition(.numericText())
                        .accessibilityLabel("Credit balance \(balance.formatted())")
                    Spacer(minLength: 8)
                    if let forecast = store.forecast {
                        Text(Store.daysLeft(forecast.days)).font(.callout.weight(.semibold))
                            .help("At this week’s pace: \(store.money(forecast.perDay)) a day over the last 7 finished days")
                    }
                } else {
                    Text("No prepaid credit").font(.system(.title, design: .rounded, weight: .bold))
                    Spacer(minLength: 8)
                    Text("This account pays after use, so there is no balance to watch. Pick another account in Settings.")
                        .font(.callout).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(height: tankHeight)
    }

    private var marks: [TankMark] {
        guard store.preferences.alertsOn, let capacity = store.capacity, capacity > 0 else { return [] }
        return store.thresholds.map {
            TankMark(level: NSDecimalNumber(decimal: $0).doubleValue / capacity,
                     label: Money($0, store.currency).rounded())
        }
    }

    private func details(_ snapshot: Snapshot) -> some View {
        VStack(spacing: 7) {
            if let topUp = snapshot.page.lastTopUp {
                row("Last top-up", [topUp.formatted(), snapshot.page.lastTopUpDate].compactMap { $0 }.joined(separator: " on "))
            }
            if let auto = snapshot.page.autoReload { row("Auto-reload", auto ? "On" : "Off") }
            row("Last checked", snapshot.date.formatted(date: .omitted, time: .shortened))
        }
        .font(.callout)
    }

    private func row(_ name: String, _ value: String) -> some View {
        HStack {
            Text(name).foregroundStyle(.secondary)
            Spacer()
            Text(value).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}

/// Drawn by hand: thirty bars do not justify keeping the Charts framework in memory.
struct SpendView: View {
    let spend: SpendReport
    let store: Store
    @State private var hovered: Int?

    private nonisolated static let height: CGFloat = 72

    private static let dayStyle: Date.FormatStyle = {
        var style = Date.FormatStyle.dateTime.day().month(.abbreviated)
        style.timeZone = PageParser.pacific.timeZone
        return style
    }()

    var body: some View {
        let days = spend.days
        let highlighted = hovered.flatMap { days.indices.contains($0) ? days[$0] : nil }
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(highlighted?.day.formatted(Self.dayStyle) ?? "Spent this month").foregroundStyle(.secondary)
                Spacer()
                Text(store.money(highlighted?.amount ?? spend.monthToDate())).fontWeight(.semibold).monospacedDigit()
            }
            .font(.callout)
            GeometryReader { space in
                let slot = space.size.width / CGFloat(max(days.count, 1))
                let amounts = days.map(\.amount)
                ZStack(alignment: .topLeading) {
                    Bars(amounts: amounts, only: nil).fill(Color.credit.opacity(hovered == nil ? 1 : 0.35))
                    if let hovered { Bars(amounts: amounts, only: hovered).fill(Color.credit) }
                    // One label a week, kept clear of both edges.
                    ForEach(Array(days.indices.filter { (days.count - 1 - $0) % 7 == 3 && $0 > 1 }), id: \.self) { index in
                        Text(days[index].day.formatted(Self.dayStyle))
                            .font(.caption).foregroundStyle(.secondary).fixedSize()
                            .position(x: slot * (CGFloat(index) + 0.5), y: Self.height + 12)
                    }
                }
                .contentShape(.rect)
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let point): hovered = min(max(Int(point.x / slot), 0), days.count - 1)
                    case .ended: hovered = nil
                    }
                }
            }
            .frame(height: Self.height + 20)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Daily Gemini API spend, last 30 days")
            .accessibilityChildren {
                ForEach(days) { day in
                    Text(day.day.formatted(Self.dayStyle)).accessibilityValue(store.money(day.amount))
                }
            }
        }
    }

    private struct Bars: Shape {
        let amounts: [Double]
        let only: Int?

        func path(in rect: CGRect) -> Path {
            guard let most = amounts.max(), most > 0 else { return Path() }
            let slot = rect.width / CGFloat(amounts.count)
            let width = slot * 0.72
            var path = Path()
            for (index, amount) in amounts.enumerated() where amount > 0 && (only == nil || only == index) {
                let height = max(SpendView.height * amount / most, 2)
                let bar = CGRect(x: slot * CGFloat(index) + (slot - width) / 2, y: SpendView.height - height, width: width, height: height)
                path.addRoundedRect(in: bar, cornerSize: CGSize(width: min(3, height / 2), height: min(3, height / 2)))
            }
            return path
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
        .background(.quinary, in: .rect(cornerRadius: 16, style: .continuous))
    }
}
