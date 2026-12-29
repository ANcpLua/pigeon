import Foundation
import VitalsCore
import VitalsKernel

/// **Clear all** empties the whole view with one click (Alexander, 2026-12-29, when 34 mails stood there). Nobody gets an answer
/// and no mail is taken back: what is older than the click is hidden, and what comes after it is listed as before. The rule is
/// Vitals' `MailCleared`, because its **Messages** button counts by it too.
extension MailQueueModel {
    static let clearAllTitle = "Clear all"
    static let showClearedTitle = "Show them"

    /// One chat's mail, asked for from its card in Vitals, is all of it.
    private var hides: MailCleared? { focus == nil ? cleared : nil }

    /// The mail between agents that is listed.
    private var listedQueue: MailQueue { drawn.since(hides) }
    func mails(in group: QueuedMail.Group) -> [QueuedMail] { listedQueue.mails(in: group) }
    var elsewhere: [MailQueue.Elsewhere] { listedQueue.elsewhere }

    var listedSent: [SentMail] { hides.map { cleared in sent.filter { $0.at > cleared.at } } ?? sent }

    /// How many mails between agents the click hides that are still on their way.
    var hiddenMails: Int { drawn.mails.count - listedQueue.mails.count }
    var listsNothing: Bool { inbox.isEmpty && listedSent.isEmpty && listedQueue.isEmpty }
    var summary: MailQueueSummary { listedQueue.summary }

    func clearAll() {
        let now = MailCleared(of: drawn)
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
