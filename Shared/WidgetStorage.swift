import Foundation

enum WidgetStorage {
    private static let appGroup = "group.com.schedule.rachelding.ios.timetable"
    private static let appID = "com.schedule.rachelding.ios"

    static func url(for filename: String, bundle: Bundle = .main) -> URL? {
        let bundleURL = bundle.bundleURL
        let appBundle = bundleURL.pathExtension == "appex"
            ? Bundle(url: bundleURL.deletingLastPathComponent().deletingLastPathComponent()) ?? bundle
            : bundle
        let signedGroups = [appBundle, bundle].flatMap {
            $0.object(forInfoDictionaryKey: "ALTAppGroups") as? [String] ?? []
        }
        let identifiers = groupIdentifiers(appBundleID: appBundle.bundleIdentifier, signedGroups: signedGroups)
        for identifier in identifiers {
            if let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier) {
                return container.appendingPathComponent(filename)
            }
        }
        return nil
    }

    static func groupIdentifiers(appBundleID: String?, signedGroups: [String]) -> [String] {
        var identifiers = signedGroups.filter { $0 == appGroup || $0.hasPrefix(appGroup + ".") }
        if let appBundleID, appBundleID.hasPrefix(appID + ".") {
            // SideStore appends the same team identifier to the app and its group.
            let team = appBundleID.dropFirst(appID.count + 1)
            if team.count == 10, team.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) }) {
                identifiers.append(appGroup + "." + team)
            }
        }
        identifiers.append(appGroup)
        var seen = Set<String>()
        return identifiers.filter { seen.insert($0).inserted }
    }

    static func read<Value: Decodable>(_ type: Value.Type, at url: URL?) -> Value? {
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    static func write<Value: Codable & Equatable>(_ value: Value, to url: URL?) throws -> Bool {
        guard let url, read(Value.self, at: url) != value else { return false }
        try JSONEncoder().encode(value).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        return true
    }
}
