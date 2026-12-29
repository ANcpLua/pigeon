import Foundation
import VitalsCore
import VitalsKernel

/// **Clear all** empties the whole view with one click (Alexander, 2026-12-29, when 34 mails stood there). Nobody gets an answer
/// and no mail is taken back: what is older than the click is hidden, and what comes after it is listed as before.
struct MailCleared: Codable, Equatable {
    let at: Date
    /// Mail that only the relay counts has no time. It is listed again once there is more of it.
    var elsewhere: [String: Int] = [:]

    static let key = "MailCleared"

    static func load(from defaults: UserDefaults) -> MailCleared? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(MailCleared.self, from: $0) }
    }

    static func save(_ cleared: MailCleared?, to defaults: UserDefaults) {
        guard let cleared, let data = try? JSONEncoder().encode(cleared) else { return defaults.removeObject(forKey: key) }
        defaults.set(data, forKey: key)
    }

    static func now(_ queue: MailQueue, at: Date = Date()) -> MailCleared {
        MailCleared(at: at, elsewhere: Dictionary(queue.elsewhere.map { ($0.recipientID, $0.count) }, uniquingKeysWith: max))
    }
}

extension MailQueueModel {
    static let clearAllTitle = "Clear all"
    static let showClearedTitle = "Show them"

    /// One chat's mail, asked for from its card in Vitals, is all of it.
    private var hides: MailCleared? { focus == nil ? cleared : nil }

    func mails(in group: QueuedMail.Group) -> [QueuedMail] {
        let mails = drawn.mails(in: group)
        return hides.map { cleared in mails.filter { $0.sentAt > cleared.at } } ?? mails
    }

    var elsewhere: [MailQueue.Elsewhere] {
        hides.map { cleared in drawn.elsewhere.filter { $0.count > cleared.elsewhere[$0.recipientID] ?? 0 } } ?? drawn.elsewhere
    }

    var listedSent: [SentMail] { hides.map { cleared in sent.filter { $0.at > cleared.at } } ?? sent }

    /// How many mails between agents the click hides that are still on their way.
    var hiddenMails: Int {
        guard hides != nil else { return 0 }
        return QueuedMail.Group.allCases.reduce(0) { $0 + drawn.mails(in: $1).count - mails(in: $1).count }
    }

    var listsNothing: Bool {
        inbox.isEmpty && listedSent.isEmpty && elsewhere.isEmpty && QueuedMail.Group.allCases.allSatisfy { mails(in: $0).isEmpty }
    }

    /// The counts of what is listed.
    var summary: MailQueueSummary {
        MailQueueSummary(unread: mails(in: .unread).count + elsewhere.reduce(0) { $0 + $1.count }, unanswered: mails(in: .unanswered).count,
                         yours: mails(in: .yours).count, truncated: drawn.truncated)
    }

    func clearAll() {
        let now = MailCleared.now(drawn)
        selection = nil
        keep(now)
        putAway(now.at)
    }

    func showCleared() {
        guard let at = cleared?.at else { return }
        keep(nil)
        takeBack(at)
    }

    /// A test queue is cleared for as long as its window is open: the settings are the real window's.
    private func keep(_ new: MailCleared?) {
        cleared = new
        if !isTestQueue { MailCleared.save(new, to: defaults) }
    }
}
