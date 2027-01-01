// SPDX-License-Identifier: AGPL-3.0-only
import Dispatch
import Foundation
import Synchronization

/// Does the work on a thread with a large stack and waits for it. What is deeply nested in a report file needs more
/// than the half megabyte that the threads of Swift's tasks have on a phone, and too little would end the app.
enum DeepStack {
    private final class Answer<Value: Sendable>: Sendable {
        let result = Mutex<Result<Value, any Error>?>(nil)
    }

    static func run<Value: Sendable>(_ work: @escaping @Sendable () throws -> Value) throws -> Value {
        let answer = Answer<Value>(), done = DispatchSemaphore(value: 0)
        let thread = Thread {
            let result = Result { try work() }
            answer.result.withLock { $0 = result }
            done.signal()
        }
        thread.stackSize = 16 << 20
        thread.start()
        done.wait()
        guard let result = answer.result.withLock({ $0 }) else { throw CancellationError() }
        return try result.get()
    }
}
