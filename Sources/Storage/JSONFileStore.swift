import Foundation

enum AppDirectories {
    static var root: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("SchedR", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static var cookiesDir: URL {
        let dir = root.appendingPathComponent("cookies", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static var backupsDir: URL {
        let dir = root.appendingPathComponent("backups", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static var notesImagesDir: URL {
        let dir = root.appendingPathComponent("notes_images", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
}

enum JSONFileStore {
    static func load<T: Decodable>(_ type: T.Type, fileName: String, defaultValue: T) -> T {
        let url = AppDirectories.root.appendingPathComponent(fileName)
        guard let data = try? Data(contentsOf: url) else { return defaultValue }
        return (try? JSONDecoder().decode(T.self, from: data)) ?? defaultValue
    }

    static func loadOptional<T: Decodable>(_ type: T.Type, fileName: String) -> T? {
        let url = AppDirectories.root.appendingPathComponent(fileName)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    static func save<T: Encodable>(_ value: T, fileName: String) {
        let url = AppDirectories.root.appendingPathComponent(fileName)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        if let data = try? encoder.encode(value) {
            try? data.write(to: url, options: .atomic)
        }
    }

    static func delete(fileName: String) {
        let url = AppDirectories.root.appendingPathComponent(fileName)
        try? FileManager.default.removeItem(at: url)
    }
}
