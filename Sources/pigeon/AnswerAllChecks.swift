import Foundation
import VitalsClaude
import VitalsCore
import VitalsKernel

/// One click for a whole list, on an invented agent-mail and without a window.
@MainActor
enum AnswerAllChecks {
    static func run(in directory: URL) async throws {
        let root = directory.appendingPathComponent("answer-all")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        func check(_ condition: Bool, _ message: String) throws { if !condition { throw LinkFailure("Answer all: " + message) } }
        // One that works, one that sleeps, one in the cloud, one that refuses, one that ended, and Alexander.
        let program = root.appendingPathComponent("agent-mail")
        try Data("""
        #!/usr/bin/python3
        import json, pathlib, sys
        root, args = pathlib.Path(__file__).parent, sys.argv[1:]
        def chat(name, **more):
            return dict(dict(name="claude-" + name, address=name, label=name, harness="claude", session="s-" + name, cwd="/example",
                             live=False, reachable=True, ref=""), **more)
        if args[0] == "list":
            out = [chat("works", live=True), chat("sleeps", parked=True), chat("refuses", live=True), chat("cloud-07", harness="cloud"),
                   chat("ended", reachable=False, signedOut="2026-12-29T08:00:00Z"),
                   dict(name="human", label="human", harness="human", session="local", cwd="/example", live=True)]
        elif args[:2] == ["--human", "read"]:
            # Open requests come with every reading until they are answered, plain mail comes once.
            answered = (root/"sent").read_text() if (root/"sent").exists() else ""
            out = [{"from": who, "text": "question", "reply_id": key} for who, key in
                   [("works", "r1"), ("works", "r2"), ("ended", "r3"), ("refuses", "r4")] if f'"{key}"' not in answered]
            if not (root/"read").exists():
                (root/"read").touch()
                out += [{"from": "works", "text": "done"}, {"from": "sleeps", "text": "one"}, {"from": "sleeps", "text": "two"},
                        {"from": "ended", "text": "bye"}, {"kind": "dead_letter", "recipient": "gone", "dead": "closed"}]
        else:
            text = sys.stdin.read()
            if args[-1] in ("@claude-refuses", "r4"): sys.exit("agent-mail: not now")
            with (root/"sent").open("a") as f: f.write(json.dumps([args[1], args[-1], text, args[args.index("--proof") + 1] if "--proof" in args else ""]) + "\\n")
            out = {"id": "m-" + args[-1], "acceptedByLocalInbox": ["it"], "state": "delivered"}
        print(json.dumps(out))
        """.utf8).write(to: program)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: program.path)
        let mailbox = AgentMailModel.Mailbox(url: root.appendingPathComponent("mailbox.json"))
        let store = SentMailStore(url: root.appendingPathComponent("sent.json"))
        let standing = StandingSend(StandingKeyChecks.invented(at: root.appendingPathComponent("standing.json")))
        func open() async throws -> AgentMailModel {
            let model = AgentMailModel(client: AgentMailClient(executable: program), database: MailDatabase(url: root.appendingPathComponent("mail.sqlite")),
                                       sentStore: store, mailbox: mailbox, standing: standing, sign: { _, _ in throw LinkFailure("asked for a signature") })
            model.home = ClaudeHome(root: root.appendingPathComponent("claude"))
            model.refreshRoster()
            model.readInbox()
            try await settle(model)
            return model
        }
        func settle(_ model: AgentMailModel) async throws {
            for _ in 0..<500 where model.isBusy || model.listing { try await Task.sleep(for: .milliseconds(20)) }
            try check(!model.isBusy && !model.listing, "it does not come to an end")
        }
        func listed(_ model: AgentMailModel) -> [String] { model.inbox.filter { $0.cleared == nil }.map { "\($0.message.from): \($0.message.text)" } }
        func went() throws -> [[String]] {
            try String(contentsOf: root.appendingPathComponent("sent"), encoding: .utf8).split(separator: "\n")
                .map { try JSONDecoder().decode([String].self, from: Data($0.utf8)) }
        }

        let model = try await open()
        try check(listed(model).count == 9 && AnswerAll.plan(model.inbox, peers: model.peers).agents == 3, "the list is \(listed(model))")
        model.answerForYou()
        model.answerForYou()
        try await settle(model)
        let first = try went()
        try check(first.map { Array($0.prefix(2)) } == [["reply", "r1"], ["reply", "r2"], ["send", "@claude-sleeps"]],
                  "one answer for each sender and each open request became \(first)")
        try check(first.allSatisfy { $0[2] == AnswerAll.Words.forYou.text(for: "") }, "the answer says \(first.map { $0[2] })")
        try check(listed(model) == ["refuses: question"] && model.hasBadNews, "what stays is \(listed(model))")
        try check(model.delivery?.contains("@refuses (not now)") == true && model.delivery?.contains("@ended (ended, so only put away)") == true,
                  "the window says \(model.delivery ?? "nothing")")
        try check(store.load().first?.recipients.map(\.name) == ["works", "works", "sleeps"], "“From you” has \(store.load())")
        // The request of the chat that ended comes with every reading. It was put away for good, and its text is still in the file.
        let again = try await open()
        try check(listed(again) == ["refuses: question"], "after the window was closed the list is \(listed(again))")
        try check(mailbox.load().contains { $0.message.text == "bye" }, "the file lost a text that was put away")

        // The mail between agents: its senders, each once, and neither Alexander nor who ended.
        func mail(_ number: Int64, from inbox: String) -> MailQueueRow {
            MailQueueRow(number: number, messageID: "q\(number)", recipientID: "cloud:s-cloud-07", sender: inbox, senderID: inbox, body: "text", sentAt: Date(),
                         state: "outbound", wantsReply: false)
        }
        let unread = MailQueue(rows: [mail(1, from: "claude:s-works"), mail(2, from: "claude:s-works"), mail(3, from: "cloud:s-cloud-07"),
                                      mail(4, from: "claude:s-ended"), mail(5, from: "human:local")], peers: []).mails(in: .unread)
        let senders = AnswerAll.senders(unread, takers: AnswerAll.takers(again.peers))
        try check(Set(senders) == ["claude:s-works", "cloud:s-cloud-07"] && senders.count == 2, "the senders are \(senders)")
        // While Alexander has turned macOS' question off, the answers are signed as theirs. Before that they asked for nothing.
        try check(first.allSatisfy { $0[3].isEmpty }, "an answer was signed while macOS asks")
        try await standing.key.stopAsking()
        var reached: Set<String> = []
        again.answer(senders) { reached = $0 }
        try await settle(again)
        let second = try went().dropFirst(first.count)
        try check(reached == Set(senders) && Set(second.map { $0[1] }) == ["@claude-works", "@claude-cloud-07"], "the answers went to \(second)")
        try check(second.allSatisfy { $0[3].contains($0[1].dropFirst()) }, "the answers are not signed for their agent: \(second.map { $0[3] })")
        try check(second.first { $0[1] == "@claude-works" }?[2].hasSuffix("it is @works.") == true, "the agent does not learn its name: \(second)")

        // Other words, without a build.
        guard let scratch = ScratchDefaults() else { throw LinkFailure("Answer all: no throwaway preferences") }
        defer { scratch.remove() }
        scratch.defaults.set("Read it, {name}.", forKey: AnswerAll.Words.notRead.rawValue)
        try check(AnswerAll.Words.notRead.text(for: "works", in: scratch.defaults) == "Read it, @works.", "the words cannot be changed")

        // **Clear all** hides what is older than the click, writes to nobody, and **Show them** lists it again.
        let count = try went().count
        let old = Date(timeIntervalSinceNow: -60)
        again.putAway(old)
        try check(listed(again).isEmpty && (try went().count) == count, "after Clear all the list is \(listed(again))")
        again.takeBack(old)
        try check(listed(again) == ["refuses: question"], "Show them lists \(listed(again))")
        func queue(_ rows: [MailQueueRow], elsewhere: Int) -> MailQueue {
            MailQueue(rows: rows, peers: [MailQueuePeer(id: "cloud:s-far", name: "far", unreadAtRelay: elsewhere)])
        }
        let settings = ScratchDefaults()
        defer { settings?.remove() }
        let kept = MailCleared(of: queue([mail(1, from: "claude:s-works")], elsewhere: 3))
        MailCleared.save(kept, to: settings?.defaults ?? .standard)
        try check(kept.elsewhere == ["cloud:s-far": 3] && MailCleared.load(from: settings?.defaults ?? .standard) == kept, "the moment is not kept: \(kept)")

        // Web chats are not in the list. One that a button names is there, ticked, while its text is.
        func hosted() -> Bool { again.recipients.contains { $0.harnessKind == .cloud } }
        try check(!hosted() && !again.audience.leftOut.contains { $0.peer.harnessKind == .cloud }, "a web chat is in the list, or named as left out")
        again.write(to: nil, orFirst: "claude-cloud-07", beginning: "Help with this item.", whole: true)
        try check(hosted() && again.selection == ["claude-cloud-07"] && again.canSend, "a button for a web chat ticks \(again.selection)")
        again.draft = ""
        again.selection = []
        try check(!hosted(), "a web chat stays in the list after its text is gone")

        // The line in the page: where it is from the start, where it is put, and how far it goes.
        let heights = [0, 0.5, 0.01, 0.99].map { PageLine.upper(of: 900, share: $0) }
        try check(heights == [378, 450, 250, 600], "the line in the page stands at \(heights)")

        again.clearSent()
        try check(again.sent.isEmpty && store.load().isEmpty, "“From you” is not empty")
        try check([0, 1, 5].map(AnswerAll.title) == ["Clear", "Answer 1 agent", "Answer 5 agents"], "the button does not say how many it writes to")
    }
}
