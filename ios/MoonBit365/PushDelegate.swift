import OSLog
import UIKit
import UserNotifications

@MainActor final class PushNotifications: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    private let center = UNUserNotificationCenter.current()
    private var session: PushSession
    private weak var navigation: ConsoleNavigation?
    private var owner: PushOwner? { session.owner }
    private var permissionCheck: Task<Void, Never>?
    private var registrationTimeout: Task<Void, Never>?
    private var authorized = false
    private var enabling = false
    private weak var offer: UIAlertController?

    override convenience init() { self.init(session: PushSession(defaults: .standard)) }

    init(session: PushSession) {
        self.session = session
        super.init()
    }

    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        center.delegate = self
        return true
    }

    func bind(_ next: PushOwner?, navigation: ConsoleNavigation) {
        guard self.navigation !== navigation || owner != next else { return }
        self.navigation = navigation
        cancelPendingWork()
        if session.bind(next) { center.removeAllDeliveredNotifications() }
        openPending()
        refresh()
    }

    func signedOut() {
        session.signedOut()
        cancelPendingWork()
        center.removeAllDeliveredNotifications()
    }

    private func cancelPendingWork() {
        authorized = false
        enabling = false
        permissionCheck?.cancel()
        cancelRegistration()
        offer?.dismiss(animated: false)
    }

    func handle(_ event: PushEvent, for source: PushOwner, in controller: UIViewController) {
        guard source == owner else { return }
        switch event {
        case .offer:
            guard session[source.account] == nil, controller.presentedViewController == nil,
                  controller.viewIfLoaded?.window != nil, UIApplication.shared.applicationState == .active else { return }
            let alert = UIAlertController(title: String(localized: "Get task notifications?"),
                message: String(localized: "Get notified when a task finishes, fails, or needs your approval, even when you leave MoonBit 365."),
                preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: String(localized: "Not now"), style: .cancel))
            alert.addAction(UIAlertAction(title: String(localized: "Enable notifications"), style: .default) { [weak self] _ in
                guard self?.owner == source else { return }
                self?.enable(source)
            })
            session[source.account] = false
            offer = alert
            controller.present(alert, animated: true)
        case .enable: enable(source)
        case .settings: openSettings()
        case .enabled:
            // Persist a new subscription only after the relay accepts the token.
            enabling = false
            session[source.account] = true
        case .registrationFailed:
            enabling = false
        case .disabled:
            // The relay has already acknowledged DELETE for this session.
            enabling = false
            session[source.account] = false
            center.removeAllDeliveredNotifications()
            refresh()
        }
    }

    private func enable(_ source: PushOwner) {
        enabling = true
        if session[source.account] == nil { session[source.account] = false }
        refresh(requestPermission: true)
    }

    private func openSettings() {
        if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }

    func refresh(requestPermission: Bool = false) {
        guard let owner else { return }
        permissionCheck?.cancel()
        guard enabling || session[owner.account] == true else {
            authorized = false
            report(.off)
            return
        }
        if !authorized || requestPermission { report(.registering) }
        permissionCheck = Task {
            var settings = await center.notificationSettings()
            guard !Task.isCancelled else { return }
            let alreadyDenied = settings.authorizationStatus == .denied
            if requestPermission && settings.authorizationStatus == .notDetermined {
                do { _ = try await center.requestAuthorization(options: [.alert, .sound]) }
                catch {
                    if !Task.isCancelled { report(.failed) }
                    return
                }
                settings = await center.notificationSettings()
                guard !Task.isCancelled else { return }
            }
            authorized = [.authorized, .provisional, .ephemeral].contains(settings.authorizationStatus)
            guard authorized else {
                report(settings.authorizationStatus == .denied ? .blocked : .failed)
                if requestPermission && alreadyDenied { openSettings() }
                return
            }
            guard registrationTimeout == nil else { return }
            // Without connectivity iOS may defer both callbacks. Release the switch for another attempt.
            registrationTimeout = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(20)) } catch { return }
                self?.report(.failed)
            }
            UIApplication.shared.registerForRemoteNotifications()
        }
    }

    private func cancelRegistration() {
        registrationTimeout?.cancel()
        registrationTimeout = nil
    }

    private func report(_ device: PushDevice) {
        cancelRegistration()
        if device == .failed { enabling = false }
        guard let owner else { return }
        navigation?.sendPush(.pushDevice(owner, device))
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken token: Data) {
        guard authorized, let owner, enabling || session[owner.account] == true else { return }
        let entitlement = Bundle.main.object(forInfoDictionaryKey: "APSEnvironment") as? String
        report(PushDevice(token: token, entitlement: entitlement))
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        guard registrationTimeout != nil else { return }
        let failure = error as NSError
        Logger().error("APNs registration failed: \(failure.domain, privacy: .public) \(failure.code)")
        report(.failed)
    }

    private func openPending() {
        guard let (owner, path) = session.takePending() else { return }
        navigation?.sendPush(.openPush(owner, path))
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                             withCompletionHandler completion: @escaping () -> Void) {
        let target = PushTarget(response.notification.request.content.userInfo)
        let date = response.notification.date
        let opened = response.actionIdentifier == UNNotificationDefaultActionIdentifier
        Task { @MainActor in
            defer { completion() }
            guard opened, let target else { return }
            session.enqueue(target, deliveredAt: date)
            openPending()
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                             withCompletionHandler completion: @escaping (UNNotificationPresentationOptions) -> Void) {
        let target = PushTarget(notification.request.content.userInfo)
        let date = notification.date
        Task { @MainActor in
            guard let target, session.accepts(deliveredAt: date),
                  target.shouldPresent(over: navigation?.visibleChat) else { completion([]); return }
            completion([.banner, .list, .sound])
        }
    }
}
