import Foundation
import VitalsCore
import VitalsKernel

/// Mail to web chats that Alexander took back, as the link sees it: the questions in the store's file that the relay
/// has not answered yet. The window that asked reads the answer there.
@MainActor
final class MailRetractions {
    private let store: MailRetractionStore
    private var watch: FileWatch?
    /// Whether the connected relay named `retract` in its roster.
    private(set) var relayTakesRetract = false {
        didSet { if relayTakesRetract != oldValue { onChange?() } }
    }
    /// The link sets this while it runs, to send what waits.
    var wakeLink: (@MainActor () -> Void)?
    /// `relayTakesRetract` has changed.
    var onChange: (@MainActor () -> Void)?

    init(store: MailRetractionStore) {
        self.store = store
        // What nobody has read for a day, nobody is waiting for.
        try? store.update { $0.removeAll { !$0.isOpen && $0.answer!.at < Date(timeIntervalSinceNow: -86_400) } }
        watch = FileWatch(store.url) { [weak self] in
            MainActor.assumeIsolated { if self?.underway.isEmpty == false { self?.wakeLink?() } }
        }
    }

    /// Oldest first.
    var underway: [MailRetraction] { store.load().filter(\.isOpen) }

    func linkSaid(retract: Bool) { relayTakesRetract = retract }

    /// The relay answered, and agent-mail has recorded it. The relay repeats its answer for a question that comes
    /// twice, so a file that could not be written costs one more question.
    func answered(key: String, status: RelayRetractStatus, now: Date = Date()) {
        set(.init(status: status, at: now), key)
    }

    /// The relay answered and agent-mail keeps refusing to record it. The question stays open for the next connection.
    func unrecorded(key: String, status: RelayRetractStatus, detail: String, now: Date = Date()) {
        set(.init(status: status, refusal: MailRemoval.reason(detail), at: now), key)
    }

    private func set(_ answer: MailRetraction.Answer, _ key: String) {
        try? store.update { kept in
            for index in kept.indices where kept[index].key == key { kept[index].answer = answer }
        }
    }
}
