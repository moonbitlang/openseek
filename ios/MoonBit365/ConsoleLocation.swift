import CoreLocation
import Foundation
import WebKit

enum ConsoleLocationAccuracy: String {
    case approximate
    case precise
}

struct ConsoleLocationPlace: Codable, Equatable, Sendable {
    var country: String?
    var province: String?
    var city: String?
    var district: String?
    var street: String?
    var neighborhood: String?
    var formattedAddress: String?

    enum CodingKeys: String, CodingKey {
        case country, province, city, district, street, neighborhood
        case formattedAddress = "formatted_address"
    }

    var isEmpty: Bool {
        [country, province, city, district, street, neighborhood, formattedAddress]
            .allSatisfy { ($0?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) }
    }

    static func from(
        country: String?,
        province: String?,
        city: String?,
        district: String?,
        street: String?,
        neighborhood: String?
    ) -> ConsoleLocationPlace? {
        func clean(_ value: String?) -> String? {
            let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return trimmed.isEmpty ? nil : trimmed
        }
        let country = clean(country)
        let province = clean(province)
        let city = clean(city)
        let district = clean(district)
        let street = clean(street)
        let neighborhood = clean(neighborhood)

        var parts: [String] = []
        for candidate in [province, city, district, street, neighborhood] {
            guard let candidate, !parts.contains(candidate) else { continue }
            parts.append(candidate)
        }
        let hasCjk = parts.contains { part in
            part.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
        }
        let formatted = parts.isEmpty ? country : parts.joined(separator: hasCjk ? "" : ", ")
        let place = ConsoleLocationPlace(
            country: country,
            province: province,
            city: city,
            district: district,
            street: street,
            neighborhood: neighborhood,
            formattedAddress: formatted
        )
        return place.isEmpty ? nil : place
    }
}

struct ConsoleLocationReply: Codable, Equatable, Sendable {
    var status: String
    var latitude: Double?
    var longitude: Double?
    var coordinateSystem: String?
    var accuracyMeters: Double?
    var capturedAt: String?
    var place: ConsoleLocationPlace?
    var canOpenSettings: Bool?
    var message: String?

    enum CodingKeys: String, CodingKey {
        case status, latitude, longitude, place, message
        case coordinateSystem = "coordinate_system"
        case accuracyMeters = "accuracy_meters"
        case capturedAt = "captured_at"
        case canOpenSettings = "can_open_settings"
    }

    static func ok(
        latitude: Double,
        longitude: Double,
        accuracyMeters: Double,
        capturedAt: Date,
        place: ConsoleLocationPlace?
    ) -> ConsoleLocationReply {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return ConsoleLocationReply(
            status: "ok",
            latitude: latitude,
            longitude: longitude,
            coordinateSystem: "WGS84",
            accuracyMeters: accuracyMeters,
            capturedAt: formatter.string(from: capturedAt),
            place: place,
            canOpenSettings: nil,
            message: nil
        )
    }

    static func failure(status: String, canOpenSettings: Bool, message: String) -> ConsoleLocationReply {
        ConsoleLocationReply(
            status: status,
            latitude: nil,
            longitude: nil,
            coordinateSystem: nil,
            accuracyMeters: nil,
            capturedAt: nil,
            place: nil,
            canOpenSettings: canOpenSettings,
            message: message
        )
    }

    func jsonString() -> String {
        guard let data = try? JSONEncoder().encode(self),
              let text = String(data: data, encoding: .utf8) else {
            return "{\"status\":\"unavailable\",\"can_open_settings\":false,\"message\":\"Failed to encode location response.\"}"
        }
        return text
    }
}

@MainActor protocol ConsoleLocationProviding: AnyObject {
    func currentLocation(accuracy: ConsoleLocationAccuracy) async -> ConsoleLocationReply
}

@MainActor final class ConsoleLocation: NSObject, WKScriptMessageHandlerWithReply {
    static let handlerName = "consoleLocation"
    static let bootstrapScript = """
        (() => {
            const isConsole = location.origin === 'https://moonbit365.com' &&
                /^\\/(cloud(?:\\/|$)|device\\/)/.test(location.pathname);
            if (!isConsole) return;
            const handler = window.webkit?.messageHandlers?.consoleLocation;
            if (!handler || typeof handler.postMessage !== 'function') return;
            const send = handler.postMessage.bind(handler);
            Object.defineProperty(window, '__openseekMobileLocation', {
                configurable: false,
                enumerable: false,
                writable: false,
                value: Object.freeze({
                    getCurrent(requestJson) {
                        return send(typeof requestJson === 'string' ? requestJson : JSON.stringify(requestJson ?? {}));
                    }
                })
            });
        })();
        """

    private weak var parent: ConsoleController?
    private weak var web: WKWebView?
    private let provider: ConsoleLocationProviding

    init(provider: ConsoleLocationProviding? = nil) {
        self.provider = provider ?? CoreLocationProvider()
        super.init()
    }

    func attach(to parent: ConsoleController, web: WKWebView) {
        self.parent = parent
        self.web = web
        let scripts = web.configuration.userContentController
        scripts.addScriptMessageHandler(self, contentWorld: .page, name: Self.handlerName)
        scripts.addUserScript(
            WKUserScript(
                source: Self.bootstrapScript,
                injectionTime: .atDocumentStart,
                forMainFrameOnly: true,
                in: .page
            )
        )
    }

    static func parseAccuracy(from raw: Any) -> ConsoleLocationAccuracy {
        guard let text = raw as? String,
              let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let desired = object["desired_accuracy"] as? String,
              let parsed = ConsoleLocationAccuracy(rawValue: desired) else {
            return .precise
        }
        return parsed
    }

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage,
        replyHandler: @escaping (Any?, String?) -> Void
    ) {
        guard message.frameInfo.isMainFrame,
              message.webView === web,
              parent?.awaitingDocumentCommit == false,
              Console.isPage(message.frameInfo.request.url),
              let page = web?.url,
              Console.isPage(page) else {
            let rejected = ConsoleLocationReply.failure(
                status: "unavailable",
                canOpenSettings: false,
                message: "Location is only available to the active console page."
            )
            replyHandler(rejected.jsonString(), nil)
            return
        }
        let accuracy = Self.parseAccuracy(from: message.body)
        Task { @MainActor [weak self] in
            guard let self else {
                let cancelled = ConsoleLocationReply.failure(
                    status: "unavailable",
                    canOpenSettings: false,
                    message: "Location controller was released."
                )
                replyHandler(cancelled.jsonString(), nil)
                return
            }
            let reply = await provider.currentLocation(accuracy: accuracy)
            replyHandler(reply.jsonString(), nil)
        }
    }
}

@MainActor final class CoreLocationProvider: NSObject, CLLocationManagerDelegate, ConsoleLocationProviding {
    private let manager = CLLocationManager()
    private var authorizationWaiters: [CheckedContinuation<CLAuthorizationStatus, Never>] = []
    private var locationWaiter: CheckedContinuation<Result<CLLocation, ConsoleLocationReply>, Never>?
    private var bestCandidate: CLLocation?
    private var targetMeters: CLLocationAccuracy = 100
    private var queueTail: Task<Void, Never>?

    override init() {
        super.init()
        manager.delegate = self
    }

    func currentLocation(accuracy: ConsoleLocationAccuracy) async -> ConsoleLocationReply {
        // Serialize concurrent requests so one CLLocationManager session finishes cleanly before the next starts.
        let previous = queueTail
        let ( gateTask, releaseGate ) = Self.makeGate()
        queueTail = gateTask
        if let previous { await previous.value }
        defer { releaseGate() }

        let servicesEnabled = await Task.detached { CLLocationManager.locationServicesEnabled() }.value
        guard servicesEnabled else {
            return .failure(
                status: "location_disabled",
                canOpenSettings: true,
                message: "Device Location Services are turned off in iOS Settings."
            )
        }

        var status = manager.authorizationStatus
        if status == .notDetermined {
            status = await requestWhenInUseAuthorization()
        }
        switch status {
        case .authorizedWhenInUse, .authorizedAlways:
            break
        case .denied, .restricted:
            return .failure(
                status: "denied",
                canOpenSettings: true,
                message: "Location permission was denied."
            )
        case .notDetermined:
            return .failure(
                status: "denied",
                canOpenSettings: false,
                message: "Location permission prompt was dismissed."
            )
        @unknown default:
            return .failure(
                status: "unavailable",
                canOpenSettings: false,
                message: "Unsupported iOS location authorization state."
            )
        }

        let desiredThreshold: CLLocationAccuracy =
            (manager.accuracyAuthorization == .reducedAccuracy || accuracy == .approximate) ? 10_000 : 500
        let locationResult = await acquireFix(accuracy: accuracy, threshold: desiredThreshold)
        switch locationResult {
        case .failure(let reply):
            return reply
        case .success(let location):
            let place = await reverseGeocode(location)
            return .ok(
                latitude: location.coordinate.latitude,
                longitude: location.coordinate.longitude,
                accuracyMeters: max(0, location.horizontalAccuracy),
                capturedAt: location.timestamp,
                place: place
            )
        }
    }

    private static func makeGate() -> (Task<Void, Never>, () -> Void) {
        var continuation: CheckedContinuation<Void, Never>?
        let task = Task { @MainActor in
            await withCheckedContinuation { cont in
                continuation = cont
            }
        }
        return (task, { continuation?.resume() })
    }

    private func requestWhenInUseAuthorization() async -> CLAuthorizationStatus {
        guard manager.authorizationStatus == .notDetermined else {
            return manager.authorizationStatus
        }
        return await withCheckedContinuation { continuation in
            authorizationWaiters.append(continuation)
            manager.requestWhenInUseAuthorization()
        }
    }

    private func acquireFix(
        accuracy: ConsoleLocationAccuracy,
        threshold: CLLocationAccuracy
    ) async -> Result<CLLocation, ConsoleLocationReply> {
        if let cached = manager.location,
           cached.horizontalAccuracy >= 0,
           abs(cached.timestamp.timeIntervalSinceNow) <= 180,
           cached.horizontalAccuracy <= threshold {
            return .success(cached)
        }

        bestCandidate = nil
        targetMeters = threshold
        manager.desiredAccuracy = accuracy == .approximate
            ? kCLLocationAccuracyHundredMeters
            : kCLLocationAccuracyNearestTenMeters

        return await withCheckedContinuation { continuation in
            locationWaiter = continuation
            manager.startUpdatingLocation()
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(12))
                guard let self, self.locationWaiter != nil else { return }
                if let fallback = self.bestCandidate {
                    self.finishFix(.success(fallback))
                } else {
                    self.finishFix(.failure(.failure(
                        status: "timeout",
                        canOpenSettings: false,
                        message: "Timed out waiting for a GPS or network location fix."
                    )))
                }
            }
        }
    }

    private func finishFix(_ result: Result<CLLocation, ConsoleLocationReply>) {
        guard let waiter = locationWaiter else { return }
        locationWaiter = nil
        bestCandidate = nil
        manager.stopUpdatingLocation()
        waiter.resume(returning: result)
    }

    private func reverseGeocode(_ location: CLLocation) async -> ConsoleLocationPlace? {
        let geocoder = CLGeocoder()
        return await withTaskGroup(of: ConsoleLocationPlace??.self) { group in
            group.addTask {
                guard let placemark = try? await geocoder.reverseGeocodeLocation(
                    location,
                    preferredLocale: Locale.current
                ).first else {
                    return .some(nil)
                }
                let street = [placemark.thoroughfare, placemark.subThoroughfare]
                    .compactMap { $0 }
                    .joined()
                let neighborhood = placemark.areasOfInterest?.first ?? placemark.name
                return .some(ConsoleLocationPlace.from(
                    country: placemark.country,
                    province: placemark.administrativeArea,
                    city: placemark.locality ?? placemark.administrativeArea,
                    district: placemark.subLocality,
                    street: street.isEmpty ? nil : street,
                    neighborhood: neighborhood == street ? nil : neighborhood
                ))
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(3))
                return nil
            }
            for await outcome in group {
                if let resolved = outcome {
                    group.cancelAll()
                    return resolved
                } else {
                    geocoder.cancelGeocode()
                    group.cancelAll()
                    return nil
                }
            }
            return nil
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor [weak self] in
            guard let self, status != .notDetermined else { return }
            let waiters = self.authorizationWaiters
            self.authorizationWaiters.removeAll()
            for waiter in waiters {
                waiter.resume(returning: status)
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        Task { @MainActor [weak self] in
            guard let self, self.locationWaiter != nil else { return }
            for location in locations where location.horizontalAccuracy >= 0 && abs(location.timestamp.timeIntervalSinceNow) <= 120 {
                if let current = self.bestCandidate {
                    if location.horizontalAccuracy < current.horizontalAccuracy {
                        self.bestCandidate = location
                    }
                } else {
                    self.bestCandidate = location
                }
                if location.horizontalAccuracy <= self.targetMeters {
                    self.finishFix(.success(location))
                    return
                }
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor [weak self] in
            guard let self, self.locationWaiter != nil else { return }
            if let clError = error as? CLError {
                switch clError.code {
                case .locationUnknown:
                    return
                case .denied:
                    self.finishFix(.failure(.failure(
                        status: "denied",
                        canOpenSettings: true,
                        message: "Location permission was denied."
                    )))
                    return
                default:
                    break
                }
            }
            if let fallback = self.bestCandidate {
                self.finishFix(.success(fallback))
            } else {
                self.finishFix(.failure(.failure(
                    status: "unavailable",
                    canOpenSettings: false,
                    message: error.localizedDescription
                )))
            }
        }
    }
}

extension ConsoleLocationReply: Error {}
