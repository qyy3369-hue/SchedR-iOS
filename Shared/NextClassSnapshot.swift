import Foundation

struct WidgetClass: Codable, Equatable {
    let name: String
    let place: String
    let startsAt: Date
}

struct NextClassSnapshot: Codable, Equatable {
    static let widgetKind = "SchedRNextClass"
    static let launchURL = URL(string: "schedrios://schedule")!

    let classes: [WidgetClass]

    static func storageURL() -> URL? { WidgetStorage.url(for: "next-class.json") }

    static func read(from url: URL? = storageURL()) -> Self? {
        WidgetStorage.read(Self.self, at: url)
    }

    func nextClass(at date: Date) -> WidgetClass? {
        classes.first { $0.startsAt > date }
    }

    func upcomingTransitions(after date: Date) -> [Date] {
        Array(Set(classes.map(\.startsAt).filter { $0 > date }).sorted().prefix(12))
    }
}
