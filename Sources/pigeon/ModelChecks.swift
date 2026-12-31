import Foundation
import VitalsClaude
import VitalsCore
import VitalsKernel
import VitalsMail

/// What the window knows, without a window: on an invented agent-mail and invented conversations.
@MainActor
enum ModelChecks {
    static func run(in directory: URL) async throws {
        let root = directory.appendingPathComponent("model")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        func check(_ condition: Bool, _ message: String) throws { if !condition { throw LinkFailure("Model: " + message) } }
        func wait(_ what: String, _ condition: () -> Bool) async throws {
            for _ in 0..<500 where !condition() { try await Task.sleep(for: .milliseconds(20)) }
            try check(condition(), what + " did not come")
        }

        // agent-mail names no idle time for a chat that nothing wakes. Its conversation's file does.
        let home = ClaudeHome(root: root.appendingPathComponent("claude"))
        let asleep = AgentMailPeer(name: "claude-asleep", label: "Asleep", harness: "claude", session: "s1", live: false, cwd: "/example/project",
                                   address: "localWorker-42", ref: "a00001", reachable: true, parked: true)
        guard let file = ColdWake.transcript(of: asleep, home: home) else { throw LinkFailure("Model: no conversation's file.") }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: file)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -1_200)], ofItemAtPath: file.path)
        let last = AgentMailModel.lastActive([asleep], home: home)
        try check(last["s1"].map { abs($0.timeIntervalSinceNow + 1_200) < 5 } == true, "a sleeping chat's last turn is \(String(describing: last["s1"]))")
        let audience = AgentMailRecipients.audience([asleep], activity: AgentMailActivity(lastActive: last), filter: AgentMailRecipientFilter(), now: .now)
        try check(audience.members.map(\.peer.name) == ["claude-asleep"], "a chat that slept in 20 minutes ago is left out as quiet")

        // agent-mail hands plain mail over once. It is there again when the window opens the next time.
        let program = root.appendingPathComponent("agent-mail")
        try Data("""
        #!/usr/bin/python3
        import json, pathlib, sys
        root, args = pathlib.Path(__file__).parent, sys.argv[1:]
        if args[0] == "list":
            out = [dict(name="claude-asleep", address="localWorker-42", label="Asleep", harness="claude", session="s1", cwd="/example/project",
                        live=False, reachable=True, parked=True, ref="a00001")]
            if (root/"named").exists():
                out += [dict(name="helium-example", address="map-painter", label="", harness="agy", session="n1", cwd="", live=True, reachable=True),
                        dict(name="claude-example", address="Tide", label="", harness="claude", session="n2", cwd="", live=False, reachable=True, idleSeconds=300)]
        elif args[:2] == ["--human", "read"]:
            out = [{"from": "worker", "text": "question", "reply_id": "r1"}]
            if not (root/"read").exists():
                (root/"read").touch()
                out += [{"from": "worker", "text": "done"}, {"kind": "dead_letter", "recipient": "localWorker-42", "dead": "closed"}]
        elif args[:2] == ["--human", "send"]:
            sys.stdin.read()
            out = {"id": "m1", "acceptedByLocalInbox": ["claude-asleep"], "state": "parked"}
        print(json.dumps(out))
        """.utf8).write(to: program)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: program.path)
        let mailbox = AgentMailModel.Mailbox(url: root.appendingPathComponent("mailbox.json"))
        let sent = SentMailStore(url: root.appendingPathComponent("sent.json")), drafts = ComposeDraftStore(url: root.appendingPathComponent("draft.json"))
        func open(readsMailbox: Bool = true) -> AgentMailModel {
            let client = AgentMailClient(executable: program)
            let model = AgentMailModel(client: client, database: MailDatabase(url: root.appendingPathComponent("mail.sqlite")),
                                       questions: AgentQuestionsModel(client: client, storage: root.appendingPathComponent("polls.json"),
                                                                      projects: root.appendingPathComponent("projects")),
                                       drafts: drafts, sentStore: sent, mailbox: mailbox, readsMailbox: readsMailbox)
            model.home = home
            model.findNewWindows = { [] }
            return model
        }
        let hidden = open(readsMailbox: false)
        hidden.readInbox()
        try check(!hidden.reading && !FileManager.default.fileExists(atPath: root.appendingPathComponent("read").path),
                  "a test window took Alexander's mail")

        // A chat that went quiet and an agy window without a chat stand in their groups. All agents passes the quiet one
        // by, and a tick of its own reaches it for as long as it is ticked.
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -3_700)], ofItemAtPath: file.path)
        hidden.findNewWindows = { [AgyNewWindow(pid: 7, cwd: "/example/project", openedAt: .now)] }
        hidden.refreshRoster()
        try await wait("the new window") { !hidden.listing && !hidden.newWindows.isEmpty }
        func titles() -> [String] { LaneRows.all(hidden.audience, activity: hidden.activity, newWindows: hidden.newWindows).map(\.title) }
        // Two quiet ones: a tick on the second leaves both where they stand.
        let quiet = ["x", "y"].map { AgentMailPeer(name: $0, label: $0, harness: "agy", session: $0, live: false, cwd: "", reachable: true) }
        let since = AgentMailActivity(lastActive: ["x": Date(timeIntervalSinceNow: -4_000), "y": Date(timeIntervalSinceNow: -5_000)])
        var ids: [[String]] = []
        for chosen in [Set<String>(), ["y"]] {
            let found = AgentMailRecipients.audience(quiet, activity: since, filter: AgentMailRecipientFilter(chosen: chosen), now: .now)
            let rows = LaneRows.all(found, activity: since, newWindows: [])
            try check(rows.map { $0.agents.map(\.peer.name) } == [["x", "y"]] && rows[0].agents.map(\.quiet) == [true, chosen.isEmpty],
                      "a tick on a quiet chat moves its row: \(rows)")
            ids.append(rows[0].agents.map(\.id))
        }
        // It stays the same row, and only one that gets a line more or less is another (`LaneRows.Agent.id`).
        let works = AgentMailPeer(name: "x", label: "x", harness: "agy", session: "x", live: true, cwd: "", reachable: true)
        let states = [(works, false), (works, true), (quiet[0], false)].map { LaneRows.Agent(peer: $0.0, quiet: false, asks: $0.1).id }
        try check(ids[0] == ids[1] && Set(states).count == 3, "the rows' identities are \(ids) with a tick and \(states)")
        try check(titles() == ["Claude Code · 1 · 1 quiet", "agy · 1 · 1 new"] && hidden.recipients.isEmpty, "the groups are \(titles())")
        hidden.selection = ["claude-asleep"]
        hidden.setActivity(AgentMailActivity())
        try check(hidden.selection == ["claude-asleep"] && hidden.recipients.map(\.name) == ["claude-asleep"] && titles().first == "Claude Code · 1",
                  "a quiet chat lost its tick: \(hidden.selection) \(titles())")
        hidden.toAll = true
        try check(hidden.recipients.isEmpty, "All agents writes to a quiet chat because it was ticked")
        hidden.toAll = false
        hidden.selection = []
        try check(hidden.recipients.isEmpty, "a quiet chat stays chosen without its tick")
        hidden.findNewWindows = { [] }
        await hidden.readNewWindows()
        try check(hidden.newWindows.isEmpty, "a window whose chat has begun still stands as new")
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -1_200)], ofItemAtPath: file.path)

        // The chats that Alexander named stand together on top, Claude Code and agy mixed. "Only renamed agents" writes to
        // them alone, the others leave the list without a word, and a tick on one of those is there again afterwards.
        try Data().write(to: root.appendingPathComponent("named"))
        hidden.selection = ["claude-asleep"]
        hidden.refreshRoster()
        try await wait("the named chats") { !hidden.listing && hidden.peers.count == 3 }
        hidden.toAll = true
        try check(titles() == ["Renamed · 2", "Claude Code · 1"], "the named chats stand in \(titles())")
        hidden.toNamed = true
        hidden.draft = "Go on"
        hidden.setActivity(AgentMailActivity(lastActive: ["n1": .now, "n2": .now]))
        try check(!hidden.toAll && Set(hidden.recipients.map(\.messagingName)) == ["map-painter", "Tide"] && hidden.canSend
                      && titles() == ["Renamed · 2"] && hidden.audience.leftOut.isEmpty && hidden.composed.toNamed,
                  "Only renamed agents writes to \(hidden.recipients.map(\.messagingName)) and lists \(titles())")
        hidden.toNamed = false
        try check(hidden.selection == ["claude-asleep"], "a tick is gone after Only renamed agents: \(hidden.selection)")
        hidden.draft = ""
        hidden.selection = []
        try FileManager.default.removeItem(at: root.appendingPathComponent("named"))

        let first = open()
        first.refreshRoster()
        try await wait("the list") { !first.listing && first.audience.members.count == 1 }
        first.mode = .mail
        first.selection = ["claude-asleep"]
        first.draft = "Go on"
        first.send()
        try check(first.isBusy, "the app would end while a message goes out")
        try await wait("the message") { !first.isBusy }
        try check(first.sent.first?.recipients.map(\.messageID) == ["m1"] && first.draft.isEmpty && !first.hasBadNews,
                  "what was sent is not kept: \(first.sent)")
        first.readInbox()
        try await wait("the mail") { !first.isBusy }
        try check(first.inbox.count == 3 && first.sent.first?.tags == ["reached nobody"], "a mail that came back is \(first.sent.first?.tags ?? [])")
        let second = open()
        second.readInbox()
        try await wait("the mail again") { !second.isBusy }
        try check(Set(second.inbox.map(\.message.text)) == Set(first.inbox.map(\.message.text)) && second.sent == first.sent,
                  "after the window was closed the mail is \(second.inbox.map(\.message.text))")

        // A text that a button put there is no begun text: the next button's takes its place, also after a restart.
        second.write(to: nil, orFirst: "claude-asleep", beginning: "A dot, please.", whole: true, asksReply: false)
        try check(second.draft == "A dot, please.", "the button's text did not come")
        second.keepDraft()
        let third = open()
        try check(third.draft.isEmpty, "a button's untouched text came back as a begun one")
        third.write(to: nil, orFirst: "claude-asleep", beginning: "Help with this item.", whole: true)
        third.refreshRoster()
        try await wait("the tick") { third.selection == ["claude-asleep"] }
        try check(third.draft == "Help with this item." && third.canSend, "a button for an agent that signed on just now ticks nobody")
        third.draft = "My own words"
        third.keepDraft()
        try check(open().draft == "My own words", "a begun text is gone after a restart")
        third.draft = ""
    }
}
