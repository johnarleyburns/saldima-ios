// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// What the server really answered, recorded by the web repo.
public struct RecordedReply: Sendable {
    public let tool: String
    public let isError: Bool
    public let json: Data
}

public enum ContractFixtures {
    public struct BadFixture: Error {}

    /// `swift test` runs from the package root.
    public static func data(_ name: String) throws -> Data {
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        return try Data(contentsOf: root.appendingPathComponent("Fixtures/companion/\(name).json"))
    }

    public static func replies() throws -> [RecordedReply] {
        let file = try JSONSerialization.jsonObject(with: data("replies")) as? [String: Any]
        guard let rows = file?["replies"] as? [[String: Any]] else { throw BadFixture() }
        return try rows.map { row in
            guard let tool = row["tool"] as? String, let content = row["structuredContent"] else {
                throw BadFixture()
            }
            return RecordedReply(
                tool: tool,
                isError: row["isError"] as? Bool ?? false,
                json: try JSONSerialization.data(withJSONObject: content)
            )
        }
    }

    /// The first good reply a tool gave.
    public static func reply(_ tool: String) throws -> Data {
        guard let reply = try replies().first(where: { $0.tool == tool && !$0.isError }) else {
            throw BadFixture()
        }
        return reply.json
    }
}
