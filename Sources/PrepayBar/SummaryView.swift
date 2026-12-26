import AppKit
import PrepayCore

/// Balance, days left and the last 30 days of spend. Drawn in AppKit because SwiftUI
/// would double the app's memory.
final class SummaryView: NSView {
    private let store: Store
    private let chartHeight: CGFloat
    private let inset: CGFloat
    private let showsProblem: Bool
    private let showsDetails: Bool
    private var hovered: Int? { didSet { if hovered != oldValue { needsDisplay = true } } }
    private var chart = NSRect.zero

    private static let dayStyle: Date.FormatStyle = {
        var style = Date.FormatStyle.dateTime.day().month(.abbreviated)
        style.timeZone = PageParser.pacific.timeZone
        return style
    }()

    init(store: Store, width: CGFloat, chartHeight: CGFloat = 48, inset: CGFloat = 0, showsProblem: Bool = false,
         showsDetails: Bool = false) {
        self.store = store
        self.chartHeight = chartHeight
        self.inset = inset
        self.showsProblem = showsProblem
        self.showsDetails = showsDetails
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: 0))
        reload()
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self))
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: height(width: bounds.width)) }

    func height(width: CGFloat) -> CGFloat { compose(width: width, draws: false) }

    /// Call after the store changed.
    func reload() {
        setFrameSize(NSSize(width: frame.width, height: height(width: frame.width)))
        invalidateIntrinsicContentSize()
        needsDisplay = true
        removeAllToolTips()
        if let snapshot = store.snapshot {
            var tip = "\(snapshot.selection.account.name), \(snapshot.selection.user.email)"
            if let forecast = store.forecast { tip += "\n\(store.money(forecast.perDay)) a day over the last 7 finished days" }
            addToolTip(NSRect(x: 0, y: 0, width: frame.width, height: max(chart.minY - 28, 0)), owner: tip as NSString, userData: nil)
        }
    }

    override func draw(_ dirtyRect: NSRect) { compose(width: bounds.width, draws: true) }

    /// Measures and draws in one pass, so the two can never disagree. Returns the height.
    @discardableResult
    private func compose(width: CGFloat, draws: Bool) -> CGFloat {
        let space = NSRect(x: inset, y: 0, width: width - inset * 2, height: 0)
        var y: CGFloat = inset > 0 ? 8 : 0

        func text(_ string: String, _ font: NSFont, _ color: NSColor = .labelColor, trailing: Bool = false, gap: CGFloat = 0) {
            let line = NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color])
            let size = line.boundingRect(with: NSSize(width: space.width, height: 1000), options: .usesLineFragmentOrigin).size
            if draws {
                let x = trailing ? space.maxX - ceil(size.width) : space.minX
                line.draw(with: NSRect(x: x, y: y, width: space.width, height: ceil(size.height)), options: .usesLineFragmentOrigin)
            }
            y += ceil(size.height) + gap
        }
        let body = NSFont.systemFont(ofSize: 12)

        if showsProblem, let error = store.error {
            text(error.errorDescription ?? "Something went wrong.", .systemFont(ofSize: 12, weight: .semibold), gap: 2)
            if let advice = error.advice { text(advice, body, .secondaryLabelColor) }
            y += 10
        }
        guard let snapshot = store.snapshot else {
            if store.error == nil { text("Reading your balance…", body, .secondaryLabelColor) }
            return y + (inset > 0 ? 6 : 0)
        }
        if let balance = store.balance {
            text(balance.formatted(), .monospacedDigitSystemFont(ofSize: 26, weight: .semibold), store.isLow ? .systemRed : .labelColor)
            if let forecast = store.forecast { text(Store.daysLeft(forecast.days), body, .secondaryLabelColor) }
            if store.isConverted, let charged = snapshot.page.balance { text("\(charged.formatted()) in your account", body, .secondaryLabelColor) }
        } else {
            text("No prepaid credit", .systemFont(ofSize: 17, weight: .semibold), gap: 2)
            text("This account pays after use, so there is no balance to watch. Pick another account in Settings.", body, .secondaryLabelColor)
        }
        func pair(_ name: String, _ value: String, gap: CGFloat) {
            let top = y
            text(name, body, .secondaryLabelColor)
            y = top
            text(value, .monospacedDigitSystemFont(ofSize: 12, weight: .regular), trailing: true, gap: gap)
        }
        if let days = snapshot.spend?.days, !days.isEmpty {
            y += 14
            let day = hovered.flatMap { days.indices.contains($0) ? days[$0] : nil }
            pair(day?.day.formatted(Self.dayStyle) ?? "Spent this month", store.money(day?.amount ?? snapshot.spend!.monthToDate()), gap: 8)
            chart = NSRect(x: space.minX, y: y, width: space.width, height: chartHeight)
            if draws { drawChart(days) }
            y = chart.maxY + 18
        }
        if showsDetails {
            y += 16
            if let topUp = snapshot.page.lastTopUp {
                pair("Last top-up", [store.shown(topUp).formatted(), snapshot.page.lastTopUpDate].compactMap { $0 }.joined(separator: " on "), gap: 6)
            }
            if let auto = snapshot.page.autoReload { pair("Auto-reload", auto ? "On" : "Off", gap: 6) }
            pair("Last checked", snapshot.date.formatted(date: .omitted, time: .shortened), gap: 0)
        }
        return y + (inset > 0 ? 4 : 0)
    }

    private func drawChart(_ days: [DailySpend]) {
        let slot = chart.width / CGFloat(days.count)
        let most = max(days.map(\.amount).max() ?? 0, .leastNonzeroMagnitude)
        for (index, day) in days.enumerated() {
            if day.amount > 0 {
                let height = max(chart.height * day.amount / most, 2)
                let bar = NSRect(x: chart.minX + slot * (CGFloat(index) + 0.14), y: chart.maxY - height, width: slot * 0.72, height: height)
                (hovered == index ? NSColor.labelColor : .tertiaryLabelColor).setFill()
                NSBezierPath(roundedRect: bar, xRadius: 1.5, yRadius: 1.5).fill()
            }
            // One label a week, kept clear of both edges.
            if (days.count - 1 - index) % 7 == 3, index > 1 {
                let label = NSAttributedString(string: day.day.formatted(Self.dayStyle), attributes: [
                    .font: NSFont.systemFont(ofSize: 10), .foregroundColor: NSColor.secondaryLabelColor,
                ])
                label.draw(at: NSPoint(x: chart.minX + slot * (CGFloat(index) + 0.5) - label.size().width / 2, y: chart.maxY + 4))
            }
        }
    }

    // MARK: Hover

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let count = store.snapshot?.spend?.days.count, count > 0, chart.insetBy(dx: 0, dy: -18).contains(point) else { return hovered = nil }
        hovered = min(max(Int((point.x - chart.minX) / chart.width * CGFloat(count)), 0), count - 1)
    }

    override func mouseExited(with event: NSEvent) { hovered = nil }

    // MARK: VoiceOver

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .group }
    override func accessibilityLabel() -> String? {
        var parts: [String] = []
        if showsProblem, let error = store.error { parts += [error.errorDescription, error.advice].compactMap { $0 } }
        if store.snapshot != nil { parts.append(store.balance.map { "Credit balance \($0.formatted())" } ?? "No prepaid credit") }
        if let forecast = store.forecast { parts.append(Store.daysLeft(forecast.days)) }
        if let spend = store.snapshot?.spend { parts.append("Spent this month \(store.money(spend.monthToDate()))") }
        if showsDetails, let snapshot = store.snapshot {
            if let topUp = snapshot.page.lastTopUp { parts.append("Last top-up \(store.shown(topUp).formatted())") }
            if let auto = snapshot.page.autoReload { parts.append("Auto-reload \(auto ? "on" : "off")") }
        }
        return parts.isEmpty ? "Reading your balance" : parts.joined(separator: ". ")
    }

    override func accessibilityChildren() -> [Any]? {
        guard let days = store.snapshot?.spend?.days, !days.isEmpty else { return nil }
        let slot = chart.width / CGFloat(days.count)
        return days.enumerated().map { index, day in
            let bar = NSRect(x: chart.minX + slot * CGFloat(index), y: chart.minY, width: slot, height: chart.height)
            let element = NSAccessibilityElement.element(withRole: .staticText, frame: .zero, label: day.day.formatted(Self.dayStyle), parent: self) as! NSAccessibilityElement
            element.setAccessibilityFrameInParentSpace(NSRect(x: bar.minX, y: bounds.height - bar.maxY, width: bar.width, height: bar.height))
            element.setAccessibilityValue(store.money(day.amount))
            return element
        }
    }
}
