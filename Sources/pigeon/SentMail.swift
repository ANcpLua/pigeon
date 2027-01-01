import Darwin
import Foundation
import SwiftUI
import VitalsCore
import VitalsKernel

/// A message Alexander sent from the window, with whom it went to and what became of it there.
struct SentMail: Codable, Equatable, Identifiable {
    enum State: Codable, Equatable {
        /// agent-mail took it, and it still lies there. The word is the queue's: "waits", "at the relay".
        case waits(String)
        case read
        /// Taken back before it was read.
        case removed
        /// agent-mail wrote Alexander that it reached nobody.
        case undelivered

        var word: String {
            switch self {
            case .waits(let word): word
            case .read: "read"
            case .removed: "removed"
            case .undelivered: "reached nobody"
            }
        }
    }

    struct Recipient: Codable, Equatable {
        /// The name agents write to, as it was then.
        let name: String
        /// The inbox as agent-mail's store names it: `claude:<session>`.
        let inboxID: String
        /// Each recipient got a mail of its own, so this names one alone, also after a `/clear` moved it to the chat's
        /// new session. A mail that was put back has a new one.
        var messageID: String
        var state = State.waits("delivered")
    }

    let id: UUID
    let at: Date
    /// The message's beginning. The whole of it is with its recipients.
    let text: String
    var recipients: [Recipient]

    init(id: UUID = UUID(), at: Date = Date(), text: String, recipients: [Recipient]) {
        self.id = id
        self.at = at
        self.text = String(text.prefix(300))
        self.recipients = recipients
    }

    /// agent-mail's store holds a mail until its chat has read it. So one that is there waits, and one that is gone was
    /// read, unless it was taken back or agent-mail wrote that it reached nobody. That holds for a day: only then a chat
    /// that ended loses its mail to the archive, and a request that nobody read expires.
    /// - Parameter began: When the store was read. A reading from before the mail went out says nothing about it.
    mutating func follow(_ queue: MailQueue, began: Date) {
        guard began > at else { return }
        for index in recipients.indices where !recipients[index].isSettled {
            let one = recipients[index]
            switch queue.mails.first(where: { $0.messageID == one.messageID })?.place {
            // Its time for Undo is over, and the store has let it go.
            case nil where one.state == .removed: break
            case nil, .unanswered: recipients[index].state = .read
            case .removed, .removing: recipients[index].state = .removed
            case let place?: recipients[index].state = .waits(place.word)
            }
        }
    }

    /// agent-mail's word about a mail that came back names the recipient alone. So it is taken for each one who was
    /// written to before it came and has not read it for certain.
    mutating func undelivered(to name: String) {
        for index in recipients.indices where recipients[index].name == name { recipients[index].state = .undelivered }
    }

    /// Undo gave the mail back under another ID.
    mutating func renamed(_ old: String, to new: String) {
        for index in recipients.indices where recipients[index].messageID == old {
            recipients[index].messageID = new
            recipients[index].state = .waits("delivered")
        }
    }

    var readers: Int { recipients.count { $0.state == .read } }

    /// What the row says: who has read it, and who has not, by name.
    var tags: [String] {
        guard recipients.count > 1 else { return [recipients.first?.state.word ?? "sent"] }
        var words = [readers == recipients.count ? "read by all \(recipients.count)" : "read by \(readers) of \(recipients.count)"]
        var open: [String: [String]] = [:]
        for one in recipients where one.state != .read { open[one.state.word, default: []].append("@" + one.name) }
        words += open.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value.sorted().joined(separator: ", "))" }
        return words
    }

    var title: String { recipients.count == 1 ? "You → @\(recipients[0].name)" : "You → \(recipients.count) agents" }
}

extension SentMail.Recipient {
    /// Nothing changes any more. A removal can be undone for a while, and then the mail waits again.
    var isSettled: Bool { state == .read }
}

/// What was sent in the last day. After that nobody can tell any more whether a mail was read, and it leaves the list.
struct SentMailStore {
    static let kept: TimeInterval = 86_400
    private let file: PrivateFile<[SentMail]>
    var url: URL { file.url }

    init(url: URL = MailLinkFolder().url.appendingPathComponent("sent.json")) { file = PrivateFile(url: url) }

    static func current(_ mails: [SentMail], now: Date = Date()) -> [SentMail] { mails.filter { now.timeIntervalSince($0.at) < kept } }

    func load(now: Date = Date()) -> [SentMail] { Self.current(file.load() ?? [], now: now) }

    func save(_ mails: [SentMail], now: Date = Date()) throws { try file.save(Self.current(mails, now: now)) }
}

/// One of Alexander's messages, as a row above the mail between agents.
struct SentMailRow: View {
    let mail: SentMail
    let now: Date

    private var allRead: Bool { mail.readers == mail.recipients.count }

    var body: some View {
        let age = RelativeAge.text(since: mail.at, now: now)
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: allRead ? "checkmark.circle.fill" : "clock")
                .foregroundStyle(allRead ? Color(nsColor: .systemGreen) : Color(nsColor: .systemOrange))
                .frame(width: 18)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(mail.title).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 4)
                    Text(age == "just now" ? age : "\(age) ago").font(.caption.monospacedDigit()).foregroundStyle(.secondary).fixedSize()
                }
                .font(.callout.weight(.semibold))
                Text(mail.text).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                Text(mail.tags.joined(separator: " · ")).font(.caption).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(mail.title), \(mail.tags.joined(separator: ", ")): \(mail.text)")
        .accessibilityValue("sent \(age)")
    }
}

/// The row, with **Wake** below it while somebody sleeps over the message.
struct SentMailItem: View {
    @ObservedObject var model: MailQueueModel
    let mail: SentMail

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            SentMailRow(mail: mail, now: model.now)
            if model.waking == mail.id {
                Text("Waking…").font(.caption).padding(.leading, 26)
            } else if model.waking == nil, model.canWake.contains(mail.id) {
                MailQueueButton("Wake", help: "Starts the sleeping chats that have not read this. Each reads their conversation again.") {
                    model.wake(mail)
                }
                .padding(.leading, 26)
            }
        }
    }
}

/// Checked with invented mail.
enum SentMailChecks {
    static func run(in folder: URL) throws {
        func check(_ condition: Bool, _ message: String) throws { if !condition { throw LinkFailure("Sent mail: " + message) } }
        let now = Date()
        func row(_ number: Int64, _ id: String, _ inbox: String, _ state: String) -> MailQueueRow {
            MailQueueRow(number: number, messageID: id, recipientID: inbox, sender: "human", senderID: "human:local",
                         body: "text", sentAt: now, state: state, wantsReply: false)
        }
        var mail = SentMail(at: now, text: "Go on", recipients: [
            .init(name: "localWorker-42", inboxID: "claude:a", messageID: "m1"),
            .init(name: "localWorker-43", inboxID: "claude:b", messageID: "m2"),
        ])
        let later = now.addingTimeInterval(1)
        mail.follow(MailQueue(rows: [], peers: []), began: now.addingTimeInterval(-1))
        try check(mail.readers == 0, "a reading from before the mail went out counts it as read")
        mail.follow(MailQueue(rows: [row(1, "m1", "claude:a", "active"), row(2, "m2", "claude:b", "parked")], peers: []), began: later)
        try check(mail.readers == 0 && mail.tags.first == "read by 0 of 2", "a mail that lies in the store counts as read: \(mail.tags)")
        mail.follow(MailQueue(rows: [row(2, "m2", "claude:b", "parked")], peers: []), began: later)
        try check(mail.tags == ["read by 1 of 2", "waits quietly: @localWorker-43"], "who has read it and who has not: \(mail.tags)")
        // Another mail to the same inbox says nothing about this one.
        mail.follow(MailQueue(rows: [row(3, "m3", "claude:b", "active")], peers: []), began: later)
        try check(mail.tags == ["read by all 2"] && mail.title == "You → 2 agents", "a mail that left the store is not read: \(mail.tags)")

        // Taken back, and the store let it go after its time for Undo: it was not read.
        var taken = SentMail(at: now, text: "Stop", recipients: [.init(name: "cloud-07", inboxID: "cloud:x", messageID: "m4")])
        taken.follow(MailQueue(rows: [], peers: []), began: now.addingTimeInterval(-1))
        taken.recipients[0].state = .removed
        taken.follow(MailQueue(rows: [], peers: []), began: later)
        try check(taken.tags == ["removed"], "a mail that was taken back turned into \(taken.tags)")
        // Put back, it goes out under a new ID.
        taken.renamed("m4", to: "m5")
        taken.follow(MailQueue(rows: [row(5, "m5", "cloud:x", "outbound")], peers: []), began: later)
        try check(taken.readers == 0 && taken.tags != ["removed"], "a mail that was put back is \(taken.tags)")
        // `/clear` gives the chat a new session, and its mail goes along.
        var cleared = SentMail(at: now, text: "Go", recipients: [.init(name: "localWorker-42", inboxID: "claude:a", messageID: "m6")])
        cleared.follow(MailQueue(rows: [row(6, "m6", "claude:new", "active")], peers: []), began: later)
        try check(cleared.readers == 0, "a mail that followed its chat to a new session counts as read")
        cleared.undelivered(to: "localWorker-42")
        try check(cleared.tags == ["reached nobody"], "a mail that came back is \(cleared.tags)")
        try check(SentMailStore.current([mail], now: now.addingTimeInterval(86_401)).isEmpty, "a mail is judged after a day")

        let store = SentMailStore(url: folder.appendingPathComponent("sent/sent.json"))
        let old = SentMail(at: now.addingTimeInterval(-90_000), text: "Old", recipients: mail.recipients)
        try store.save([mail, old], now: now)
        var info = stat()
        try check(store.load(now: now) == [mail] && stat(store.url.path, &info) == 0 && info.st_mode & 0o777 == 0o600,
                  "the file does not keep a day's mail for its owner alone")
    }
}
