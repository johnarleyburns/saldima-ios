// SPDX-License-Identifier: AGPL-3.0-only
import Testing

import SaldimaClient

@Suite("Server")
struct SaldimaServerTests {
    @Test("MCP is the only interface")
    func address() {
        #expect(SaldimaServer.mcp.absoluteString == "https://mcp.saldima.com/mcp")
    }
}
