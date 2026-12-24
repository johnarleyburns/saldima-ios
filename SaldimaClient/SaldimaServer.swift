// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// The one server this app talks to, and the one way in.
public enum SaldimaServer {
    public static let origin = URL(string: "https://mcp.saldima.com")!
    public static let mcp = origin.appendingPathComponent("mcp")
}
