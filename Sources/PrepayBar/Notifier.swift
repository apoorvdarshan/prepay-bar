import AppKit
import PrepayCore
@preconcurrency import UserNotifications

@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    /// The notification centre only exists for a real app bundle, not `swift run`.
    private let center: UNUserNotificationCenter? =
        Bundle.main.bundleURL.pathExtension == "app" ? .current() : nil

    func start() {
        center?.delegate = self
        let open = UNNotificationAction(identifier: "open", title: "Open Billing", options: [.foreground])
        center?.setNotificationCategories([
            UNNotificationCategory(identifier: "balance", actions: [open], intentIdentifiers: []),
        ])
    }

    func isDenied() async -> Bool {
        await center?.notificationSettings().authorizationStatus == .denied
    }

    @discardableResult
    func requestPermission() async -> Bool {
        (try? await center?.requestAuthorization(options: [.alert, .sound])) ?? false
    }

    @discardableResult
    func send(id: String, title: String, body: String, url: URL) async -> Bool {
        guard let center, await requestPermission() else { return false }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.categoryIdentifier = "balance"
        content.userInfo = ["url": url.absoluteString]
        do {
            try await center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
            return true
        } catch {
            return false
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        guard let text = response.notification.request.content.userInfo["url"] as? String,
              let url = URL(string: text) else { return }
        await MainActor.run { Self.open(url, profileID: Preferences.load().selection?.profileID) }
    }

    /// Opens in the browser that holds the sign-in, which may not be the default one.
    static func open(_ url: URL, profileID: String?) {
        let bundles = ["Chrome": "com.google.Chrome", "Brave": "com.brave.Browser", "Edge": "com.microsoft.edgemac",
                       "Arc": "company.thebrowser.Browser", "Vivaldi": "com.vivaldi.Vivaldi", "Chromium": "org.chromium.Chromium"]
        if let name = profileID?.split(separator: "/").first, let bundle = bundles[String(name)],
           let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) {
            NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.open(url)
        }
    }
}
