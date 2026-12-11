import Foundation

struct WorkspaceWindowLayoutFile: Codable, Equatable {
    typealias FramesByDisplay = [String: [String: CGRect]]

    struct Layouts: Codable, Equatable {
        var beforeMove: FramesByDisplay = [:]
        var reconnect: FramesByDisplay = [:]
    }

    var profiles: [UUID: Layouts] = [:]

    static var url: URL {
        ConfigSerializer.configDirectory.appendingPathComponent("monitor-move-layouts.json")
    }

    static func load(from url: URL) throws -> Self {
        guard FileManager.default.fileExists(atPath: url.path) else { return Self() }
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }

    func save(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }
}
