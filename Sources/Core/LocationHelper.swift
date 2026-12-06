import Foundation
import CoreLocation

final class LocationHelper: NSObject, CLLocationManagerDelegate {
    static let shared = LocationHelper()

    private let manager = CLLocationManager()
    private var continuation: CheckedContinuation<CLLocation?, Never>?

    private override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    func fetchOneShotLocation() async -> CLLocation? {
        let status = manager.authorizationStatus
        if status == .denied || status == .restricted {
            return nil
        }
        if status == .notDetermined {
            manager.requestWhenInUseAuthorization()
            try? await Task.sleep(nanoseconds: 600_000_000)
        }
        if let cached = manager.location, abs(cached.timestamp.timeIntervalSinceNow) < 300 {
            return cached
        }
        return await withCheckedContinuation { cont in
            self.continuation = cont
            self.manager.requestLocation()
            DispatchQueue.main.asyncAfter(deadline: .now() + 6.0) { [weak self] in
                if let pending = self?.continuation {
                    self?.continuation = nil
                    pending.resume(returning: nil)
                }
            }
        }
    }

    func reverseGeocode(_ location: CLLocation) async -> String? {
        let geocoder = CLGeocoder()
        do {
            let placemarks = try await geocoder.reverseGeocodeLocation(location)
            if let p = placemarks.first {
                let parts = [p.subLocality, p.locality].compactMap { $0 }.filter { !$0.isEmpty }
                return parts.first ?? p.administrativeArea
            }
        } catch {}
        return nil
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        if let pending = continuation {
            continuation = nil
            pending.resume(returning: locations.last)
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        if let pending = continuation {
            continuation = nil
            pending.resume(returning: nil)
        }
    }
}
