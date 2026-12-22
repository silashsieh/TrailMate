import Darwin
import Foundation
import Synchronization

// Writes whole lines to stdout, one at a time, whichever thread they come from.
enum StandardOutput {
    private static let turn = Mutex(())

    @Sendable static func write(_ line: String) {
        turn.withLock { _ in
            do {
                try FileHandle.standardOutput.write(contentsOf: Data((line + "\n").utf8))
            } catch {
                // The reader is gone, so nothing further can be reported and
                // commands still waiting have nobody behind them. Not exit():
                // the main thread is blocked reading stdin.
                _exit(EXIT_SUCCESS)
            }
        }
    }
}
