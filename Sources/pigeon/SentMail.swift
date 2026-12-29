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

        var word: String {
            switch self {
            case .waits(let word): word
            case .read: "read"
            case .removed: "removed"
            }
        }
    }

    struct Recipient: Codable, Equatable {
        /// The name agents write to, as it was then.
        let name: String
        /// The inbox as agent-mail's store names it: `claude:<session>`.
        let inboxID: String
        let messageID: String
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
    /// read, unless it was taken back. That holds for a day: only then a chat that ended loses its mail to the archive.
    /// - Parameter began: When the store was read. A reading from before the mail went out says nothing about it.
    mutating func follow(_ queue: MailQueue, began: Date) {
        guard began > at else { return }
        for index in recipients.indices where !recipients[index].isSettled {
            let one = recipients[index]
            switch queue.mails.first(where: { $0.messageID == one.messageID && $0.recipientID == one.inboxID })?.place {
            case nil, .unanswered: recipients[index].state = .read
            case .removed, .removing: recipients[index].state = .removed
            case let place?: recipients[index].state = .waits(place.word)
            }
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

/// What was sent in the last day, in a file that only its owner can read. After that nobody can tell any more whether
/// a mail was read, and it leaves the list.
struct SentMailStore {
    static let kept: TimeInterval = 86_400
    let url: URL

    init(url: URL = MailLinkFolder().url.appendingPathComponent("sent.json")) { self.url = url }

    func load(now: Date = Date()) -> [SentMail] {
        guard let data = try? Data(contentsOf: url), let mails = try? JSONDecoder().decode([SentMail].self, from: data) else { return [] }
        return mails.filter { now.timeIntervalSince($0.at) < Self.kept }
    }

    func save(_ mails: [SentMail], now: Date = Date()) throws {
        let folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let data = try JSONEncoder().encode(mails.filter { now.timeIntervalSince($0.at) < Self.kept })
        let staging = folder.appendingPathComponent(".sent.\(UUID().uuidString)")
        guard FileManager.default.createFile(atPath: staging.path, contents: data, attributes: [.posixPermissions: 0o600]),
              Darwin.rename(staging.path, url.path) == 0 else {
            Darwin.unlink(staging.path)
            throw CocoaError(.fileWriteUnknown)
        }
    }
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
                MailQueueButton("Wake", help: "Starts the sleeping chats that have not read this. Each reads its conversation again.") {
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

        let store = SentMailStore(url: folder.appendingPathComponent("sent/sent.json"))
        let old = SentMail(at: now.addingTimeInterval(-90_000), text: "Old", recipients: mail.recipients)
        try store.save([mail, old], now: now)
        var info = stat()
        try check(store.load(now: now) == [mail] && stat(store.url.path, &info) == 0 && info.st_mode & 0o777 == 0o600,
                  "the file does not keep a day's mail for its owner alone")
    }
}
