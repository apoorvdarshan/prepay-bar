import PrepayCore
import SwiftUI

/// The Balance tab of the window.
struct BalanceView: View {
    let store: Store

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let error = store.error { ProblemView(error: error, store: store) }
            Summary(store: store, snapshot: store.snapshot, isLow: store.isLow)
            if let snapshot = store.snapshot { details(snapshot) }
        }
    }

    /// The snapshot and the low state are passed in so SwiftUI knows when to update it.
    private struct Summary: NSViewRepresentable {
        let store: Store
        let snapshot: Snapshot?
        let isLow: Bool

        func makeNSView(context: Context) -> SummaryView { SummaryView(store: store, width: 360, chartHeight: 130) }
        func updateNSView(_ view: SummaryView, context: Context) { view.reload() }
        func sizeThatFits(_ proposal: ProposedViewSize, nsView: SummaryView, context: Context) -> CGSize? {
            let width = proposal.width ?? 360
            return CGSize(width: width, height: nsView.height(width: width))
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
                        AppDelegate.openFullDiskAccess()
                    }
                    Button("Relaunch") { AppDelegate.relaunch(quietly: false) }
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
