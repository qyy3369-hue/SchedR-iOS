import Foundation

enum WeatherService {
    static func fetchWeather(settings: AppSettings) async -> WeatherNow? {
        var lat = settings.weatherLat
        var lon = settings.weatherLon
        var placeName = settings.weatherCity

        if settings.weatherUseGPS, let loc = await LocationHelper.shared.fetchOneShotLocation() {
            lat = loc.coordinate.latitude
            lon = loc.coordinate.longitude
            if let city = await LocationHelper.shared.reverseGeocode(loc), !city.isEmpty {
                placeName = city
            }
        }
        guard lat != 0 || lon != 0 else { return nil }

        let urlStr = "https://api.open-meteo.com/v1/forecast?latitude=\(lat)&longitude=\(lon)&current=temperature_2m,weather_code&minutely_15=precipitation&forecast_minutely_15=8&timezone=auto"
        guard let url = URL(string: urlStr) else { return nil }
        guard let (data, http) = try? await HTTPHelper.send(URLRequest(url: url), timeout: 8),
              http.statusCode == 200,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let current = root["current"] as? [String: Any] else {
            return nil
        }

        let temp = (current["temperature_2m"] as? Double) ?? 0
        let code = (current["weather_code"] as? Int) ?? 0
        let (emoji, desc) = weatherCodeText(code)

        var advice = ""
        if let m15 = root["minutely_15"] as? [String: Any],
           let prec = m15["precipitation"] as? [Double] {
            if let idx = prec.prefix(8).firstIndex(where: { $0 > 0.05 }) {
                advice = idx == 0 ? "记得带伞" : "约\(idx * 15)分钟后有雨"
            }
        }

        let tempInt = Int(temp.rounded())
        let line = advice.isEmpty
            ? "\(emoji) \(tempInt)° · \(desc)"
            : "\(emoji) \(tempInt)° · \(desc) · \(advice)"

        return WeatherNow(emoji: emoji, line: line, placeName: placeName, temperature: temp)
    }

    private static func weatherCodeText(_ code: Int) -> (String, String) {
        switch code {
        case 0: return ("☀️", "晴")
        case 1: return ("🌤️", "晴间多云")
        case 2: return ("⛅", "多云")
        case 3: return ("☁️", "阴")
        case 45, 48: return ("🌫️", "雾")
        case 51...57: return ("🌦️", "毛毛雨")
        case 61...67, 80...82: return ("🌧️", "雨")
        case 71...77, 85...86: return ("❄️", "雪")
        case 95...99: return ("⛈️", "雷雨")
        default: return ("⛅", "多云")
        }
    }
}

enum HolidayService {
    static func fetchYear(_ year: Int) async -> [HolidayDay] {
        let cacheName = "holidays_\(year).json"
        let cached = JSONFileStore.load([HolidayDay].self, fileName: cacheName, defaultValue: [])
        guard let url = URL(string: "https://timor.tech/api/holiday/year/\(year)") else { return cached }
        var req = URLRequest(url: url)
        req.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")

        guard let (data, http) = try? await HTTPHelper.send(req, timeout: 12),
              http.statusCode == 200,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (obj["code"] as? Int) == 0,
              let hols = obj["holiday"] as? [String: [String: Any]] else {
            return cached
        }

        var result: [HolidayDay] = []
        for (_, item) in hols {
            guard let date = item["date"] as? String, !date.isEmpty else { continue }
            let name = (item["name"] as? String) ?? ""
            let off = (item["holiday"] as? Bool) ?? true
            result.append(HolidayDay(date: date, name: name, off: off))
        }
        result.sort { $0.date < $1.date }
        if !result.isEmpty {
            JSONFileStore.save(result, fileName: cacheName)
        }
        return result.isEmpty ? cached : result
    }
}
