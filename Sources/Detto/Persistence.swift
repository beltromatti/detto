import Foundation

struct Transcript: Codable, Equatable, Identifiable {
    var id = UUID()
    var created = Date()
    var text: String
    var original: String
    var bundle: String
    var app: String
    var seconds: Double
}

struct LibraryState: Codable {
    var rules: [DictionaryRule] = []
    var history: [Transcript] = []
    var styles: [String: WritingStyle] = [:]
    var briefs: [String: String]? = nil
}

struct LocalLibrary {
    let file: URL = URL.applicationSupportDirectory.appending(path: "Detto/library.json")

    func load() throws -> LibraryState {
        guard FileManager.default.fileExists(atPath: file.path) else { return LibraryState() }
        return try JSONDecoder().decode(LibraryState.self, from: Data(contentsOf: file))
    }

    func save(_ library: LibraryState) throws {
        let folder = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        var mutableFolder = folder
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? mutableFolder.setResourceValues(values)
        try JSONEncoder().encode(library).write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}
