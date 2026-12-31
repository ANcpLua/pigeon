import AppKit
import os
import SQLite3
import VitalsClaude
import VitalsCore
import VitalsKernel
import VitalsMail

/// A storm: many changes of the rows in both lists of the window, fast and in bursts, while the lists are scrolled. On 2026-12-31 the
/// installed window ended in AppKit's `-[NSTableRowData rowIndexForView:lookupUpdateData:]` (`LaneRows.Agent.id` says why). No check
/// with one change in a list that nobody has scrolled shows it.
///
/// The changes come in where real ones do: agents from `agent-mail list`, mail from agent-mail's store, Alexander's own mail from
/// `agent-mail --human read`, and what they sent from **Send**. All of it is invented. A crash ends the program, so the seed is
/// said first: `pigeon window-selftest storm SEED` makes the same changes again. How they fall between two drawings is up to the Mac.
@MainActor
final class ListStormChecks {
    /// Each is a scene of its own, with other agents in another window.
    private static let seeds: [UInt64] = [1, 2, 3, 4]
    static let scene: TimeInterval = 3.5

    static func run() throws { try run(seeds: seeds, seconds: scene) }

    static func run(seeds: [UInt64], seconds: TimeInterval) throws {
        sayHowItEnds()
        for seed in seeds { try run(seed: seed, seconds: seconds) }
    }

    private static func run(seed: UInt64, seconds: TimeInterval) throws {
        FileHandle.standardOutput.write(Data("Storm of seed \(seed)\n".utf8))
        let storm = try ListStormChecks(seed: seed)
        defer { storm.end() }
        try storm.blow(for: seconds)
    }

    private nonisolated(unsafe) static let frames = UnsafeMutablePointer<UnsafeMutableRawPointer?>.allocate(capacity: 64)
    /// When the storm last went on.
    private nonisolated static let wentOn = OSAllocatedUnfairLock(initialState: Date.now)

    /// A crash says where it was. So does a storm that stands still for 15 s, as about every second crashed one did on GitHub's Mac.
    private static func sayHowItEnds() {
        frames.initialize(repeating: nil, count: 64)
        for number in [SIGSEGV, SIGBUS, SIGTRAP, SIGABRT] {
            signal(number) { number in
                backtrace_symbols_fd(ListStormChecks.frames, backtrace(ListStormChecks.frames, 64), STDERR_FILENO)
                _exit(128 + number)
            }
        }
        wentOn.withLock { $0 = .now }
        Thread.detachNewThread {
            while wentOn.withLock({ $0.timeIntervalSinceNow }) > -15 { sleep(1) }
            let look = Process()
            look.executableURL = URL(fileURLWithPath: "/bin/sh")
            look.arguments = ["-c", "sample \(getpid()) 1 -file /dev/stdout | sed -n '/Call graph/,/Total number/p'"]
            try? look.run()
            look.waitUntilExit()
            _exit(1)
        }
    }

    /// SplitMix64: a seed gives the same numbers on every Mac.
    private struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var mixed = state
            mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
            mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
            return mixed ^ (mixed >> 31)
        }
        mutating func number(_ range: ClosedRange<Int>) -> Int { .random(in: range, using: &self) }
        mutating func chance(_ percent: Int) -> Bool { number(1...100) <= percent }
    }

    /// An agent as `agent-mail list --json` has it.
    private struct Agent: Encodable {
        let name: String, address: String, label: String, harness: String, session: String, cwd: String
        var live = false
        var reachable = true
        var parked = false
        var idleSeconds: Double?
        var title: String?
    }

    private var dice: Dice
    private let directory: URL
    private let scratch: ScratchDefaults
    private let model: AgentMailModel
    private let mail: MailQueueModel
    private let panel: AgentMailPanel
    private var writer: OpaquePointer?
    private var agents: [Agent] = []
    private var signedOn = 0
    /// The numbers of the mails in the store that nobody has read.
    private var unread: [Int] = []
    private var mails = 1_000
    private var letters: [AgentMailMessage] = []

    private init(seed: UInt64) throws {
        dice = Dice(state: seed)
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("pigeon-storm-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let agentMail = directory.appendingPathComponent("agent-mail")
        try Data(#"""
        #!/bin/sh
        here="${0%/*}"
        case "$*" in
            "list --json") exec /bin/cat "$here/agents.json" ;;
            "--human read --retain-replies") exec /bin/cat "$here/letters.json" ;;
            "--human send -- @"*) printf '{"acceptedByLocalInbox":["%s"],"state":"delivered","id":"%s-%s"}' "${4#@}" "$(/bin/cat)" "${4#@}" ;;
            *) exit 2 ;;
        esac
        """#.utf8).write(to: agentMail)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: agentMail.path)
        guard let scratch = ScratchDefaults() else { throw LinkFailure("Could not create throwaway preferences.") }
        self.scratch = scratch
        let client = AgentMailClient(executable: agentMail)
        model = AgentMailModel(client: client, database: MailDatabase(url: directory.appendingPathComponent("none.sqlite")),
                               questions: AgentQuestionsModel(client: client, storage: directory.appendingPathComponent("polls.json"),
                                                              projects: directory.appendingPathComponent("projects")),
                               rosterPause: ScanPace.burst, sentStore: SentMailStore(url: directory.appendingPathComponent("sent.json")),
                               standing: StandingSend(StandingKey(url: directory.appendingPathComponent("standing.json"))),
                               sign: { _, _ in throw HumanKeyError.cancelled })
        model.findNewWindows = { [] }
        model.home = ClaudeHome(root: directory.appendingPathComponent("claude", isDirectory: true))
        model.mode = .mail
        let store = try MailQueueFixture.write(to: directory.appendingPathComponent("mail"), numbered: true)
        mail = MailQueueModel(store: MailQueueStore(url: store), pause: .milliseconds(20), hold: .zero, remembering: scratch.defaults)
        mail.isInView = { true }
        panel = AgentMailPanel(model: model, mail: mail)
        guard sqlite3_open_v2(store.path, &writer, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else {
            throw LinkFailure("The invented mail store could not be opened.")
        }
        sqlite3_busy_timeout(writer, 2_000)
    }

    private func end() {
        panel.close()
        sqlite3_close_v2(writer)
        scratch.remove()
        try? FileManager.default.removeItem(at: directory)
    }

    private func blow(for seconds: TimeInterval) throws {
        gather()
        try handOver(agents: true, mail: true)
        panel.setContentSize(NSSize(width: dice.number(860...1_400), height: dice.number(880...960)))
        panel.open(activating: false)
        try wait("the lists") { self.lists.count == 2 && self.lists.allSatisfy { $0.numberOfRows > 0 } }
        let end = Date(timeIntervalSinceNow: seconds)
        while Date() < end {
            if dice.chance(25) {
                for _ in 0..<dice.number(1...4) { try changeMail() }
                try handOver(mail: true)
            } else {
                if dice.chance(80) { scrollAwayAndBack(lists.first) }
                for _ in 0..<(dice.chance(60) ? 1 : dice.number(2...4)) { changeAgents() }
                try handOver(agents: true)
                // Most changes are drawn before the next one comes, and some are not.
                if dice.chance(80) { try wait("the agents") { !self.model.listing } }
            }
            spin(dice.number(0...30))
        }
        // The lists show what there is.
        try handOver(agents: true, mail: true)
        try wait("the last reading") { !self.model.listing && !self.model.reading && !self.model.sending && !self.mail.reading }
        try wait("\(expected) rows in \(lists.map(\.numberOfRows))") { self.lists.map(\.numberOfRows) == self.expected }
    }

    private func spin(_ milliseconds: Int) {
        let end = Date(timeIntervalSinceNow: Double(milliseconds) / 1_000)
        repeat { _ = RunLoop.main.run(mode: .default, before: end) } while Date() < end
        Self.wentOn.withLock { $0 = .now }
    }

    private func wait(_ what: @autoclosure () -> String, until done: () -> Bool) throws {
        let deadline = Date(timeIntervalSinceNow: 6)
        while !done(), Date() < deadline { spin(10) }
        if !done() { throw LinkFailure("The storm waited in vain for \(what()).") }
    }

    /// The agents and the mail, from top to bottom.
    private var lists: [NSTableView] {
        func views(in view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views(in:)) }
        return (panel.contentView.map(views(in:)) ?? []).compactMap { $0 as? NSTableView }
    }

    /// How many rows each list has: a heading and its rows for everything that is not empty.
    private var expected: [Int] {
        let audience = model.audience
        let agents = LaneRows.all(audience, activity: model.activity, newWindows: []).map(\.agents.count) + [audience.leftOut.count { !$0.isQuiet }]
        let mails = [mail.inbox.count, mail.listedSent.count] + QueuedMail.Group.allCases.map { mail.mails(in: $0).count } + [mail.elsewhere.count]
        return [agents, mails].map { $0.filter { $0 > 0 }.reduce(0) { $0 + $1 + 1 } }.filter { $0 > 0 }
    }

    /// What changed goes to where the window reads it.
    private func handOver(agents ofAgents: Bool = false, mail ofMail: Bool = false) throws {
        if ofAgents {
            try JSONEncoder().encode(agents).write(to: directory.appendingPathComponent("agents.json"), options: .atomic)
            model.refreshRoster()
        }
        if ofMail {
            try JSONEncoder().encode(letters).write(to: directory.appendingPathComponent("letters.json"), options: .atomic)
            model.readInbox()
            Task { [mail] in await mail.reload(onlyIfChanged: true) }
        }
    }

    // MARK: Agents

    /// Other agents altogether. Nearly as many of them work as the list shows at once, or more: who falls asleep leaves what can be seen.
    private func gather() {
        agents = []
        let working = dice.number(4...9)
        for _ in 0..<(working + dice.number(2...5)) { signOn() }
        for index in 0..<working { setTurn(index, begins: true) }
    }

    private func signOn() {
        signedOn += 1
        let agy = dice.chance(15), name = String(format: "%@-storm-%03d", agy ? "neon" : "claude", signedOn)
        agents.append(Agent(name: name, address: "localWorker-\(signedOn)", label: name, harness: agy ? "agy" : "claude", session: name, cwd: "/example/project",
                            idleSeconds: Double(dice.number(1...4_000)), title: dice.chance(50) ? "Invented work \(signedOn)" : nil))
    }

    private func setTurn(_ index: Int, begins: Bool) {
        agents[index].live = begins
        agents[index].idleSeconds = begins ? nil : Double(dice.number(0...20))
        agents[index].parked = !begins && dice.chance(30)
    }

    /// An agent whose row can be seen, if there is one.
    private func oneInView() -> Int? {
        guard let list = lists.first else { return nil }
        // A heading has no name.
        let names = LaneRows.all(model.audience, activity: model.activity, newWindows: []).flatMap { [""] + $0.agents.map(\.peer.name) }
        let shown = list.rows(in: list.visibleRect), row = shown.location + dice.number(0...max(shown.length - 1, 0))
        return names.indices.contains(row) ? agents.firstIndex { $0.name == names[row] } : nil
    }

    private func changeAgents() {
        guard let index = agents.indices.randomElement(using: &dice) else { return signOn() }
        switch dice.number(1...100) {
        case ...80:
            // The most common change there is: a turn ends or begins. The row moves and gets a line more or less.
            let one = oneInView() ?? index
            setTurn(one, begins: !agents[one].live)
            if dice.chance(30) { setTurn(index, begins: !agents[index].live) }
        case ...84: if agents.count < 16 { signOn() }
        case ...87: if agents.count > 6 { agents.remove(at: index) }
        case ...89: if !agents[index].live { agents[index].idleSeconds = Double(dice.number(0...9_000)) }
        case ...91: agents[index].reachable.toggle()
        case ...95: if let one = model.recipients.randomElement(using: &dice)?.name { model.selection.formSymmetricDifference([one]) }
        case ...97: model.skipQuiet.toggle()
        default: gather()
        }
    }

    private func scrollAwayAndBack(_ list: NSTableView?) {
        guard let list, list.numberOfRows > 0 else { return }
        list.scrollRowToVisible(dice.chance(80) ? list.numberOfRows - 1 : 0)
        spin(dice.number(10...50))
        list.scroll(NSPoint(x: 0, y: dice.number(0...200)))
        spin(dice.number(10...50))
    }

    // MARK: Mail

    private func changeMail() throws {
        switch dice.number(1...100) {
        case ...30: try writeMail(to: agents.randomElement(using: &dice), id: "storm-\(mails)")
        case ...55:
            for _ in 0..<(unread.count > 25 ? 12 : 1) {
                guard let index = unread.indices.randomElement(using: &dice) else { break }
                try store("UPDATE mail SET seen=1 WHERE n=\(unread.remove(at: index))")
            }
        case ...67:
            guard let one = unread.randomElement(using: &dice) else { break }
            try store("UPDATE mail SET state='\(["active", "parked", "forwarded"][dice.number(0...2)])',shown_at=\(dice.number(0...1)) WHERE n=\(one)")
        case ...75: letters.append(AgentMailMessage(from: agents.first?.address ?? "builder", text: words, replyID: "letter-\(letters.count)"))
        case ...83: try send()
        case ...88: mail.selection = mail.drawn.mails.randomElement(using: &dice)?.id
        case ...91: if mail.cleared == nil { mail.clearAll() } else { mail.showCleared() }
        default: scrollAwayAndBack(panel.mailList as? NSTableView)
        }
    }

    /// One line in the list, or two.
    private var words: String {
        dice.chance(50) ? "Which one?" : "Which of the two samples shall I take, the first one with the wide rows or the second one with the narrow rows? I need it for my next step."
    }

    private func store(_ sql: String) throws {
        guard sqlite3_exec(writer, sql, nil, nil, nil) == SQLITE_OK else {
            throw LinkFailure("The invented mail store could not be changed: \(String(cString: sqlite3_errmsg(writer))) in \(sql)")
        }
    }

    private func writeMail(to agent: Agent?, id: String, from sender: String = "builder", senderID: String = MailQueueFixture.builder) throws {
        guard let agent else { return }
        mails += 1
        unread.append(mails)
        try store("""
            INSERT INTO mail(n,recipient,sender,body,timestamp,tag,reply_to,addressed,urgent,msg_id,state,sender_id)
            VALUES(\(mails),'\(agent.harness):\(agent.session)','\(sender)','\(words)',\(Date().timeIntervalSince1970),'storm-\(mails)',
                   \(dice.chance(30) ? "'\(senderID)'" : "NULL"),'\(agent.address)',\(dice.number(0...1)),'\(id)',
                   '\(["active", "parked", "outbound"][dice.number(0...2)])','\(senderID)')
            """)
    }

    /// To several agents, so that the row says who has read it, in one line or in more.
    private func send() throws {
        let names = Set(model.recipients.map(\.name)), chosen = agents.filter { names.contains($0.name) }.prefix(dice.number(1...4))
        guard !chosen.isEmpty, !model.sending else { return }
        let text = "storm-sent-\(mails)"
        for one in chosen { try writeMail(to: one, id: "\(text)-\(one.name)", from: "human", senderID: "human:local") }
        model.selection = Set(chosen.map(\.name))
        model.draft = text
        model.send()
    }
}
