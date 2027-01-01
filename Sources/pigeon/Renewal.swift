import AppKit
import SwiftUI

/// A window that stays open keeps the Pigeon it began with, and **Messages**, Spotlight and the Dock only bring it to the
/// front. On 2026-12-29 Alexander looked for a new button in a window from before the update for ten minutes. So each of
/// these ways starts the installed Pigeon now, and an open window says that there is a newer one.
@MainActor
final class Renewal: ObservableObject {
    /// Another program lies where this one was started from.
    @Published private(set) var isDue = false
    private let path: String?
    private let begun: String?
    private var renewing = false
    /// What closes this Pigeon; the window's app sets it.
    var end: @MainActor () -> Void = {}
    var isBusy: @MainActor () -> Bool = { false }

    init(path: String? = Bundle.main.executablePath) {
        self.path = path
        begun = Self.file(path)
    }

    /// The file itself and not its name: an update puts another one in its place.
    private static func file(_ path: String?) -> String? {
        var info = stat()
        guard let path, stat(path, &info) == 0 else { return nil }
        return "\(info.st_dev) \(info.st_ino)"
    }

    /// While an update puts the new one there, there is none for a moment, and that is no newer one.
    @discardableResult
    func look() -> Bool {
        if !isDue, let begun, let now = Self.file(path), now != begun { isDue = true }
        return isDue
    }

    /// Waits for this program's end, at most ten seconds, and then does the rest. `open` hands its environment on. An agent
    /// had opened a window from a shell on 2027-01-01, and agent-mail took Alexander's window for that chat; a renewal
    /// would have kept it so.
    nonisolated static func after(_ pid: pid_t, run words: [String]) -> Process {
        let shell = Process()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        shell.environment = ["HOME": NSHomeDirectory(), "PATH": "/usr/bin:/bin"]
        shell.arguments = ["-c", "for i in $(seq 100); do kill -0 \(pid) 2>/dev/null || exec \"$@\"; sleep 0.1; done", "sh"] + words
        return shell
    }

    /// Ends this Pigeon once nothing is under way and opens the installed one. A begun text is in its file and comes back.
    func renew() {
        guard !renewing else { return }
        renewing = true
        Task {
            while isBusy() { try? await Task.sleep(for: .milliseconds(50)) }
            do {
                try Self.after(getpid(), run: ["/usr/bin/open", Bundle.main.bundlePath]).run()
                end()
            } catch { renewing = false }
        }
    }
}

struct RenewalLine: View {
    static let title = "Open the new one"
    @ObservedObject var renewal: Renewal

    var body: some View {
        if renewal.isDue {
            HStack(spacing: 8) {
                Label("A newer Pigeon is installed. This window is still the old one.", systemImage: "arrow.triangle.2.circlepath")
                    .font(.callout)
                Spacer(minLength: 0)
                MailQueueButton(Self.title, help: "Closes this window and opens the new one. A text you began stays.") { renewal.renew() }
            }
        }
    }
}

/// Checked with an invented program in a folder.
@MainActor
enum RenewalChecks {
    static func run(in directory: URL) async throws {
        func check(_ condition: Bool, _ message: String) throws { if !condition { throw LinkFailure("Renewal: " + message) } }
        let program = directory.appendingPathComponent("renewal-program"), newer = directory.appendingPathComponent("renewal-newer")
        try Data("old".utf8).write(to: program)
        let renewal = Renewal(path: program.path)
        try check(!renewal.look(), "the same program counts as a newer one")
        try FileManager.default.moveItem(at: program, to: directory.appendingPathComponent("renewal-old"))
        try check(!renewal.look(), "a gap during the update counts as a newer one")
        try Data("new".utf8).write(to: newer)
        try FileManager.default.moveItem(at: newer, to: program)
        try check(renewal.look() && renewal.isDue, "a newer program is not noticed")

        // The new one opens after the old one has ended, and not before, and knows of no chat that started the old one.
        setenv("CLAUDE_CODE_SESSION_ID", "invented", 1)
        defer { unsetenv("CLAUDE_CODE_SESSION_ID") }
        let old = Process(), opened = directory.appendingPathComponent("renewal-opened")
        old.executableURL = URL(fileURLWithPath: "/bin/sleep")
        old.arguments = ["0.6"]
        try old.run()
        let helper = Renewal.after(old.processIdentifier, run: ["/bin/sh", "-c", "env > \"$0\"", opened.path])
        try helper.run()
        try await Task.sleep(for: .milliseconds(200))
        try check(!FileManager.default.fileExists(atPath: opened.path), "the new one opens while the old one runs")
        for _ in 0..<150 where helper.isRunning { try await Task.sleep(for: .milliseconds(20)) }
        try check(FileManager.default.fileExists(atPath: opened.path) && helper.terminationStatus == 0, "the new one does not open after the old one")
        try check(!String(contentsOf: opened, encoding: .utf8).contains("CLAUDE_CODE_SESSION_ID"), "the new one gets a chat's environment")
    }
}
