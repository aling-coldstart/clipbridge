import Foundation

/// Keeps one long-lived SSH session running watch.ps1 on Windows (HELLO, CLIP <id>, NOTE <text>, PING). That session is
/// also the ControlMaster other ssh/scp calls multiplex over. Reconnects with
/// exponential backoff, so an unreachable host costs one attempt per minute at most.
final class Watcher {
    var onConnected: () -> Void = {}
    var onDisconnected: () -> Void = {}
    var onClip: (String) -> Void = { _ in }
    var onNotice: (String) -> Void = { _ in }

    func start() {
        Thread.detachNewThread { [weak self] in self?.loop() }
    }

    private func loop() {
        var backoff = Config.minBackoff
        while true {
            let gotHello = runSession()
            onDisconnected()
            backoff = gotHello ? Config.minBackoff : min(backoff * 2, Config.maxBackoff)
            log("windows unreachable, retry in \(Int(backoff))s")
            Thread.sleep(forTimeInterval: backoff)
        }
    }

    /// Runs until the SSH session ends. Returns true if the remote side said HELLO.
    private func runSession() -> Bool {
        var gotHello = false
        let arguments = [
            "-o", "BatchMode=yes", "-o", "ConnectTimeout=5",
            "-o", "ServerAliveInterval=10", "-o", "ServerAliveCountMax=2",
            "-o", "ControlMaster=yes", "-o", "ControlPath=\(Config.controlPath)",
            Config.host,
            "powershell -NoProfile -ExecutionPolicy Bypass -File \(Config.remoteDir)\\watch.ps1",
        ]
        let end = streamLines("/usr/bin/ssh", arguments) { line in
            if line == "HELLO" {
                gotHello = true
                log("connected to \(Config.host)")
                onConnected()
            } else if line.hasPrefix("CLIP ") {
                onClip(String(line.dropFirst(5)))
            } else if line.hasPrefix("NOTE ") {
                onNotice(String(line.dropFirst(5)))
            }
        }
        switch end {
        case .launchFailed(let reason): log("ssh launch failed: \(reason)")
        case .stopped: log("ssh kept running after its session ended; stopped it")
        case .exited: break
        }
        return gotHello
    }
}
