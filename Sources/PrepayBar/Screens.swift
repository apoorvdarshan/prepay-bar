import PrepayCore
import SwiftUI

struct PopoverView: View {
    let store: Store
    let openWindow: (Store.Tab) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            BalanceView(store: store)
            Divider()
            HStack {
                Button("Buy Credits…") { store.openBilling() }
                    .help("Opens AI Studio billing in your browser")
                Spacer()
                HStack(spacing: 4) {
                    RefreshButton(store: store)
                    Button("Alerts", systemImage: "bell") { openWindow(.alerts) }.help("Alerts")
                    Button("Settings", systemImage: "gearshape") { openWindow(.settings) }.help("Settings")
                    Button("Quit", systemImage: "power") { NSApp.terminate(nil) }.help("Quit Prepay Bar")
                }
                .labelStyle(.iconOnly).buttonStyle(.accessoryBar)
            }
        }
        .padding(16)
        .frame(width: 320)
    }
}

struct RefreshButton: View {
    let store: Store

    var body: some View {
        Button("Refresh", systemImage: "arrow.clockwise") { Task { await store.refresh(userInitiated: true) } }
            .disabled(store.isRefreshing)
            .help(store.snapshot.map { "Updated \($0.date.formatted(.relative(presentation: .named)))" } ?? "Refresh")
    }
}

struct WindowView: View {
    @Bindable var store: Store

    var body: some View {
        VStack(spacing: 0) {
            Picker("Section", selection: $store.tab) {
                ForEach(Store.Tab.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()
            .padding(.horizontal, 20).padding(.vertical, 12)
            switch store.tab {
            case .balance: balance
            case .alerts: AlertsView(store: store)
            case .settings: SettingsView(store: store)
            }
        }
        .frame(width: 380, height: 500)
    }

    private var balance: some View {
        VStack(spacing: 0) {
            ScrollView { BalanceView(store: store).padding(20) }
            Divider()
            HStack {
                Button("Buy Credits…") { store.openBilling() }
                    .help("Opens AI Studio billing in your browser")
                Spacer()
                if let date = store.snapshot?.date {
                    TimelineView(.everyMinute) { _ in
                        Text("Updated \(date.formatted(date: .omitted, time: .shortened))")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
                RefreshButton(store: store).labelStyle(.iconOnly).keyboardShortcut("r")
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
        }
    }
}

struct AlertsView: View {
    @Bindable var store: Store
    @State private var denied = false
    @State private var testResult: String?

    var body: some View {
        Form {
            Section {
                Toggle("Notify me when credit runs low", isOn: $store.preferences.alertsOn)
                if store.preferences.alertsOn, store.preferences.selection != nil {
                    ForEach(store.thresholds, id: \.self) { threshold in
                        ThresholdRow(value: threshold, store: store)
                    }
                    Button("Add Alert", systemImage: "plus") { add() }
                        .disabled(store.thresholds.count >= 5)
                }
            } footer: {
                Text(store.preferences.selection == nil
                    ? "Alert amounts appear once your balance has loaded."
                    : "Amounts are in \(store.currency), this billing account’s currency. Each alert fires once, then resets when you top up above it.")
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Section {
                Toggle("Notify me when credit is added", isOn: $store.preferences.notifyTopUp)
            }
            Section {
                if denied {
                    LabeledContent("Notifications are turned off for Prepay Bar") {
                        Button("Open Settings") {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
                        }
                    }
                }
                LabeledContent(testResult ?? "Check that notifications arrive") {
                    Button("Send Test") { Task { await test() } }
                }
            }
        }
        .formStyle(.grouped)
        .task { denied = await store.notifier.isDenied() }
        // Coming back from System Settings, where it may just have been turned on.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { denied = await store.notifier.isDenied() }
        }
    }

    private func add() {
        // Half of the lowest alert is a useful "really low now" step.
        let lowest = store.thresholds.min() ?? Money.suggestedThreshold(for: store.currency) * 2
        var half = lowest / 2, rounded = Decimal()
        NSDecimalRound(&rounded, &half, lowest >= 10 ? 0 : 2, .up)
        var candidate = rounded
        while store.thresholds.contains(candidate) { candidate += 1 }
        store.thresholds.append(candidate)
    }

    private func test() async {
        let amount = store.balance?.formatted() ?? Money(5, store.currency).formatted()
        let sent = await store.notifier.send(id: "test", title: "Gemini credit is down to \(amount)",
                                             body: "This is a test. Real alerts look like this.", url: store.billingURL)
        denied = await store.notifier.isDenied()
        testResult = sent ? "Test sent" : "macOS blocked the test"
    }
}

private struct ThresholdRow: View {
    let value: Decimal
    let store: Store
    @State private var draft: Decimal = 0
    @FocusState private var focused: Bool

    var body: some View {
        HStack {
            Text("Below")
            Spacer()
            TextField("Amount", value: $draft, format: .currency(code: store.currency).presentation(.narrow))
                .labelsHidden().multilineTextAlignment(.trailing).monospacedDigit().frame(width: 130)
                .focused($focused).onSubmit(commit)
            Button("Remove", systemImage: "minus.circle") { store.thresholds.removeAll { $0 == value } }
                .labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(.secondary).help("Remove this alert")
        }
        .onAppear { draft = value }
        .onChange(of: focused) { if !focused { commit() } }
    }

    private func commit() {
        guard draft != value else { return }
        guard draft >= 0 else { draft = value; return }
        store.thresholds = store.thresholds.map { $0 == value ? draft : $0 }
    }
}

struct SettingsView: View {
    @Bindable var store: Store
    @State private var profiles = BrowserProfile.installed()
    @State private var profileID = ""

    var body: some View {
        Form {
            Section("Account") {
                Picker("Browser", selection: $profileID) {
                    ForEach(profiles) { Text($0.label).tag($0.id) }
                }
                if store.isLoadingChoices {
                    LabeledContent("Billing account") { ProgressView().controlSize(.small) }
                } else if let problem = store.choicesError {
                    Text(problem).foregroundStyle(.secondary)
                } else {
                    Picker("Billing account", selection: account) {
                        if !store.choices.contains(where: { $0 == store.preferences.selection }) {
                            Text("Choose…").tag(Selection?.none)
                        }
                        ForEach(store.choices, id: \.self) { choice in
                            Text(label(choice)).tag(Selection?.some(choice))
                        }
                    }
                }
            }
            Section("Updates") {
                Picker("Check the balance every", selection: $store.preferences.refreshMinutes) {
                    ForEach([2, 5, 15, 30, 60], id: \.self) { Text($0 == 60 ? "hour" : "\($0) minutes").tag($0) }
                }
                Toggle("Open at login", isOn: $store.opensAtLogin)
            }
            Section("Appearance") {
                Picker("Show in the menu bar", selection: $store.preferences.menuBarStyle) {
                    ForEach(MenuBarStyle.allCases) { Text($0.title).tag($0) }
                }
                Toggle("Show in the Dock", isOn: $store.preferences.showInDock)
                Picker("Balance on the Dock icon", selection: $store.preferences.dockBadge) {
                    ForEach(DockBadge.allCases) { Text($0.title).tag($0) }
                }
                .disabled(!store.preferences.showInDock)
            }
            Section {} footer: {
                Text("Prepay Bar \(Store.version). Reads your browser’s Google sign-in on this Mac and sends it only to Google. Not affiliated with Google.")
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .formStyle(.grouped)
        .onAppear { profileID = store.preferences.selection?.profileID ?? profiles.first?.id ?? "" }
        .task(id: profileID) { if !profileID.isEmpty { await store.loadChoices(profileID: profileID) } }
    }

    /// The email only matters when there is more than one account to tell apart.
    private func label(_ choice: Selection) -> String {
        let name = "\(choice.account.name) (\(choice.account.currency))"
        return store.choices.count > 1 ? "\(name), \(choice.user.email)" : name
    }

    private var account: Binding<Selection?> {
        Binding { store.preferences.selection } set: { choice in
            guard let choice else { return }
            store.select(choice)
            Task { await store.refresh(userInitiated: true) }
        }
    }
}
