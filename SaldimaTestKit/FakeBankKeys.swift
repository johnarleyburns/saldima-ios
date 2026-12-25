// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaCore
import SaldimaPresentation

public actor FakeBankKeys: BankKeys {
    public private(set) var addresses: [Guid: String] = [:]

    public init() {}

    public func keep(_ address: String, for connection: Guid) { addresses[connection] = address }
    public func address(for connection: Guid) -> String? { addresses[connection] }
    public func forget(_ connection: Guid) { addresses[connection] = nil }
    public func forgetAll() { addresses = [:] }
}
