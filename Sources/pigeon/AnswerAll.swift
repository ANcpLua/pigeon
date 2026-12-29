import AppKit
import Foundation
import VitalsCore
import VitalsKernel

/// One click for a whole list: **Answer** above "For you" and above "Not read yet", **Clear** above "From you"
/// (Alexander, 2026-12-29).
enum AnswerAll {
    /// What the answers say. `defaults write dev.ancplua.pigeon AnswerForYou -string "…"` puts other words in their place
    /// without a build, and `defaults delete` brings these back.
    enum Words: String {
        case forYou = "AnswerForYou", notRead = "AnswerNotRead"

        static var settings: UserDefaults { UserDefaults(suiteName: "dev.ancplua.pigeon") ?? .standard }

        /// - Parameter name: The agent's name in Vitals and in the list, which it is to use in its reply.
        func text(for name: String, in defaults: UserDefaults = settings) -> String {
            let own = defaults.string(forKey: rawValue) ?? ""
            return (own.isEmpty ? standard : own).replacingOccurrences(of: "{name}", with: "@" + name)
        }

        private var standard: String {
            let read = "I have read your message. Reply to me again if you still need me: repeat the message or adjust it."
            return switch self {
            case .forYou: read
            // The mail stays unread where it lies, so its sender is told that it was not the recipient who read it.
            case .notRead: "Alexander here, about mail of yours that its recipient has not read yet. It stays there. \(read) "
                + "If you can be closed or have no task, reply only with your name and the command that ends your chat. "
                + "Always include your name. In the Vitals dashboard it is {name}."
            }
        }
    }

    /// One mail that goes out.
    struct Answer: Equatable {
        let peer: AgentMailPeer
        /// The open request it answers. agent-mail lists a request until it has its answer, so each gets its own.
        var request: String?
        /// The rows that are done with it.
        var rows: [UUID] = []
    }

    struct Plan: Equatable {
        var answers: [Answer] = []
        /// Rows that need no answer: answered before, a record of agent-mail, or from a chat that ended.
        var silent: [UUID] = []
        /// Chats that ended, which take no mail any more, by the name the list shows.
        var ended: [String] = []

        var agents: Int { Set(answers.map(\.peer.name)).count }
    }

    /// One answer for each sender, however many mails they wrote.
    static func plan(_ rows: [AgentMailModel.InboxRow], peers: [AgentMailPeer]) -> Plan {
        var plan = Plan()
        for row in rows {
            guard !row.answered, !row.message.isRecord else { plan.silent.append(row.id); continue }
            guard let peer = peers.first(where: { $0.answers(to: row.message.from) }), AgentMailReach(peer).takesMail else {
                plan.silent.append(row.id)
                let name = peers.first { $0.answers(to: row.message.from) }?.messagingName ?? row.message.from
                if !plan.ended.contains(name) { plan.ended.append(name) }
                continue
            }
            let earlier = plan.answers.firstIndex { $0.peer.name == peer.name }
            switch (row.message.replyID, earlier) {
            case (nil, let index?): plan.answers[index].rows.append(row.id)
            case (let request?, let index?) where plan.answers[index].request == nil:
                plan.answers[index].request = request
                plan.answers[index].rows.append(row.id)
            case (let request, _): plan.answers.append(Answer(peer: peer, request: request, rows: [row.id]))
            }
        }
        return plan
    }

    /// The inbox as agent-mail's store names it.
    static func inboxID(_ peer: AgentMailPeer) -> String { "\(peer.harness):\(peer.session)" }

    /// The inboxes that take mail now. Alexander's own is none of them.
    static func takers(_ peers: [AgentMailPeer]) -> Set<String> {
        Set(peers.filter { $0.name != "human" && AgentMailReach($0).takesMail }.map(inboxID))
    }

    /// Who wrote the mail that nobody has read, each once: the newest mail's sender first.
    /// - Parameter takers: The inboxes that take mail, or nil where no list of agents is known.
    static func senders(_ mails: [QueuedMail], takers: Set<String>?) -> [String] {
        var found: [String] = []
        for mail in mails where !mail.automatic && !mail.senderID.isEmpty && !mail.senderID.hasPrefix("human:") {
            if takers?.contains(mail.senderID) ?? true, !found.contains(mail.senderID) { found.append(mail.senderID) }
        }
        return found
    }

    /// The button says beforehand how many agents it writes to, because that can wake many at once.
    static func title(_ agents: Int) -> String {
        agents == 0 ? clear : agents == 1 ? "Answer 1 agent" : "Answer \(agents) agents"
    }
    static let clear = "Clear"
}

extension MailQueueModel {
    /// The senders whom the button above "Not read yet" writes to: once each, and again only for newer mail.
    var waitingSenders: [String] {
        AnswerAll.senders(mails(in: .unread).filter { !answeredMails.contains($0.id) }, takers: takers)
    }

    /// These senders have their answer.
    func noteAnswered(_ senders: Set<String>) {
        answeredMails.formUnion(mails(in: .unread).filter { senders.contains($0.senderID) }.map(\.id))
    }

    var forYouButton: MailQueueButton? {
        guard canAnswer else { return nil }
        return MailQueueButton(AnswerAll.title(forYouAgents), help: "Each sender gets one short answer that you have read it. The list is empty then.",
                               keyboardGoesTo: .list) { [weak self] in self?.answerForYou() }
    }

    var fromYouButton: MailQueueButton? {
        guard waking == nil else { return nil }
        return MailQueueButton(AnswerAll.clear, help: "Empties this list. Your messages still arrive.", keyboardGoesTo: .list) { [weak self] in self?.clearSent() }
    }

    var notReadButton: MailQueueButton? {
        let senders = waitingSenders
        guard canAnswer, !senders.isEmpty else { return nil }
        return MailQueueButton(AnswerAll.title(senders.count), help: "Each sender gets one short answer that you have read it. Their mail stays unread where it is.",
                               keyboardGoesTo: .list) { [weak self] in self?.answerNotRead(senders) }
    }
}

/// `pigeon answer for-you`, `pigeon answer not-read`, `pigeon clear from-you` and `pigeon clear all`: the same buttons without the window.
@MainActor
enum AnswerCommand {
    /// - Returns: What the window would say, and whether everybody was reached.
    static func run(_ words: [String]) async throws -> (text: String, fine: Bool) {
        // The open window has the lists in memory and would write over what is done here.
        guard NSRunningApplication.runningApplications(withBundleIdentifier: "dev.ancplua.pigeon").isEmpty else {
            throw LinkFailure("The window is open. Press the button there, or close it first.")
        }
        let store = MailQueueStore.configured(MailQueueStore.appDefaults)
        guard !store.isTest else { throw LinkFailure("\(MailQueueStore.directoryKey) names a test queue. Nobody is answered there.") }
        let model = AgentMailModel(sentStore: SentMailStore(), mailbox: AgentMailModel.Mailbox())
        if words == ["clear", "from-you"] {
            model.clearSent()
            return ("“From you” is empty.", true)
        }
        if words == ["clear", "all"] {
            guard case .success(let read)? = MailQueueStore(url: store.url).read(includeText: false) else {
                throw LinkFailure("agent-mail's store cannot be read.")
            }
            let now = MailCleared.now(MailQueue(rows: read.rows, peers: read.peers, truncated: read.truncated))
            MailCleared.save(now, to: AnswerAll.Words.settings)
            model.putAway(now.at)
            return ("The view is empty. Every mail still reaches its agent.", true)
        }
        func settle() async throws { while model.isBusy || model.listing { try await Task.sleep(for: .milliseconds(50)) } }
        model.refreshRoster()
        try await settle()
        if let error = model.listError { throw LinkFailure(error) }
        if words == ["answer", "for-you"] {
            model.readInbox()
            try await settle()
            if let error = model.inboxError { throw LinkFailure(error) }
            model.answerForYou()
        } else {
            guard case .success(let read)? = MailQueueStore(url: store.url).read(includeText: false) else {
                throw LinkFailure("agent-mail's store cannot be read.")
            }
            let queue = MailQueue(rows: read.rows, peers: read.peers, truncated: read.truncated)
            model.answer(AnswerAll.senders(queue.mails(in: .unread), takers: AnswerAll.takers(model.peers)))
        }
        try await settle()
        return (model.delivery ?? "Nobody to answer.", !model.hasBadNews)
    }
}
