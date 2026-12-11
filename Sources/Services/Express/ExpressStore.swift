import Foundation

enum ExpressCredentialStore {
    private static func keychainKey(for platform: ExpressPlatform) -> String {
        "express_cred_\(platform.rawValue.lowercased())"
    }

    static func load(_ platform: ExpressPlatform) -> ExpressCredential? {
        let raw = KeychainStore.load(forKey: keychainKey(for: platform))
        guard !raw.isEmpty, let data = raw.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(ExpressCredential.self, from: data)
    }

    static func loadAll() -> [ExpressPlatform: ExpressCredential] {
        var out: [ExpressPlatform: ExpressCredential] = [:]
        for p in ExpressPlatform.allCases {
            if let c = load(p) { out[p] = c }
        }
        return out
    }

    static func save(_ cred: ExpressCredential) {
        if let data = try? JSONEncoder().encode(cred),
           let str = String(data: data, encoding: .utf8) {
            KeychainStore.save(str, forKey: keychainKey(for: cred.platform))
        }
    }

    static func clear(_ platform: ExpressPlatform) {
        KeychainStore.delete(forKey: keychainKey(for: platform))
    }

    static func loadCache() -> ExpressDiskCache {
        JSONFileStore.load(ExpressDiskCache.self, fileName: "express_cache.json", defaultValue: ExpressDiskCache())
    }

    static func saveCache(_ cache: ExpressDiskCache) {
        JSONFileStore.save(cache, fileName: "express_cache.json")
    }
}

/// URLSession delegate that suppresses automatic HTTP redirects so we can capture Set-Cookie on every hop.
final class NoRedirectSessionDelegate: NSObject, URLSessionTaskDelegate {
    static let shared = NoRedirectSessionDelegate()

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

/// Shared flat cookie store matching Android's TaobaoCookieStore / Set-Cookie parsing.
final class FlatCookieStore {
    private(set) var cookies: [String: String] = [:]

    init(header: String = "") {
        merge(header: header)
    }

    func merge(header: String) {
        for part in header.split(separator: ";") {
            let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let eq = trimmed.firstIndex(of: "=") else { continue }
            let k = String(trimmed[..<eq]).trimmingCharacters(in: .whitespaces)
            let v = String(trimmed[trimmed.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
            if k.isEmpty { continue }
            if v.isEmpty || v.lowercased() == "deleted" {
                cookies.removeValue(forKey: k)
            } else {
                cookies[k] = v
            }
        }
    }

    func absorb(response: HTTPURLResponse) {
        // Parse Set-Cookie headers robustly even when Foundation joins multiple Set-Cookie headers
        let setCookies = Self.extractSetCookiePairs(from: response)
        for (k, v) in setCookies {
            if v.isEmpty || v.lowercased() == "deleted" {
                cookies.removeValue(forKey: k)
            } else {
                cookies[k] = v
            }
        }
    }

    func header() -> String {
        cookies.map { "\($0.key)=\($0.value)" }.joined(separator: "; ")
    }

    subscript(_ key: String) -> String? {
        get { cookies[key] }
        set {
            if let nv = newValue, !nv.isEmpty, nv.lowercased() != "deleted" {
                cookies[key] = nv
            } else {
                cookies.removeValue(forKey: key)
            }
        }
    }

    static func extractSetCookiePairs(from response: HTTPURLResponse) -> [(String, String)] {
        if let url = response.url {
            let parsed = HTTPCookie.cookies(withResponseHeaderFields: Self.stringHeaders(response), for: url)
            if !parsed.isEmpty {
                return parsed.map { ($0.name, $0.value) }
            }
        }
        var out: [(String, String)] = []
        for (k, v) in response.allHeaderFields {
            guard String(describing: k).lowercased() == "set-cookie" else { continue }
            let raw = String(describing: v)
            // Split cookies carefully (comma not inside Expires=Day, DD ...)
            let parts = raw.replacingOccurrences(
                of: #"(Expires|expires)=[^;]+"#,
                with: "",
                options: .regularExpression
            ).components(separatedBy: ",")
            for piece in parts {
                let firstSeg = piece.components(separatedBy: ";").first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard let eq = firstSeg.firstIndex(of: "=") else { continue }
                let ck = String(firstSeg[..<eq]).trimmingCharacters(in: .whitespaces)
                let cv = String(firstSeg[firstSeg.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
                if !ck.isEmpty { out.append((ck, cv)) }
            }
        }
        return out
    }

    private static func stringHeaders(_ response: HTTPURLResponse) -> [String: String] {
        var res: [String: String] = [:]
        for (k, v) in response.allHeaderFields {
            res[String(describing: k)] = String(describing: v)
        }
        return res
    }
}

enum ExpressFormEncoding {
    private static let allowed: CharacterSet = {
        var s = CharacterSet.alphanumerics
        s.insert(charactersIn: "-._~")
        return s
    }()

    static func encode(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    static func body(_ pairs: [(String, String)]) -> Data {
        let str = pairs.map { "\(encode($0.0))=\(encode($0.1))" }.joined(separator: "&")
        return Data(str.utf8)
    }
}
