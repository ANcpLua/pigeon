import CryptoKit
import Foundation
import VitalsCore
import VitalsKernel

/// The switch for macOS' question.
@MainActor
enum StandingKeyChecks {
    /// The switch with an invented key in place of the one that asks.
    static func invented(at url: URL, own: P256.Signing.PrivateKey = .init(), signs: P256.Signing.PrivateKey? = nil, run: String = "run-1",
                         refuses: Bool = false) -> StandingKey {
        let signer = signs ?? own
        return StandingKey(url: url, asking: { own.publicKey.pemRepresentation }, signs: { statement in
            if refuses { throw HumanKeyError.cancelled }
            return try statement.proof(signature: signer.signature(for: statement.bytes).derRepresentation)
        }, run: { run })
    }

    static func run(in directory: URL) async throws {
        func check(_ condition: Bool, _ message: String) throws { if !condition { throw LinkFailure("Standing key: " + message) } }
        let own = P256.Signing.PrivateKey(), url = directory.appendingPathComponent("standing/standing.json")
        func switched(_ run: String = "run-1", signs: P256.Signing.PrivateKey? = nil, refuses: Bool = false) -> StandingKey {
            invented(at: url, own: own, signs: signs, run: run, refuses: refuses)
        }
        guard let message = HumanStatement(text: "Go on", recipients: ["localWorker-42"], at: .now) else { throw LinkFailure("no statement") }
        try check(switched().asks && (try switched().proof(message)) == nil, "it does not ask from the start")

        let refused = StandingSend(switched(refuses: true))
        refused.press()
        for _ in 0..<200 where refused.prompting { try await Task.sleep(for: .milliseconds(10)) }
        try check(refused.asks && refused.problem == nil && !FileManager.default.fileExists(atPath: url.path), "a refused prompt turned the question off")

        let send = StandingSend(switched())
        send.press()
        for _ in 0..<200 where send.prompting { try await Task.sleep(for: .milliseconds(10)) }
        try check(!send.asks && !switched().asks, "the question is not off, also for the next window: \(send.problem ?? "")")
        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        try check(mode == 0o600, "others can read the key")
        let proof = try switched().proof(message)
        try check(proof?.contains("localWorker-42") == true, "a message gets no proof")

        // A message as Me goes out with that proof and no question, and after **Ask again** with one.
        let program = directory.appendingPathComponent("standing/agent-mail")
        try Data("""
        #!/usr/bin/python3
        import json, pathlib, sys
        root, args = pathlib.Path(__file__).parent, sys.argv[1:]
        if args[0] == "list":
            out = [dict(name="localWorker-42", label="", harness="claude", session="s", cwd="/example", live=True)]
        else:
            sys.stdin.read()
            with (root/"proofs").open("a") as f: f.write(args[args.index("--proof") + 1] + "\\n")
            out = {"id": "m", "acceptedByLocalInbox": ["localWorker-42"], "state": "delivered"}
        print(json.dumps(out))
        """.utf8).write(to: program)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: program.path)
        let model = AgentQuestionChecks.model(client: AgentMailClient(executable: program), directory: directory, standing: send,
                                              sign: { _, _ in "ASKED" })
        func wait(_ condition: () -> Bool) async throws { for _ in 0..<300 where !condition() { try await Task.sleep(for: .milliseconds(10)) } }
        func sent() async throws -> [String] {
            model.selection = ["localWorker-42"]
            model.draft = "Go on"
            model.send()
            try await wait { !model.sending }
            return try String(contentsOf: program.deletingLastPathComponent().appendingPathComponent("proofs"), encoding: .utf8)
                .split(separator: "\n").map(String.init)
        }
        model.refreshRoster()
        try await wait { !model.listing && !model.peers.isEmpty }
        let quiet = try await sent()
        try check(quiet.count == 1 && quiet[0].contains("localWorker-42"), "a message without the question went out with \(quiet)")

        // After a restart of the Mac it asks again, and a file that somebody else signed changes nothing.
        try check(switched("run-2").asks, "the switch outlives a restart of the Mac")
        try check(switched("").asks, "the switch counts where the Mac does not say since when it runs")
        try check(!StandingKey.runOfThisMac().isEmpty, "this Mac does not say since when it runs")
        send.press()
        try check(send.asks && !FileManager.default.fileExists(atPath: url.path), "it does not ask again")
        let asked = try await sent()
        try check(asked.last == "ASKED" && asked.count == 2, "after Ask again a message went out with \(asked)")
        try await switched(signs: P256.Signing.PrivateKey()).stopAsking()
        try check(switched().asks && (try switched().proof(message)) == nil, "a file that another key signed turned the question off")
        try switched().askAgain()
    }
}
