import Darwin
import Foundation

/// A JSON file that only its owner can read, written whole or not at all.
struct PrivateFile<Value: Codable> {
    let url: URL

    func load() -> Value? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Value.self, from: data)
    }

    func save(_ value: Value) throws {
        let folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let staging = folder.appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString)")
        guard FileManager.default.createFile(atPath: staging.path, contents: try JSONEncoder().encode(value),
                                             attributes: [.posixPermissions: 0o600]),
              Darwin.rename(staging.path, url.path) == 0 else {
            Darwin.unlink(staging.path)
            throw CocoaError(.fileWriteUnknown)
        }
    }
}
