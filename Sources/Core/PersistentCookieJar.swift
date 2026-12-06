import Foundation

struct StoredCookie: Codable, Hashable {
    var name: String
    var value: String
    var domain: String
    var path: String
    var expiresAt: TimeInterval?
    var secure: Bool
    var httpOnly: Bool
    var hostOnly: Bool
}

/// Cross-subdomain persistent HTTP cookie jar.
/// Supports `forceRootPath` (essential for URP `/img/captcha.jpg` issuing JSESSIONID without Path).
final class PersistentCookieJar {
    private let fileURL: URL
    private let forceRootPath: Bool
    private let lock = NSLock()
    private var cookies: [StoredCookie] = []

    init(filename: String, forceRootPath: Bool = false) {
        self.forceRootPath = forceRootPath
        let dir = AppDirectories.cookiesDir
        self.fileURL = dir.appendingPathComponent(filename)
        loadFromDisk()
    }

    func store(from response: HTTPURLResponse, url: URL) {
        guard let allHeaders = response.allHeaderFields as? [String: String] else { return }
        let parsed = HTTPCookie.cookies(withResponseHeaderFields: allHeaders, for: url)
        guard !parsed.isEmpty else { return }
        let host = (url.host ?? "").lowercased()

        lock.lock()
        for c in parsed {
            let rawDomain = c.domain.lowercased()
            let domain = rawDomain.hasPrefix(".") ? String(rawDomain.dropFirst()) : rawDomain
            let hostOnly = !rawDomain.hasPrefix(".") && domain == host
            let path = forceRootPath ? "/" : (c.path.isEmpty ? "/" : c.path)
            let expires = c.expiresDate?.timeIntervalSince1970

            // Remove matching cookie
            cookies.removeAll { $0.name == c.name && $0.domain == domain && $0.path == path }
            // Drop immediately expired cookies
            if let exp = expires, exp <= Date().timeIntervalSince1970 {
                continue
            }
            cookies.append(StoredCookie(
                name: c.name,
                value: c.value,
                domain: domain,
                path: path,
                expiresAt: expires,
                secure: c.isSecure,
                httpOnly: c.isHTTPOnly,
                hostOnly: hostOnly
            ))
        }
        saveLocked()
        lock.unlock()
    }

    func cookieHeader(for url: URL) -> String? {
        let host = (url.host ?? "").lowercased()
        let path = url.path.isEmpty ? "/" : url.path
        let isHTTPS = (url.scheme ?? "").lowercased() == "https"
        let now = Date().timeIntervalSince1970

        lock.lock()
        cookies.removeAll { if let exp = $0.expiresAt { return exp <= now }; return false }
        let matched = cookies.filter { c in
            if c.secure && !isHTTPS { return false }
            let domainMatch: Bool
            if c.hostOnly {
                domainMatch = (host == c.domain)
            } else {
                domainMatch = (host == c.domain || host.hasSuffix("." + c.domain))
            }
            guard domainMatch else { return false }
            if forceRootPath { return true }
            return path == c.path || path.hasPrefix(c.path.hasSuffix("/") ? c.path : c.path + "/") || c.path == "/"
        }
        lock.unlock()

        guard !matched.isEmpty else { return nil }
        // Deduplicate by name, keeping most specific path/latest
        var map: [String: String] = [:]
        var order: [String] = []
        for c in matched {
            if map[c.name] == nil { order.append(c.name) }
            map[c.name] = c.value
        }
        return order.map { "\($0)=\(map[$0] ?? "")" }.joined(separator: "; ")
    }

    func allHTTPCookies() -> [HTTPCookie] {
        lock.lock()
        let snapshot = cookies
        lock.unlock()
        return snapshot.compactMap { c in
            var props: [HTTPCookiePropertyKey: Any] = [
                .name: c.name,
                .value: c.value,
                .domain: c.hostOnly ? c.domain : "." + c.domain,
                .path: c.path
            ]
            if let exp = c.expiresAt {
                props[.expires] = Date(timeIntervalSince1970: exp)
            }
            if c.secure {
                props[.secure] = "TRUE"
            }
            return HTTPCookie(properties: props)
        }
    }

    func allCookies() -> [StoredCookie] {
        lock.lock()
        defer { lock.unlock() }
        return cookies
    }

    func clear() {
        lock.lock()
        cookies.removeAll()
        try? FileManager.default.removeItem(at: fileURL)
        lock.unlock()
    }

    private func loadFromDisk() {
        guard let data = try? Data(contentsOf: fileURL),
              let loaded = try? JSONDecoder().decode([StoredCookie].self, from: data) else {
            return
        }
        let now = Date().timeIntervalSince1970
        self.cookies = loaded.compactMap { c in
            if let exp = c.expiresAt, exp <= now { return nil }
            var copy = c
            if forceRootPath { copy.path = "/" }
            return copy
        }
    }

    private func saveLocked() {
        if let data = try? JSONEncoder().encode(cookies) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}

/// URLSession delegate that allows custom redirect suppression and school self-signed TLS certs.
final class PermissiveSessionDelegate: NSObject, URLSessionTaskDelegate, URLSessionDelegate {
    let allowRedirects: Bool
    let cookieJar: PersistentCookieJar?

    init(allowRedirects: Bool = true, cookieJar: PersistentCookieJar? = nil) {
        self.allowRedirects = allowRedirects
        self.cookieJar = cookieJar
    }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           let trust = challenge.protectionSpace.serverTrust {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            completionHandler(.performDefaultHandling, nil)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        if let url = response.url {
            cookieJar?.store(from: response, url: url)
        }
        if allowRedirects {
            var next = request
            if let nextURL = next.url, let header = cookieJar?.cookieHeader(for: nextURL) {
                next.setValue(header, forHTTPHeaderField: "Cookie")
            }
            completionHandler(next)
        } else {
            completionHandler(nil)
        }
    }
}

/// Helper for building URLSession requests with a PersistentCookieJar.
enum HTTPHelper {
    static func send(
        _ request: URLRequest,
        jar: PersistentCookieJar? = nil,
        allowRedirects: Bool = true,
        timeout: TimeInterval = 25
    ) async throws -> (Data, HTTPURLResponse) {
        var req = request
        req.timeoutInterval = timeout
        if let url = req.url, let cookieHeader = jar?.cookieHeader(for: url) {
            req.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
        }
        let cfg = URLSessionConfiguration.ephemeral
        cfg.httpShouldSetCookies = false
        cfg.httpCookieAcceptPolicy = .never
        cfg.timeoutIntervalForRequest = timeout
        cfg.timeoutIntervalForResource = max(timeout, 35)
        let delegate = PermissiveSessionDelegate(allowRedirects: allowRedirects, cookieJar: jar)
        let session = URLSession(configuration: cfg, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        if let url = http.url ?? req.url {
            jar?.store(from: http, url: url)
        }
        return (data, http)
    }

    static func formEncode(_ pairs: [(String, String)]) -> Data {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._* ")
        let encoded = pairs.map { key, val in
            let k = (key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key).replacingOccurrences(of: " ", with: "+")
            let v = (val.addingPercentEncoding(withAllowedCharacters: allowed) ?? val).replacingOccurrences(of: " ", with: "+")
            return "\(k)=\(v)"
        }.joined(separator: "&")
        return Data(encoded.utf8)
    }
}
