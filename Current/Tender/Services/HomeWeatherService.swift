import CoreLocation
import Foundation
import Observation

/// Weather for Home. Asks for an approximate location only while the app is open, sends it only
/// to the National Weather Service, and saves nothing on the device.
@MainActor @Observable
final class HomeWeatherService: NSObject {
    enum Status: Equatable { case needsPermission, off, loading, ready, failed, unsupported }
    private(set) var status = Status.off
    private(set) var weather: HomeWeather?

    @ObservationIgnored private let manager = CLLocationManager()
    @ObservationIgnored private var lastAttempt = Date.distantPast
    @ObservationIgnored private var busy = false
    // No disk cache, because the addresses contain coordinates.
    @ObservationIgnored private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "App"
        configuration.httpAdditionalHeaders = ["User-Agent": name.filter(\.isASCII) + " iOS", "Accept": "application/geo+json"]
        return URLSession(configuration: configuration)
    }()
    private static let refreshAfter: TimeInterval = 30 * 60
    private static let retryAfter: TimeInterval = 5 * 60
    /// UI tests stay off the network unless they ask for weather.
    private static let enabled: Bool = {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        return !arguments.contains("--test-accounts") && !arguments.contains("--ui-testing") || arguments.contains("--live-weather")
        #else
        return true
        #endif
    }()

    override init() {
        super.init()
        guard Self.enabled else { return }
        manager.desiredAccuracy = kCLLocationAccuracyReduced
        manager.delegate = self
    }

    func requestPermission() { manager.requestWhenInUseAuthorization() }

    #if DEBUG && targetEnvironment(simulator)
    /// Each copy of this service names a new made-up city, so a test can see if one outlives its account.
    private static var madeUpCities = 0
    private func useMadeUpWeather(at now: Date) {
        guard weather == nil else { return }
        Self.madeUpCities += 1
        let start = Calendar.current.startOfDay(for: now)
        weather = HomeWeather(place: "Test City \(Self.madeUpCities)", hours: [.init(startTime: start, endTime: start.addingTimeInterval(2 * 86_400), isDaytime: true, temperature: 61, temperatureUnit: "F", probabilityOfPrecipitation: nil, windSpeed: "5 mph", windDirection: nil, shortForecast: "Sunny")], fetchedAt: now)
        status = .ready
    }
    #endif

    func refresh(now: Date = Date(), force: Bool = false) {
        #if DEBUG && targetEnvironment(simulator)
        if TestAccounts.isOn { useMadeUpWeather(at: now); return }
        #endif
        guard Self.enabled else { return }
        switch manager.authorizationStatus {
        case .notDetermined: status = .needsPermission
        case .authorizedWhenInUse, .authorizedAlways:
            let current = weather?.hour(at: now) != nil
            if !current { weather = nil }
            if current, let weather, now.timeIntervalSince(weather.fetchedAt) < Self.refreshAfter { status = .ready; return }
            guard !busy, force || abs(now.timeIntervalSince(lastAttempt)) > Self.retryAfter else {
                if !busy && !current && status == .ready { status = .failed }
                return
            }
            busy = true; lastAttempt = now
            // Quiet retries keep the last message instead of flashing "Checking".
            if !current && (force || (status != .failed && status != .unsupported)) { status = .loading }
            manager.requestLocation()
        default: weather = nil; status = .off
        }
    }

    private func load(_ coordinate: CLLocationCoordinate2D) async {
        defer { busy = false }
        do {
            guard let url = WeatherGov.pointURL(latitude: coordinate.latitude, longitude: coordinate.longitude) else { throw URLError(.badURL) }
            let (pointData, pointResponse) = try await session.data(from: url)
            if (pointResponse as? HTTPURLResponse)?.statusCode == 404 { weather = nil; status = .unsupported; return }
            try Self.check(pointResponse)
            let point = try WeatherGov.point(pointData)
            let (data, response) = try await session.data(from: point.properties.forecastHourly)
            try Self.check(response)
            let loaded = try WeatherGov.weather(data, place: point.properties.relativeLocation?.properties.city, fetchedAt: Date())
            // Permission may have been turned off while this was loading.
            guard [.authorizedWhenInUse, .authorizedAlways].contains(manager.authorizationStatus) else { return }
            weather = loaded
            status = loaded.hour(at: Date()) == nil ? .failed : .ready
        } catch { fail() }
    }
    private static func check(_ response: URLResponse) throws {
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
    }
    /// A forecast that still covers this hour stays on screen.
    private func fail() {
        busy = false
        guard status != .off else { return }
        status = weather?.hour(at: Date()) == nil ? .failed : .ready
    }
}

// Core Location calls back on the main thread, where the manager was made.
extension HomeWeatherService: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated { refresh(force: true) }
    }
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let coordinate = locations.last?.coordinate
        MainActor.assumeIsolated {
            if let coordinate { Task { await load(coordinate) } } else { fail() }
        }
    }
    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        MainActor.assumeIsolated { fail() }
    }
}
