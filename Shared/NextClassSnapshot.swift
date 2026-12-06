import Foundation

struct WidgetClass: Codable, Equatable {
    let name: String
    let place: String
    let startsAt: Date
}

struct NextClassSnapshot: Codable, Equatable {
    static let widgetKind = "SchedRNextClass"
    static let appGroup = "group.com.schedule.rachelding.ios.timetable"
    static let appID = "com.schedule.rachelding.ios"
    static let launchURL = URL(string: "schedrios://schedule")!

    let classes: [WidgetClass]

    static func storageURL(bundle: Bundle = .main) -> URL? {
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
                return container.appendingPathComponent("next-class.json")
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

    static func read(from url: URL? = storageURL()) -> Self? {
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }

    func nextClass(at date: Date) -> WidgetClass? {
        classes.first { $0.startsAt > date }
    }

    func upcomingTransitions(after date: Date) -> [Date] {
        Array(Set(classes.map(\.startsAt).filter { $0 > date }).sorted().prefix(12))
    }
}
