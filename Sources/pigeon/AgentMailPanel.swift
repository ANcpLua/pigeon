import AppKit
import Combine
import OSLog
import SwiftUI
import VitalsClaude
import VitalsCore
import VitalsKernel
import VitalsMail

@MainActor
final class AgentMailModel: ObservableObject {
    struct InboxRow: Identifiable, Codable {
        var id = UUID()
        let message: AgentMailMessage
        var answered = false
        var at = Date()
        /// When one click put it away. The file keeps it like the rest, so a wrong click loses no text for a week.
        var cleared: Date?
    }

    /// Alexander's mail as the file keeps it: agent-mail hands plain mail over once and then forgets it, and this app ends
    /// with its window. An open request comes again with every reading, so it is kept only once it was put away. A week is enough.
    struct Mailbox {
        static let kept: TimeInterval = 7 * 86_400
        private let file: PrivateFile<[InboxRow]>

        init(url: URL = MailLinkFolder().url.appendingPathComponent("mailbox.json")) { file = PrivateFile(url: url) }

        func load(now: Date = Date()) -> [InboxRow] { (file.load() ?? []).filter { now.timeIntervalSince($0.at) < Self.kept } }

        func save(_ rows: [InboxRow], now: Date = Date()) throws {
            try file.save(rows.filter { ($0.message.replyID == nil || $0.cleared != nil) && now.timeIntervalSince($0.at) < Self.kept })
        }
    }

    /// "Me" goes out with a signature that only Touch ID or the login password releases, and agent-mail tells
    /// the agent that it is Alexander's word. "Peer mail" is what any local tool can send.
    enum ComposeMode { case signed, mail }
    private static let log = Logger(subsystem: "dev.ancplua.pigeon", category: "draft")
    typealias Sign = @Sendable (_ text: String, _ recipients: [String]) async throws -> String

    private let client: AgentMailClient
    private let database: MailDatabase
    private let sign: Sign
    /// Whether macOS asks for each message that goes out as **Me**.
    let standing: StandingSend
    private var panelOpen = false
    private var listAgain = false
    private var readAgain = false
    private lazy var observation = AgentMailObservation(
        database: database, apart: min(ScanPace.mail, rosterPause)
    ) { [weak self] roster, inbox in
        switch roster {
        case .names: self?.namesPace.request()
        case .states: self?.statesPace.request()
        case nil: break
        }
        if inbox { self?.readInbox() }
    }
    /// A new name, role or sign-out: only agent-mail can tell what it is, and asking it starts a program.
    private lazy var namesPace = Paced { [weak self] in
        min(ScanPace.names, self?.rosterPause ?? ScanPace.names)
    } action: { [weak self] in
        self?.refreshRoster()
    }
    /// Working agents change who works with every turn. That comes from the reading that noticed it.
    private lazy var statesPace = Paced { [weak self] in
        self?.rosterPause ?? ScanPace.window
    } action: { [weak self] in
        self?.readStates()
    }
    private let rosterPause: Duration
    private var listedAt = Date.distantPast
    var home = ClaudeHome()
    @Published var mode = ComposeMode.signed {
        didSet {
            if mode != oldValue { delivery = nil }
            draftChanged()
        }
    }
    /// Keeps what is begun in Compose across a restart. Nil in checks and previews, which must not touch
    /// Alexander's own draft.
    private let drafts: ComposeDraftStore?
    /// What the draft file holds, nil for no file.
    private var kept: ComposeDraft?
    private var keeping: Task<Void, Never>?
    /// Ticks of a draft from before a restart whose agents the list does not offer yet (`ComposeDraft.settle`).
    private var awaited: Set<String> = []
    /// The agents that a button chose: one for **Message**, several for **Message all**. The filters keep them in the
    /// list while "All agents" is off, so the message reaches a quiet agent without switching the filter off for the
    /// next one to all.
    private var chosen: Set<String> = []
    /// The agy windows whose chat has not begun. agent-mail knows a chat from its first message on.
    @Published private(set) var newWindows: [AgyNewWindow] = []
    /// Replaced by checks and previews, which must not show the windows of the Mac they run on.
    var findNewWindows: @Sendable () -> [AgyNewWindow] = { GeminiSessionStore.windowsWithoutChat() }
    /// The line about a mail that the window put into Compose. While it stands alone nobody has begun a text.
    private var prefilled: String?
    /// The text the window put there is a whole message and can go out as it is.
    private var prefilledIsWhole = false
    /// What the window said about whom that text reaches.
    private var prefilledNote: String?
    /// The request that a draft from before a restart answers, until the inbox has been read.
    private var awaitedReply: String?
    /// What agent-mail says about each chat beside its address, by the address that never changes.
    @Published private(set) var listings: [String: AgentMailListing] = [:]
    /// Activity and subagents by session, for the filters of "All agents".
    @Published private(set) var activity = AgentMailActivity()
    /// "Ignore subagents" and "Ignore agents on this Mac without a response for 60 min or more"; both start on.
    @Published var skipSubagents = true { didSet { keepSelectionToRecipients(); draftChanged() } }
    @Published var skipQuiet = true { didSet { keepSelectionToRecipients(); draftChanged() } }
    let questions: AgentQuestionsModel
    @Published var questionAddress: String?
    @Published var discussion: AgentQuestion?
    @Published var discussionDraft = ""
    @Published private(set) var discussionDelivery: String?
    @Published private(set) var peers: [AgentMailPeer] = []
    /// A sender as the roster names it now. An answer comes from the original address Vitals
    /// asked, and plain mail from the sender's current name.
    func shownName(_ from: String) -> String {
        peers.first { $0.answers(to: from) }?.messagingName ?? from
    }
    @Published private(set) var inbox: [InboxRow] = []
    @Published var selection: Set<String> = [] { didSet { draftChanged() } }
    @Published var toAll = false { didSet { if toAll, toNamed { toNamed = false }; draftChanged() } }
    /// To every chat that Alexander named, and to nobody else. The others leave the list and keep their ticks.
    @Published var toNamed = false { didSet { if toNamed, toAll { toAll = false }; keepSelectionToRecipients(); draftChanged() } }
    /// Nobody is ticked by hand.
    var toEverybody: Bool { toAll || toNamed }
    @Published var requestReply = false { didSet { draftChanged() } }
    /// The message's text, for the views that show it. The page does not observe it, so a letter does not draw the page.
    let text = ComposeText()
    var draft: String {
        get { text.value }
        set {
            text.value = newValue
            // A text that is sent or deleted leaves the file at once, and its ticks stop waiting for their agents.
            if ComposeDraft(text: draft).isEmpty {
                awaitedReply = nil
                // **Message all** begins with an empty text: a letter typed and deleted there unticks nobody.
                if prefilled != "" {
                    awaited = []
                    chosen = []
                    prefilled = nil
                }
                // The line about whom a prefilled message reaches is about that text.
                if let prefilledNote, delivery == prefilledNote { delivery = nil }
                prefilledNote = nil
                keepDraft()
            } else {
                draftChanged()
            }
        }
    }
    /// The window came back after a restart with the keyboard: the view puts it into the text. The focus is
    /// SwiftUI's to give. Set from outside with `makeFirstResponder`, it was gone again on the installed app once
    /// the window had filled, and a letter typed then reached Vitals and not the text (2026-12-26).
    @Published var resumesTyping = false
    /// Whether SwiftUI has the keyboard in the message's text, as the view last said. For the window's log.
    var typingInText = false
    @Published private(set) var replyingTo: InboxRow? { didSet { draftChanged() } }
    @Published private(set) var sending = false
    /// The last message did not reach everybody it was meant for, and the window has not been shown since.
    var hasBadNews = false
    /// Something is under way that would be cut off: the app waits for it before it ends.
    var isBusy: Bool { sending || reading || waking != nil || questions.sending != nil }
    @Published private(set) var listing = false
    @Published private(set) var reading = false
    @Published private(set) var listError: String?
    @Published private(set) var inboxError: String?
    @Published private(set) var delivery: String?
    /// What went out in the last day, newest first, and who has read it.
    @Published private(set) var sent: [SentMail]
    private let sentStore: SentMailStore?
    private let mailbox: Mailbox?
    /// False on a test queue: what is read here leaves agent-mail, and the test window doesn't show it.
    private let readsMailbox: Bool
    /// The message whose sleeping readers are being woken.
    @Published private(set) var waking: SentMail.ID?

    init(client: AgentMailClient = AgentMailClient(), database: MailDatabase = .local,
         questions: AgentQuestionsModel? = nil, rosterPause: Duration = ScanPace.window,
         drafts: ComposeDraftStore? = nil, sentStore: SentMailStore? = nil, mailbox: Mailbox? = nil,
         readsMailbox: Bool = true, standing: StandingSend? = nil, sign: @escaping Sign = AgentMailModel.signWithEnclave) {
        self.sentStore = sentStore
        self.mailbox = mailbox
        self.readsMailbox = readsMailbox
        inbox = mailbox?.load() ?? []
        sent = sentStore?.load() ?? []
        self.rosterPause = rosterPause
        self.client = client
        self.questions = questions ?? AgentQuestionsModel(client: client)
        self.database = database
        self.drafts = drafts
        self.sign = sign
        self.standing = standing ?? StandingSend()
        if let found = drafts?.load() {
            kept = found
            let begun = found.restored
            draft = begun.text
            toAll = begun.toAll
            toNamed = begun.toNamed
            requestReply = begun.requestReply
            skipSubagents = begun.skipSubagents
            skipQuiet = begun.skipQuiet
            mode = begun.signed ? .signed : .mail
            awaited = Set(begun.recipients)
            awaitedReply = begun.replyID
        }
    }

    /// Compose as the file keeps it. A reply is kept for its request alone (`ComposeDraft.replyOnly`).
    var composed: ComposeDraft {
        // A text that the window put there and nobody touched is not begun: its button puts it there again.
        if let prefilled, draft == prefilled, replyingTo == nil { return ComposeDraft(text: "") }
        let whole = ComposeDraft(text: draft, recipients: selection.union(awaited).sorted(), toAll: toAll, toNamed: toNamed,
                                 requestReply: requestReply, skipSubagents: skipSubagents, skipQuiet: skipQuiet,
                                 signed: mode == .signed, replyID: replyingTo?.message.replyID ?? awaitedReply)
        return replyingTo != nil || awaitedReply != nil ? whole.replyOnly : whole
    }

    /// Half a second after the first change the file has the text as it stands then, so typing writes it twice
    /// a second at most and a crash loses no more than that.
    private func draftChanged() {
        guard drafts != nil, keeping == nil else { return }
        keeping = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            // Cancelled: the draft was written meanwhile, for a closing window or a sent message.
            guard !Task.isCancelled else { return }
            self?.keepDraft()
        }
    }

    /// Writes the draft now: when the text is gone, and when the window closes.
    func keepDraft() {
        keeping?.cancel()
        keeping = nil
        guard let drafts else { return }
        let current = composed
        let wanted = current.isEmpty ? nil : current
        guard wanted != kept else { return }
        do {
            try drafts.save(current)
            kept = wanted
        } catch {
            // The window goes on without the file; the next change tries again.
            Self.log.error("draft not kept: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Asks macOS for the message, unless Alexander turned that question off (`StandingKey`).
    private func proof(text: String, recipients: [String]) async throws -> String {
        if let statement = HumanStatement(text: text, recipients: recipients, at: .now), let proof = try standing.key.proof(statement) { return proof }
        return try await sign(text, recipients)
    }

    /// The prompt names how many agents get it and how it begins, so one that Alexander didn't start stands out.
    nonisolated static func signWithEnclave(text: String, recipients: [String]) async throws -> String {
        guard let statement = HumanStatement(text: text, recipients: recipients, at: .now) else {
            throw HumanKeyError.failed("an address can't be signed")
        }
        return try await HumanKey().sign(statement, reason: signReason(text: text, recipients: statement.recipients))
    }

    nonisolated static func signReason(text: String, recipients: [String]) -> String {
        let line = text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        let start = line.count > 60 ? line.prefix(60) + "…" : line[...]
        let who = recipients.count == 1 ? "@" + recipients[0] : "\(recipients.count) agents"
        return "send “\(start)” to \(who) as you"
    }

    func setActivity(_ activity: AgentMailActivity) {
        guard activity != self.activity else { return }
        self.activity = activity
        keepSelectionToRecipients()
    }

    private func keepSelectionToRecipients() {
        guard !toNamed else { return }
        let settled = ComposeDraft.settle(ticked: selection, awaited: awaited, offered: Set(recipients.map(\.name)))
        if settled.awaited != awaited { awaited = settled.awaited }
        if settled.ticked != selection { selection = settled.ticked }
    }

    func setPanelOpen(_ open: Bool) {
        guard open != panelOpen else { return }
        panelOpen = open
        if !open { keepDraft() }
        updateObservation()
    }

    private func updateObservation() {
        questions.setPaused(!panelOpen)
        resetPaces()
        if panelOpen {
            observation.start()
        } else {
            observation.stop()
        }
    }

    private func resetPaces() {
        namesPace.reset()
        statesPace.reset()
    }

    func openQuestions(for address: String? = nil) {
        questionAddress = address
        readInbox()
    }

    /// Turns the window to Compose for one agent, with a line about the mail it is about. Nothing is sent. A text
    /// that is begun already stays, and goes to that agent alone.
    /// - Parameters:
    ///   - peer: The agent, or nil for one of the invented queue, whom no real mail may reach.
    ///   - whole: The text is a message that can go out as it is.
    ///   - asksReply: Whether **Request a reply** is on, nil to leave it as it is.
    ///   - nobody: What the window says when there is no agent to tick.
    ///   - note: What it says when there is one.
    func write(to peer: AgentMailPeer?, orFirst name: String? = nil, beginning reference: String, whole: Bool = false, asksReply: Bool? = nil,
               nobody: String = "This mail is from the test queue, so nobody is ticked.", note: String? = nil) {
        write(toEach: [peer?.name ?? name].compactMap(\.self),
              shown: (peer ?? peers.first { $0.name == name }).map { "@" + $0.messagingName },
              beginning: reference, whole: whole, asksReply: asksReply, nobody: nobody, note: note)
    }

    /// The same for every agent of a column in the menu of Vitals, or of all columns.
    func write(toEach names: [String], beginning reference: String) {
        write(toEach: names, shown: names.count == 1 ? "this agent" : "these \(names.count) agents", beginning: reference, whole: false, asksReply: nil,
              nobody: "Tick the agents it is for.", note: nil)
    }

    /// - Parameter shown: What the window calls them, nil when it does not know the agent.
    private func write(toEach names: [String], shown: String?, beginning reference: String, whole: Bool, asksReply: Bool?,
                       nobody: String, note: String?) {
        resumesTyping = true
        guard !sending, ComposeDraft(text: draft).isEmpty || draft == prefilled else {
            // A text that is begun stays and goes to whom the button is for. An answer keeps its request.
            guard !sending, replyingTo == nil, !names.isEmpty, let shown else {
                delivery = "The message you had begun is still here. Send it or delete its text, then press the button again."
                return
            }
            tickOnly(names)
            delivery = "The text you had begun is still here and goes to \(shown) now."
            return
        }
        cancelReply()
        delivery = names.isEmpty ? nobody : note
        draft = reference
        prefilled = reference
        prefilledNote = delivery
        prefilledIsWhole = whole
        if let asksReply { requestReply = asksReply }
        tickOnly(names)
    }

    private func tickOnly(_ names: [String]) {
        toAll = false
        toNamed = false
        chosen = Set(names)
        selection = []
        // The list may not offer an agent yet: its tick comes with the roster.
        awaited = chosen
        keepSelectionToRecipients()
    }

    /// The text that **Message** on an agent's card begins with, in Alexander's words. The agent answers in its own
    /// chat: a reply through agent-mail would be a tool call.
    static let keepWarm = "Just reply with a dot like so \".\" no summary, no tool calls, to keep your cache warm."

    /// What the message meets, while it goes to one agent.
    var contact: (name: String, state: MailContact)? {
        guard replyingTo == nil, !toEverybody, selection.count == 1 || selection.isEmpty && chosen.count == 1,
              let name = selection.first ?? chosen.first, let peer = peers.first(where: { $0.name == name }) else { return nil }
        let listing = peer.harnessKind == .claude ? listings[name] : nil
        let cold = listing?.cache.flatMap { cache -> (idle: TimeInterval, tokens: Int)? in
            // It was warm for so many seconds more when agent-mail said so.
            let left = (cache.remainingSeconds ?? 0) - Date.now.timeIntervalSince(listedAt)
            guard !cache.warm || left <= 0 else { return nil }
            return (activity.lastActive(peer).map { Date.now.timeIntervalSince($0) } ?? listing?.idleSeconds ?? 0, cache.recacheTokens)
        }
        return (peer.messagingName, MailContact(peer, cold: cold))
    }

    func chat(about question: AgentQuestion) {
        discussion = question
        discussionDraft = ""
        discussionDelivery = nil
    }

    var discussionMessage: String {
        guard let discussion else { return "" }
        return "About @\(discussion.id.address)’s question “\(discussion.prompt)”\n" + discussionDraft
    }

    var canSendDiscussion: Bool {
        discussion != nil && !sending && !working.isEmpty && discussionMessage.utf8.count <= 16_000
            && !discussionDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func sendDiscussion() {
        guard canSendDiscussion else { return }
        let text = discussionMessage
        sending = true
        Task {
            defer { sending = false }
            do {
                let receipt = try await client.broadcast(text: text)
                let names = receipt.acceptedByLocalInbox.map { "@" + $0 }
                discussionDelivery = names.isEmpty ? "No inbox accepted the message."
                    : "Accepted by " + names.joined(separator: ", ") + "."
                if !receipt.acceptedByLocalInbox.isEmpty {
                    discussion = nil
                    discussionDraft = ""
                }
            } catch { discussionDelivery = error.localizedDescription }
        }
    }

    var working: [AgentMailPeer] {
        peers.filter { $0.live && $0.name != "human" }
    }
    /// Who Compose lists and "All agents" writes to: every inbox on this Mac but `@human` that agent-mail can deliver to,
    /// within the filters, and who is left out and why. "Only renamed agents" is the same among the named ones. Unlike a broadcast, this reaches idle agents too, one
    /// direct mail each.
    /// Web and cloud chats are not there, and nothing says so: Alexander does not want to see them ignored (2026-12-29).
    /// One that a text goes to is there all the same: from **Message** at a mail, a line of a checklist, or a begun text that came back.
    /// So is a quiet one with a tick: the two filters are about "All agents" (Alexander, 2026-12-04).
    var audience: AgentMailAudience {
        AgentMailRecipients.audience(peers, activity: activity,
                                     filter: AgentMailRecipientFilter(skipSubagents: skipSubagents, skipQuiet: skipQuiet, skipWeb: true,
                                                                      onlyNamed: toNamed, chosen: toEverybody ? [] : chosen.union(selection).union(awaited)),
                                     now: .now)
    }
    var recipients: [AgentMailPeer] { audience.members.map(\.peer) }
    var canSend: Bool {
        !sending && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (prefilledIsWhole || draft != prefilled)
            && draft.utf8.count <= 16_000
            && (replyingTo != nil || (toEverybody ? !recipients.isEmpty : !selection.isEmpty))
    }

    /// The mail that is on its way has changed: what is no longer there was read.
    func follow(_ queue: MailQueue, began: Date) {
        var now = SentMailStore.current(sent)
        for index in now.indices { now[index].follow(queue, began: began) }
        if now != sent { keep(now) }
    }

    /// Who has not read this message and sleeps so that no mail wakes them.
    func sleepers(_ mail: SentMail) -> [AgentMailPeer] {
        mail.recipients.filter { $0.state != .read && $0.state != .removed }.compactMap { one in
            peers.first { "\($0.harness):\($0.session)" == one.inboxID }
        }.filter(ChatWaker.canWake)
    }

    /// Alexander pressed **Wake** beside the message.
    func wake(_ mail: SentMail) {
        guard waking == nil else { return }
        let asked = sleepers(mail)
        guard !asked.isEmpty else { return }
        waking = mail.id
        Task {
            let woken = await ChatWaker.wake(asked)
            waking = nil
            let missed = asked.filter { one in !woken.contains { $0.name == one.name } }.map { "@" + $0.messagingName }
            delivery = missed.isEmpty ? "Told to start: " + woken.map { "@" + $0.messagingName }.joined(separator: ", ")
                    + ". “From you” says when they have read your message."
                : "Could not wake \(missed.joined(separator: ", ")). The message waits there. Write in that chat to wake them."
        }
    }

    private func keep(_ mails: [SentMail]) {
        sent = mails
        do { try sentStore?.save(mails) } catch {
            Self.log.error("sent mail not kept: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Undo put a mail back, and it goes out again under another ID.
    func noteRenamed(_ old: String, to new: String) {
        var now = sent
        for index in now.indices { now[index].renamed(old, to: new) }
        if now != sent { keep(now) }
    }

    /// The newest message to that agent is the one that came back.
    private func noteUndelivered(_ name: String) {
        guard let index = sent.firstIndex(where: { $0.recipients.contains { $0.name == name } }) else { return }
        var now = sent
        now[index].undelivered(to: name)
        keep(now)
    }

    func refreshRoster() {
        guard !listing else { listAgain = true; return }
        listing = true
        Task {
            defer {
                listing = false
                if listAgain { listAgain = false; refreshRoster() }
            }
            do {
                let found = try await client.listings()
                let listed = found.map(\.peer)
                let details = Dictionary(found.map { ($0.peer.name, $0) }, uniquingKeysWith: { first, _ in first })
                if details != listings { listings = details }
                listedAt = .now
                show(observation.states.flatMap(listed.taking) ?? listed)
                await readActivity()
                listError = nil
            } catch { listError = error.localizedDescription }
        }
    }

    private func readStates() {
        guard let states = observation.states, let updated = peers.taking(states) else { return namesPace.request() }
        show(updated)
        Task { await readActivity() }
    }

    /// When each chat last worked, from its conversation's file. agent-mail says it only of chats that work or that mail
    /// wakes, and the sleeping ones are those that would be taken for quiet without it.
    private func readActivity() async {
        let peers = peers, home = home, listings = listings, listedAt = listedAt
        let found = await Task.detached(priority: .utility) {
            AgentMailActivity(subagentSessions: GeminiSessionStore.subagentIDs(),
                              lastActive: Self.lastActive(peers, listings: listings, listedAt: listedAt, home: home))
        }.value
        setActivity(found)
        await readNewWindows()
    }

    /// Nothing tells of an agy window that was just opened. So this looks with each reading of the list, and when
    /// Alexander comes back to the window.
    func readNewWindows() async {
        let find = findNewWindows
        let found = await Task.detached(priority: .utility) { find() }.value
        if found != newWindows { newWindows = found }
    }

    private func show(_ updated: [AgentMailPeer]) {
        if peers != updated { peers = updated }
        questions.update(peers: updated)
        keepSelectionToRecipients()
    }

    /// One look at each conversation's file, and at agent-mail's word where there is none.
    nonisolated static func lastActive(_ peers: [AgentMailPeer], listings: [String: AgentMailListing] = [:], listedAt: Date = .now,
                                       home: ClaudeHome = ClaudeHome()) -> [String: Date] {
        var last: [String: Date] = [:]
        // One moment for all who work, and the same for a minute: they stay in their order, and the page is not drawn for it.
        let now = Date(timeIntervalSinceReferenceDate: (Date.now.timeIntervalSinceReferenceDate / 60).rounded(.down) * 60)
        for peer in peers {
            let session = peer.session.lowercased()
            let file: URL? = switch peer.harnessKind {
            case .claude: ColdWake.transcript(of: peer, home: home)
            case .agy: GeminiHome().transcriptURL(for: session)
            default: nil
            }
            if peer.live { last[session] = now }
            else if let at = peer.lastCallAt { last[session] = at }
            else if let file, let at = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date { last[session] = at }
            else if let idle = listings[peer.name]?.idleSeconds { last[session] = listedAt.addingTimeInterval(-idle) }
        }
        return last
    }

    func readInbox() {
        guard readsMailbox else { return }
        guard !reading else { readAgain = true; return }
        reading = true
        Task {
            defer {
                reading = false
                if readAgain { readAgain = false; readInbox() }
            }
            do {
                // --human read returns all pending records, including previously seen requests.
                let batch = try await client.read(retainingReplies: true)
                appendMessages(batch)
                inboxError = nil
            } catch { inboxError = error.localizedDescription }
        }
    }

    private func appendMessages(_ batch: [AgentMailMessage]) {
        struct ReplyKey: Hashable {
            let from: String
            let requestID: String
            init?(_ message: AgentMailMessage) {
                guard let id = message.inReplyTo else { return nil }
                from = message.from
                requestID = id
            }
        }
        var known = Set(inbox.compactMap { $0.message.replyID })
        var received = Set(inbox.compactMap { ReplyKey($0.message) })
        let fresh = batch.compactMap { message -> InboxRow? in
            if let key = message.replyID, !known.insert(key).inserted { return nil }
            if let key = ReplyKey(message), !received.insert(key).inserted { return nil }
            return InboxRow(message: message)
        }
        if !fresh.isEmpty {
            inbox.append(contentsOf: fresh)
            keepMailbox()
        }
        for row in fresh { row.message.unreached.map(noteUndelivered) }
        for message in batch { questions.onReply(message) }
        // A reply begun before a restart finds its request again. The inbox lists every open request each time
        // it is read, so one that is missing now has been answered or closed, and the text stays in Compose
        // with nobody chosen.
        if let wanted = awaitedReply {
            awaitedReply = nil
            if replyingTo == nil, let row = inbox.first(where: { $0.message.replyID == wanted && !$0.answered }) {
                replyingTo = row
            } else {
                draftChanged()
            }
        }
    }

    private func keepMailbox() {
        do { try mailbox?.save(inbox) } catch {
            Self.log.error("mail not kept: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: One click for a whole list (AnswerAll.swift)

    /// Answers everybody under "For you" and empties the list. A mail whose sender could not be written to stays, and so does
    /// the one that is being answered above.
    func answerForYou() {
        guard !sending else { return }
        let plan = AnswerAll.plan(inbox.filter { $0.cleared == nil && $0.id != replyingTo?.id }, peers: peers)
        sendAnswers(plan.answers, .forYou, leftOut: plan.ended.map { ($0, "ended, so only put away") }) { [weak self] taken in
            guard let self else { return }
            let done = Set(plan.silent + taken.flatMap(\.rows))
            for index in inbox.indices where done.contains(inbox[index].id) { inbox[index].cleared = Date() }
            keepMailbox()
        }
    }

    /// Answers the senders of mail that its recipients have not read. Their mail stays where it is.
    /// - Parameter senders: Their inboxes, as agent-mail's store names them.
    /// - Parameter reached: Gets those that have their answer.
    func answer(_ senders: [String], reached: @escaping @MainActor (Set<String>) -> Void = { _ in }) {
        guard !sending else { return }
        let wanted = senders.compactMap { id in peers.first { AnswerAll.inboxID($0) == id } }
        sendAnswers(wanted.map { AnswerAll.Answer(peer: $0) }, .notRead) { taken in reached(Set(taken.map { AnswerAll.inboxID($0.peer) })) }
    }

    /// Puts Alexander's own mail away without an answer (**Clear all**). An open request goes on waiting for one.
    func putAway(_ at: Date) {
        for index in inbox.indices where inbox[index].cleared == nil && inbox[index].id != replyingTo?.id { inbox[index].cleared = at }
        keepMailbox()
    }

    /// Lists what went away at that moment again.
    func takeBack(_ at: Date) {
        for index in inbox.indices where inbox[index].cleared == at { inbox[index].cleared = nil }
        keepMailbox()
    }

    /// Empties "From you". What was sent still arrives.
    func clearSent() {
        guard waking == nil else { return }
        keep([])
    }

    /// One click is enough: the answers go out as peer mail while macOS asks for each message, and signed as Alexander's while
    /// they have turned that off. As peer mail, agents asked whether it was them (2026-12-29).
    private func sendAnswers(_ answers: [AnswerAll.Answer], _ words: AnswerAll.Words, leftOut: [(name: String, reason: String)] = [],
                             then settle: @escaping @MainActor ([AnswerAll.Answer]) -> Void) {
        sending = true
        delivery = nil
        Task {
            let standing = standing.key
            var report = AgentMailDeliveryReport(signed: !standing.asks, leftOut: leftOut)
            var taken: [AnswerAll.Answer] = [], recipients: [SentMail.Recipient] = []
            for answer in answers {
                let name = answer.peer.messagingName, text = words.text(for: name)
                func note(_ outcome: AgentMailDeliveryReport.Outcome) {
                    let entry = AgentMailDeliveryReport.Entry(name: name, hosted: answer.peer.harnessKind == .cloud, outcome: outcome)
                    // Two requests of one agent are two answers and one name.
                    if !report.entries.contains(entry) { report.entries.append(entry) }
                }
                do {
                    let proof = try HumanStatement(text: text, recipients: [answer.peer.name], at: .now).flatMap(standing.proof)
                    let receipt = if let request = answer.request { try await client.reply(to: request, text: text, proof: proof) }
                        else { try await client.send(to: answer.peer.name, text: text, proof: proof) }
                    guard !receipt.acceptedByLocalInbox.isEmpty else { note(.refused("no acceptance")); continue }
                    note(.accepted(state: receipt.state, nudge: receipt.nudge))
                    taken.append(answer)
                    if let id = receipt.id { recipients.append(.init(name: name, inboxID: AnswerAll.inboxID(answer.peer), messageID: id)) }
                } catch {
                    note(.refused(error.localizedDescription))
                }
            }
            if let first = recipients.first { keep([SentMail(text: words.text(for: first.name), recipients: recipients)] + sent) }
            settle(taken)
            delivery = report.entries.isEmpty && leftOut.isEmpty ? nil : report.text
            hasBadNews = taken.count < answers.count
            sending = false
        }
    }

    func beginReply(_ row: InboxRow) {
        awaitedReply = nil
        replyingTo = row
        delivery = nil
    }

    func cancelReply() {
        awaitedReply = nil
        replyingTo = nil
    }

    func send() {
        guard canSend else { return }
        let text = draft
        let reply = replyingTo
        let all = toEverybody
        let requested = requestReply
        let audience = self.audience
        let reachable = audience.members.map(\.peer.name)
        // A tick can be older than the list: an agent that went out of reach since gets nothing, and the
        // receipt names it. Until 2026-12-26 it got the mail while the window showed it under "Left out".
        // So can a tick from before a restart whose agent the list has not offered since.
        let chosen = selection.union(awaited).sorted()
        let lapsed = reply == nil && !all ? chosen.filter { !reachable.contains($0) } : []
        let targets = reply.map { [$0.message.from] } ?? (all ? reachable : chosen.filter(reachable.contains))
        selection.subtract(lapsed)
        awaited.subtract(lapsed)
        let signed = mode == .signed
        // The receipt names each inbox as the list does, by its number, and not by the address the mail went to.
        let roster = peers
        func entry(_ name: String, _ outcome: AgentMailDeliveryReport.Outcome) -> AgentMailDeliveryReport.Entry {
            let peer = roster.first { $0.name == name } ?? roster.first { $0.answers(to: name) }
            return .init(name: peer?.messagingName ?? name, hosted: peer?.harnessKind == .cloud, outcome: outcome)
        }
        var recipients: [SentMail.Recipient] = []
        func note(_ name: String, _ receipt: AgentMailReceipt) {
            guard let id = receipt.id, let peer = roster.first(where: { $0.name == name }) ?? roster.first(where: { $0.answers(to: name) }) else { return }
            recipients.append(.init(name: peer.messagingName, inboxID: "\(peer.harness):\(peer.session)", messageID: id))
        }
        // The receipt says, too, whom the message did not go to: for "All agents" everybody left out, and of the
        // agents ticked by name those that can't get it any more.
        let skipped = audience.leftOut.filter { all || lapsed.contains($0.peer.name) }
        let unlisted = lapsed.filter { name in !skipped.contains { $0.peer.name == name } }
        var missing = skipped.map { (name: $0.peer.messagingName, reason: $0.reason(now: .now)) }
        for name in unlisted {
            missing.append((roster.first { $0.name == name }?.messagingName ?? name, "not reachable any more"))
        }
        var report = AgentMailDeliveryReport(signed: signed, leftOut: reply != nil ? [] : missing)
        guard !targets.isEmpty else {
            delivery = report.text
            return
        }
        sending = true
        delivery = nil
        Task {
            defer {
                sending = false
                keepDraft()
                if !recipients.isEmpty { keep([SentMail(text: text, recipients: recipients)] + sent) }
            }
            let proof: String?
            do {
                proof = signed ? try await self.proof(text: text, recipients: targets) : nil
            } catch {
                // Without the signature nothing goes out.
                delivery = error.localizedDescription
                hasBadNews = true
                return
            }
            if let reply {
                do {
                    let receipt: AgentMailReceipt
                    if let key = reply.message.replyID {
                        receipt = try await client.reply(to: key, text: text, proof: proof)
                    } else {
                        receipt = try await client.send(to: reply.message.from, text: text, proof: proof)
                    }
                    if receipt.acceptedByLocalInbox.isEmpty {
                        report.entries.append(entry(reply.message.from, .refused("no acceptance")))
                    } else {
                        report.entries.append(entry(reply.message.from, .accepted(state: receipt.state, nudge: receipt.nudge)))
                        note(reply.message.from, receipt)
                        if let index = inbox.firstIndex(where: { $0.id == reply.id }) { inbox[index].answered = true }
                        replyingTo = nil
                    }
                } catch {
                    report.entries.append(entry(reply.message.from, .refused(error.localizedDescription)))
                }
            } else {
                // One direct mail each, so idle agents are reached too. A refusal skips that agent, and the rest
                // still get the mail.
                for name in targets {
                    do {
                        let receipt = try await client.send(to: name, text: text, requestReply: requested, proof: proof)
                        if receipt.acceptedByLocalInbox.contains(name) {
                            report.entries.append(entry(name, .accepted(state: receipt.state, nudge: receipt.nudge)))
                            note(name, receipt)
                            if !all { selection.remove(name) }
                        } else {
                            report.entries.append(entry(name, .refused("no acceptance")))
                        }
                    } catch {
                        report.entries.append(entry(name, .refused(error.localizedDescription)))
                    }
                }
            }
            delivery = report.text
            hasBadNews = report.accepted.count < report.entries.count
            // The draft stays while somebody chosen by name has not got it: Send then tries those again.
            let missed = report.entries.count - report.accepted.count
            if !report.accepted.isEmpty, all || reply != nil || missed == 0 {
                prefilled = nil
                draft = ""
            }
        }
    }
}

/// The text of the message alone. As one more value of `AgentMailModel` it drew the whole page with every letter.
@MainActor
final class ComposeText: ObservableObject {
    @Published fileprivate(set) var value = ""
}

@MainActor
final class AgentMailPanel: NSPanel {
    private let model: AgentMailModel
    /// The mail between agents and Alexander's own, below the message.
    let mail: MailQueueModel
    private var inboxWatch: AnyCancellable?
    private let renewal: Renewal
    private var sentWatch: AnyCancellable?
    private var answerWatch: AnyCancellable?
    private var queueWatch: AnyCancellable?
    var onClose: (() -> Void)?
    /// Where the window's place and size are kept. Checks pass none.
    private let defaults: UserDefaults?
    private static let log = Logger(subsystem: "dev.ancplua.pigeon", category: "window")

    init(model: AgentMailModel, mail: MailQueueModel, renewal: Renewal? = nil, remembering defaults: UserDefaults? = nil) {
        self.model = model
        self.renewal = renewal ?? Renewal(path: nil)
        self.mail = mail
        self.defaults = defaults
        super.init(contentRect: NSRect(x: 0, y: 0, width: 860, height: 900),
                   styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        title = mail.isTestQueue ? "Message agents · test queue" : "Message agents"
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        contentMinSize = NSSize(width: 700, height: 760)
        mail.isInView = { [weak self] in self?.isInView == true }
        mail.lockChanged = { [weak self] lock in self?.level = AgentMailPanel.level(for: lock) }
        level = AgentMailPanel.level(for: mail.lock)
        // The list draws the mailbox from its own model, so that a letter typed above redraws no row of it.
        // On a test queue Alexander's mailbox stays out, so that a proof and its pictures show invented mail alone.
        if !mail.isTestQueue {
            inboxWatch = model.$inbox.sink { [weak mail] rows in mail?.inbox = rows.filter { $0.cleared == nil } }
            answerWatch = model.$inbox.combineLatest(model.$peers, model.$sending).sink { [weak mail] rows, peers, sending in
                guard let mail else { return }
                let agents = AnswerAll.plan(rows.filter { $0.cleared == nil }, peers: peers).agents
                if mail.forYouAgents != agents { mail.forYouAgents = agents }
                let takers = AnswerAll.takers(peers)
                if mail.takers != takers { mail.takers = takers }
                // Before the first list of agents nobody can tell who ended.
                let ready = !sending && !peers.isEmpty
                if mail.canAnswer != ready { mail.canAnswer = ready }
            }
            mail.answerForYou = { [weak model] in model?.answerForYou() }
            mail.clearSent = { [weak model] in model?.clearSent() }
            mail.putAway = { [weak model] in model?.putAway($0) }
            mail.takeBack = { [weak model] in model?.takeBack($0) }
            mail.answerNotRead = { [weak model, weak mail] senders in model?.answer(senders) { mail?.noteAnswered($0) } }
        }
        // What this window sent, and the store's word on it.
        // Not on a test queue: its store knows none of these mails and would call them all read.
        if !mail.isTestQueue {
        sentWatch = model.$sent.combineLatest(model.$peers, model.$waking).sink { [weak mail, weak model] sent, _, waking in
            // The model has the new values once this is over.
            Task { @MainActor in
                mail?.sent = sent
                mail?.waking = waking
                mail?.canWake = Set(sent.filter { model?.sleepers($0).isEmpty == false }.map(\.id))
            }
        }
        mail.wake = { [weak model] in model?.wake($0) }
        queueWatch = mail.queueRead.sink { [weak model] reading in model?.follow(reading.queue, began: reading.began) }
        mail.renamed = { [weak model] old, new in model?.noteRenamed(old, to: new) }
        }
        let isTestQueue = mail.isTestQueue
        mail.reply = { [weak model] row in
            guard let model, !model.sending else { return }
            // Nobody asked an invented question, so no agent may get an answer to it.
            guard !isTestQueue else { return model.write(to: nil, beginning: "About the invented question: ") }
            model.beginReply(row)
            model.resumesTyping = true
        }
        contentView = makeContentView()
        center()
        // In the menu app the window keeps its place and size across restarts. The name is new since the
        // window holds the mail too: the size saved for the old one is too low for both.
        if defaults != nil { setFrameAutosaveName("MessagesPanel") }
    }

    /// Unlocked, the window lies among the other applications' windows, and a click in one of them
    /// covers it. Locked, it floats above them as the clipboard panel does, until it is closed.
    static func level(for lock: WindowLock) -> NSWindow.Level {
        lock.isLocked ? .floating : .normal
    }

    private func makeContentView() -> NSView {
        NSHostingView(rootView: AgentMailBrowser(model: model, questions: model.questions, mail: mail, renewal: renewal))
    }

    override var canBecomeKey: Bool { true }

    /// - Parameter activating: False leaves the application in front where it is; the checks use it.
    func open(activating: Bool = true) {
        if !(contentView is NSHostingView<AgentMailBrowser>) { contentView = makeContentView() }
        model.setPanelOpen(true)
        model.hasBadNews = false
        mail.onOpen()
        guard activating else { return orderFront(nil) }
        makeKeyAndOrderFront(nil)
        // A status-menu selection can leave the other application active.
        // Raise the composer once at its current level; pinning remains independent.
        orderFrontRegardless()
        // Whoever opens the window wants to write, so the keyboard goes into the message's text. On 2026-12-27
        // the window had the keyboard after its button, and a letter typed then reached Vitals and no text.
        model.resumesTyping = true
        sayState("opened")
    }

    /// What an agent can read without the screen, now and 2 and 8 seconds later: `log show --last 5m --predicate
    /// 'subsystem == "dev.ancplua.pigeon" AND category == "window"'`. On 2026-12-26 the window came back
    /// key after two real updates and letters typed then did not reach the text, which no check showed. No text
    /// is logged, and a check's window says nothing: its lines stood between the app's on 2026-12-27.
    private func sayState(_ moment: String) {
        guard defaults === UserDefaults.standard else { return }
        logState(moment)
        for seconds in [2, 8] {
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(seconds))
                self?.logState("\(moment), \(seconds) s later")
            }
        }
    }

    private func logState(_ moment: String) {
        let responder = firstResponder.map { String(describing: type(of: $0)) } ?? "none"
        Self.log.notice("""
            \(moment, privacy: .public): key \(self.isKeyWindow, privacy: .public), visible \(self.isVisible, privacy: .public), \
            first responder \(responder, privacy: .public), \
            focus in text \(self.model.typingInText, privacy: .public), app active \(NSApp.isActive, privacy: .public)
            """)
    }

    override func becomeKey() {
        super.becomeKey()
        noteKeyboardPlace()
        Task { await model.readNewWindows() }
    }

    override func resignKey() {
        super.resignKey()
        noteKeyboardPlace()
    }

    override func close() {
        model.setPanelOpen(false)
        mail.onClose()
        super.close()
        onClose?()
        // Release the SwiftUI hosting graph while preserving the model's draft and inbox.
        Task { @MainActor [weak self] in
            guard let self, !self.isVisible else { return }
            self.contentView = nil
        }
    }

    // MARK: Keyboard

    /// Marks the view that holds the mail's text, so that the window knows it among other texts.
    static let textIdentifier = NSUserInterfaceItemIdentifier("mailQueue.text")

    /// Where the keyboard is, from what has it in a window that is or is not the key window.
    static func keyboardPlace(isKey: Bool, responder: NSResponder?, list: NSView?) -> MailQueueModel.KeyboardPlace {
        guard isKey, let responder else { return .elsewhere }
        if responder === list { return .list }
        if (responder as? NSView)?.identifier == textIdentifier { return .text }
        return .elsewhere
    }

    override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        // The keyboard went to a view by a key or a click: nothing is owed to a pressed button any more.
        if responder is NSView { keyboardWish = nil }
        let made = super.makeFirstResponder(responder)
        noteKeyboardPlace()
        return made
    }

    /// Where the keyboard goes when a button is pressed while it has the keyboard and then leaves
    /// the window. macOS leaves the keyboard with no view then: after Space on **Remove** no
    /// frame was to be seen on the Mac, and Tab began at the list again (2026-12-26).
    enum KeyboardHeir: Equatable {
        /// The button with this title, once it is in the window.
        case button(String)
        case text
        case list
    }

    private var keyboardWish: (heir: KeyboardHeir, since: Date)?

    /// A button was pressed while it had the keyboard.
    func keyboardFollows(_ heir: KeyboardHeir) {
        keyboardWish = (heir, Date())
        grantKeyboardWish()
    }

    /// Gives the keyboard to the view a pressed button named, if it is in the window by now. A
    /// button calls this when it arrives. A wish nothing answered within two seconds is dropped,
    /// so that no later button takes the keyboard for a press long ago.
    func grantKeyboardWish() {
        guard keyboardWish != nil else { return }
        // Buttons come and go inside a SwiftUI update: look once it is over.
        Task { @MainActor [weak self] in
            guard let self, let wish = self.keyboardWish else { return }
            guard Date().timeIntervalSince(wish.since) < 2 else {
                self.keyboardWish = nil
                return
            }
            guard let view = self.view(for: wish.heir) else { return }
            self.keyboardWish = nil
            _ = self.makeFirstResponder(view)
        }
    }

    /// The list of mail. The agents to write to, and open questions, are lists above it.
    var mailList: NSView? {
        func views(in view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views(in:)) }
        return contentView.map(views(in:))?.last { $0 is NSTableView }
    }

    /// The buttons in the list: above "For you", "From you" and "Not read yet", and **Wake** below a message. AppKit counts
    /// nothing inside a list among the stops for Tab, so on 2026-12-29 Tab went from the list to the mail's text past them.
    private func listButtons(in list: NSView) -> [NSView] {
        func views(in view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views(in:)) }
        // The heading that stays at the top while its rows scroll hangs beside the list, in the scroll view.
        return views(in: list.enclosingScrollView ?? list).filter { $0 is MailQueueKeyButton && $0.canBecomeKeyView }
            .sorted { $0.convert($0.bounds, to: list).minY < $1.convert($1.bounds, to: list).minY }
    }

    private var isWalking = false

    /// Tab goes from the list to its buttons, from top to bottom, and then on from the list. Shift-Tab comes back that way.
    private func walk(from view: NSView?, forward: Bool, on step: (NSView?) -> Void) {
        guard !isWalking, let list = mailList else { return step(view) }
        isWalking = true
        defer { isWalking = false }
        let stops = [list] + listButtons(in: list)
        func stop(at index: Int) {
            _ = makeFirstResponder(stops[index])
            stops[index].scrollToVisible(stops[index].bounds)
        }
        guard let index = stops.firstIndex(where: { $0 === view }) else {
            step(view)
            if !forward, firstResponder === list, stops.count > 1 { stop(at: stops.count - 1) }
            return
        }
        if forward, index + 1 < stops.count { return stop(at: index + 1) }
        if !forward, index > 0 { return index == 1 ? _ = makeFirstResponder(list) : stop(at: index - 1) }
        if index > 0 { _ = makeFirstResponder(list) }
        step(list)
    }

    override func selectNextKeyView(_ sender: Any?) {
        walk(from: firstResponder as? NSView, forward: true) { _ in super.selectNextKeyView(sender) }
    }

    override func selectPreviousKeyView(_ sender: Any?) {
        walk(from: firstResponder as? NSView, forward: false) { _ in super.selectPreviousKeyView(sender) }
    }

    override func selectKeyView(following view: NSView) {
        walk(from: view, forward: true) { super.selectKeyView(following: $0 ?? view) }
    }

    override func selectKeyView(preceding view: NSView) {
        walk(from: view, forward: false) { super.selectKeyView(preceding: $0 ?? view) }
    }

    private func view(for heir: KeyboardHeir) -> NSView? {
        func views(in view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views(in:)) }
        let all = contentView.map(views(in:)) ?? []
        switch heir {
        case .button(let title):
            return all.first { view in
                guard let button = view as? MailQueueKeyButton else { return false }
                return button.title == title && button.canBecomeKeyView
            }
        case .text:
            return all.first { $0.identifier == Self.textIdentifier }
        case .list:
            return mailList
        }
    }

    private func noteKeyboardPlace() {
        // The keyboard can move inside a SwiftUI update, which must not publish: tell the model after it.
        Task { @MainActor [weak self] in
            guard let self else { return }
            let place = Self.keyboardPlace(isKey: self.isKeyWindow, responder: self.firstResponder, list: self.mailList)
            if self.mail.keyboard != place { self.mail.keyboard = place }
        }
    }

    override func cancelOperation(_ sender: Any?) {
        close()
    }

    // An accessory app has no Edit menu to forward these shortcuts to the text.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command {
            if event.charactersIgnoringModifiers == "w" { close(); return true }
            if event.charactersIgnoringModifiers == "l" { mail.toggleLock(); return true }
            if let editor = firstResponder as? NSTextView {
                switch event.charactersIgnoringModifiers {
                case "a": editor.selectAll(nil)
                case "c": editor.copy(nil)
                case "v": editor.paste(nil)
                case "x": editor.cut(nil)
                default: return super.performKeyEquivalent(with: event)
                }
                return true
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}

private typealias MailViewState<Value> = SwiftUI.State<Value>

private struct AgentMailBrowser: View {
    @ObservedObject var model: AgentMailModel
    @ObservedObject var questions: AgentQuestionsModel
    let mail: MailQueueModel
    let renewal: Renewal
    @FocusState private var typing: Bool

    init(model: AgentMailModel, questions: AgentQuestionsModel, mail: MailQueueModel, renewal: Renewal) {
        self.renewal = renewal
        self._model = ObservedObject(wrappedValue: model)
        self._questions = ObservedObject(wrappedValue: questions)
        self.mail = mail
    }

    /// Questions stand on the page only while there are some, or while one agent's are asked for.
    private var showsQuestions: Bool { !questions.pending.isEmpty || model.questionAddress != nil }

    /// One page without tabs since 2026-12-27: what agents ask on top, then the message, then the mail.
    var body: some View {
        GeometryReader { space in page(height: space.size.height) }
            .onChange(of: model.resumesTyping, initial: true) { _, resume in
                guard resume else { return }
                typing = true
                model.resumesTyping = false
            }
            .onChange(of: typing, initial: true) { _, focused in model.typingInText = focused }
            .sheet(item: $model.discussion) { question in discussionSheet(question) }
    }

    /// The message's share of the page as Alexander left it. Until they move the line it is fixed, so that the mail below keeps
    /// its place whatever stands above it, and the mail has the larger share: a mail with its buttons needs it.
    @AppStorage("MessageShare") private var share = 0.0

    private func page(height: CGFloat) -> some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                RenewalLine(renewal: renewal)
                HStack {
                    Text("Write to agents").font(.headline).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button {
                        model.refreshRoster()
                        model.readInbox()
                    } label: { Image(systemName: "arrow.clockwise") }
                        .help("Refresh agents and mail")
                        .accessibilityLabel("Refresh agents and mail")
                        .disabled(model.listing || model.reading)
                    MessagesLock(mail: mail)
                }
                if showsQuestions {
                    AgentQuestionsView(questions: questions, address: $model.questionAddress, chat: model.chat)
                        .disabled(model.sending)
                        .frame(height: 150)
                    Divider()
                }
                if let result = model.discussionDelivery, model.discussion == nil { Text(result).font(.callout) }
                if let error = model.inboxError { Text(error).foregroundStyle(.red) }
                // On one line over both columns: stacked over the agents, they left no room to see two of them.
                if model.replyingTo == nil {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 16) { whom; filters }
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 16) { whom }
                            HStack(spacing: 16) { filters }
                        }
                    }
                    .disabled(model.sending)
                }
                HSplitView {
                    VStack(alignment: .leading, spacing: 8) {
                        if let reply = model.replyingTo {
                            Text("Reply to untrusted peer").foregroundStyle(.secondary)
                            Text("@" + model.shownName(reply.message.from)).font(.headline).textSelection(.enabled)
                            Text(reply.message.text).lineLimit(5)
                            Button("Cancel reply") { model.cancelReply() }
                            Spacer()
                        } else {
                            if let error = model.listError { Text(error).foregroundStyle(.red) }
                            let audience = model.audience
                            let all = model.toNamed ? "Only renamed agents" : "All agents"
                            // Above the list, where it shows without scrolling; the reasons stand in the list.
                            if !audience.leftOut.isEmpty {
                                Label("\(all) leaves out \(audience.leftOut.count): "
                                      + audience.leftOut.map { "@" + $0.peer.messagingName }.joined(separator: ", "),
                                      systemImage: "nosign")
                                    .font(.callout).lineLimit(1)
                                    .accessibilityLabel("\(all) leaves out: " + audience.leftOut.map {
                                        "@\($0.peer.messagingName), \($0.reason(now: .now))"
                                    }.joined(separator: "; "))
                            }
                            // A chat that has not begun has no name.
                            let newWindows = model.toNamed ? [] : model.newWindows
                            if audience.members.isEmpty, audience.leftOut.isEmpty, newWindows.isEmpty {
                                Text(model.listing ? "Loading agents…" : "No agents match.").foregroundStyle(.secondary)
                                Spacer()
                            } else {
                                Text("Can be reached · \(audience.members.count + audience.leftOut.count(where: \.isQuiet))")
                                    .font(.callout).foregroundStyle(.secondary)
                                RecipientList(audience: audience, newWindows: newWindows, listings: model.listings,
                                              activity: model.activity, toAll: model.toEverybody, selection: model.selection, model: model)
                                    .equatable()
                            }
                        }
                    }.frame(minWidth: 340, idealWidth: 400).padding(.trailing, 8)
                    VStack(alignment: .leading, spacing: 8) {
                        Picker("Send as", selection: $model.mode) {
                            Text("Me").tag(AgentMailModel.ComposeMode.signed)
                            Text("Peer mail").tag(AgentMailModel.ComposeMode.mail)
                        }.pickerStyle(.segmented)
                        SendAsNote(mode: model.mode, standing: model.standing)
                        MessageText(model: model, text: model.text, typing: $typing)
                        if let contact = model.contact {
                            Label("@\(contact.name): \(contact.state.sentence)", systemImage: contact.state.symbol)
                                .font(.callout)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityElement(children: .combine)
                        }
                        HStack {
                            if model.replyingTo == nil { Toggle("Request a reply", isOn: $model.requestReply) }
                            Spacer()
                            SendButton(model: model, text: model.text)
                        }
                        // Beside the agents, so that a receipt takes no height from their list.
                        if let delivery = model.delivery {
                            ScrollView {
                                Text(delivery).frame(maxWidth: .infinity, alignment: .leading)
                            }.frame(maxHeight: 84).font(.callout).textSelection(.enabled)
                        }
                    }.frame(minWidth: 260).padding(.leading, 8)
                }.disabled(model.sending)
            }
            .padding(EdgeInsets(top: 12, leading: 16, bottom: 10, trailing: 16))
            .frame(height: PageLine.upper(of: height, share: share) + (showsQuestions ? 160 : 0))
            PageLine(total: height, now: PageLine.upper(of: height, share: share) / max(height, 1), share: $share)
            MailQueueView(model: mail)
                .frame(maxHeight: .infinity)
        }
        .coordinateSpace(.named(PageLine.space))
    }

    @ViewBuilder
    private var whom: some View {
        Toggle("All agents", isOn: $model.toAll)
        Toggle("Only renamed agents", isOn: $model.toNamed)
            .help("Write to every chat you named, and to nobody else")
    }

    @ViewBuilder
    private var filters: some View {
        Toggle("Ignore subagents", isOn: $model.skipSubagents)
            .font(.callout)
        Toggle("Ignore agents on this Mac without a response for 60 min or more", isOn: $model.skipQuiet)
            .font(.callout)
    }

    private func discussionSheet(_ question: AgentQuestion) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Chat about this").font(.headline)
            Text("@\(question.id.address) · \(question.prompt)")
            TextEditor(text: $model.discussionDraft)
                .accessibilityLabel("Discussion message")
                .frame(minHeight: 75)
            if model.discussionMessage.utf8.count > 16_000 {
                Text("Message exceeds 16,000 UTF-8 bytes.").foregroundStyle(.red)
            }
            if let result = model.discussionDelivery { Text(result).font(.callout) }
            HStack {
                Spacer()
                Button("Cancel") { model.discussion = nil }.disabled(model.sending)
                Button("Send to all working agents") { model.sendDiscussion() }
                    .disabled(!model.canSendDiscussion)
            }
        }
        .padding(16).frame(minWidth: 380)
        .interactiveDismissDisabled(model.sending)
    }
}

/// The message's text. It watches the text, and the page around it does not.
private struct MessageText: View {
    let model: AgentMailModel
    @ObservedObject var text: ComposeText
    let typing: FocusState<Bool>.Binding

    var body: some View {
        TextEditor(text: Binding(get: { text.value }, set: { model.draft = $0 }))
            .font(.body)
            .focused(typing)
            .accessibilityLabel("Message")
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(.secondary.opacity(0.3)))
        if text.value.utf8.count > 16_000 {
            Text("Message exceeds 16,000 UTF-8 bytes.").foregroundStyle(.red)
        }
    }
}

/// **Send** is on once there is a text and somebody to get it.
private struct SendButton: View {
    @ObservedObject var model: AgentMailModel
    @ObservedObject var text: ComposeText

    var body: some View {
        Button(model.sending ? "Sending…" : "Send") { model.send() }
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(!model.canSend)
    }
}

/// The lock at the window's top right. It watches the mail's model, and the page around it does not.
private struct MessagesLock: View {
    @ObservedObject var mail: MailQueueModel

    var body: some View {
        MailQueueLockButton(lock: mail.lock) { mail.toggleLock() }
    }
}
