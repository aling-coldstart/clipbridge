// Tests for the Mac agent's line-streaming helper (mac/Sources/Shell.swift), which
// the watcher uses for its long-lived SSH session. Plain Swift, no XCTest, no network:
//   xcrun swiftc -o shell-tests mac/Sources/Config.swift mac/Sources/Shell.swift tests/shell.tests.swift && ./shell-tests
import Foundation

@main
enum ShellTests {
    static var failures = 0

    static func check(_ name: String, _ passed: Bool) {
        print((passed ? "ok    " : "FAIL  ") + name)
        if !passed { failures += 1 }
    }

    /// Runs `streamLines` on a shell script, giving up after `limit` seconds.
    /// Returns nil when it did not come back in time.
    static func stream(_ script: String, limit: TimeInterval = 8) -> (lines: [String], end: StreamEnd)? {
        let done = DispatchSemaphore(value: 0)
        var lines: [String] = []
        var end = StreamEnd.launchFailed("never ran")
        Thread.detachNewThread {
            end = streamLines("/bin/sh", ["-c", script]) { lines.append($0) }
            done.signal()
        }
        return done.wait(timeout: .now() + limit) == .success ? (lines, end) : nil
    }

    static func isAlive(_ pid: Int32) -> Bool { kill(pid, 0) == 0 }

    static func main() {
        let normal = stream("echo HELLO; echo 'CLIP w123'; exit 3")
        check("a tool that exits delivers its lines", normal?.lines == ["HELLO", "CLIP w123"])
        check("a tool that exits reports its status", normal?.end == .exited(3))

        let windows = stream("printf 'HELLO\\r\\nPING\\r\\n'")
        check("Windows line endings are trimmed", windows?.lines == ["HELLO", "PING"])

        // What an ssh ControlMaster does when its own session is over but it lives on:
        // the output closes, the process stays. `exec` keeps the pid printed first.
        let lingering = stream("echo $$; echo HELLO; exec >&- 2>&-; exec sleep 60")
        check("a tool that closes its output but keeps running does not block forever", lingering != nil)
        check("its lines are still delivered", lingering?.lines.last == "HELLO")
        check("it is reported as stopped", lingering?.end == .stopped)
        if let pid = lingering?.lines.first.flatMap({ Int32($0) }) {
            check("it is no longer running afterwards", !isAlive(pid))
        }

        let ignoresTerm = stream("trap '' TERM; echo $$; exec >&- 2>&-; while :; do sleep 1; done")
        check("a tool that ignores the polite stop is still ended", ignoresTerm?.end == .stopped)
        if let pid = ignoresTerm?.lines.first.flatMap({ Int32($0) }) {
            check("and is no longer running afterwards", !isAlive(pid))
        }

        let missing = streamLines("/nonexistent/tool", []) { _ in }
        if case .launchFailed = missing {
            check("a tool that cannot be launched is reported, not crashed on", true)
        } else {
            check("a tool that cannot be launched is reported, not crashed on", false)
        }

        print(failures == 0 ? "all passed" : "\(failures) failed")
        // Leftover children of a failed run must not keep sleeping.
        _ = runTool("/usr/bin/pkill", ["-P", "\(getpid())"])
        exit(failures == 0 ? 0 : 1)
    }
}
