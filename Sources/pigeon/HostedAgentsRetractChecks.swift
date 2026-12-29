import Foundation
import SQLite3
import VitalsCore
import VitalsKernel

extension HostedAgentsChecks {
    /// Mail to a hosted chat that Alexander took back. The link asks only a relay that names
    /// `retract` in its roster, once per connection, and again with the same key after a lost
    /// link. The relay's answer is recorded in agent-mail before the question is forgotten. The
    /// link runs against a relay on 127.0.0.1 and an agent-mail stand-in, with invented keys.
    static func checkRetract(directory: URL) async throws {
        let root = directory.appendingPathComponent("retract")
        let state = root.appendingPathComponent("mail-state")
        try FileManager.default.createDirectory(at: state, withIntermediateDirectories: true)
        let checklists = root.appendingPathComponent("checklists")
        let database = state.appendingPathComponent("mail.sqlite")
        var connection: OpaquePointer?
        guard sqlite3_open(database.path, &connection) == SQLITE_OK, sqlite3_exec(connection, """
            CREATE TABLE peers(id TEXT PRIMARY KEY, name TEXT, label TEXT, cwd TEXT, active INTEGER, until REAL);
            CREATE TABLE mail(n INTEGER PRIMARY KEY, recipient TEXT, state TEXT, msg_id TEXT, tag TEXT);
            """, nil, nil, nil) == SQLITE_OK else {
            sqlite3_close(connection)
            throw LinkFailure("The retract fixture database could not be written.")
        }
        sqlite3_close(connection)

        // agent-mail records the relay's answer, except while the file `refuse` exists.
        let refuse = root.appendingPathComponent("refuse")
        let calls = root.appendingPathComponent("calls.log")
        let helper = root.appendingPathComponent("agent-mail")
        try Data("""
        #!/bin/sh
        printf '%s\\n' "$*" >> "\(calls.path)"
        case "$1" in
        _queue-drop)
            if [ -e "\(refuse.path)" ]; then exit 1; fi
            printf '{"key":"%s","status":"%s","found":true}' "$2" "$4" ;;
        _notices-pop) printf '{"notices":[],"cancellations":[]}' ;;
        *) printf '[]' ;;
        esac
        """.utf8).write(to: helper)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helper.path)
        func recorded() -> [String] {
            ((try? String(contentsOf: calls, encoding: .utf8)) ?? "")
                .split(separator: "\n").filter { $0.hasPrefix("_queue-drop") }.map(String.init)
        }

        let waiting = MailRetractionStore(url: root.appendingPathComponent("mail-retractions.json"))
        let retractions = MailRetractions(store: waiting)
        // The window that asks is another program, so everything here goes through the file.
        func ask(_ key: String, _ chat: String, _ recipient: String) throws {
            try waiting.update { $0.append(MailRetraction(key: key, chat: chat, recipient: recipient, askedAt: Date())) }
        }
        func open() -> [String] { waiting.load().filter(\.isOpen).map(\.key) }
        func outcome(_ key: String) -> MailRemoval.Outcome? { waiting.load().first { $0.key == key }?.answer?.outcome }
        let relay = try LoopbackRelay()
        defer { relay.stop() }
        let port = try await relay.start()
        let link = HostedAgentsLink(
            configuration: HostedAgentsConfiguration(url: URL(string: "ws://127.0.0.1:\(port)/link")!, token: "test-only-token"),
            store: ChecklistStore(directory: checklists),
            mail: AgentMailClient(executable: helper),
            database: MailDatabase(url: database),
            linkStore: AgentMailLinkStore(url: root.appendingPathComponent("links.json")),
            rosterPause: ScanPace.burst,
            retracts: retractions
        )
        link.start { _ in }
        defer { link.stop() }

        func until(_ seconds: Double, _ condition: () -> Bool) async -> Bool {
            let end = ContinuousClock.now + .seconds(seconds)
            while ContinuousClock.now < end {
                if condition() { return true }
                try? await Task.sleep(for: .milliseconds(20))
            }
            return condition()
        }
        func retracts() -> [String] {
            relay.received.filter { $0.contains("\"retract\"") }
        }
        func snapshots() -> Int {
            relay.received.filter { $0.contains("\"snapshot\"") }.count
        }
        guard await until(20, { snapshots() == 1 }) else {
            throw LinkFailure("The link sent no snapshot to the loopback relay.")
        }

        // A relay that does not name `retract` drops the link on the frame, so none is sent to it.
        let first = "550e8400-e29b-41d4-a716-446655440101"
        let second = "550e8400-e29b-41d4-a716-446655440102"
        try ask(first, "sample-web-7k2p", "@cloud-07")
        relay.send(#"{"type":"hosted_roster","inboxes":[],"blob_max":262144}"#)
        try await Task.sleep(for: .milliseconds(900))
        guard retracts().isEmpty, !retractions.relayTakesRetract, open() == [first] else {
            throw LinkFailure("A retract went to a relay that does not take it: \(retracts())")
        }

        // The relay names it: the question leaves once, and a later one leaves without repeating the first.
        relay.send(#"{"type":"hosted_roster","inboxes":[],"blob_max":262144,"retract":true}"#)
        guard await until(15, { retracts().count == 1 }), retractions.relayTakesRetract,
              retracts()[0].contains(first), retracts()[0].contains("\"to_chat\":\"sample-web-7k2p\"") else {
            throw LinkFailure("The link did not ask a relay that takes mail back: \(retracts())")
        }
        try ask(second, "sample-web-9m4x", "@cloud-09")
        guard await until(15, { retracts().count == 2 }), retracts()[1].contains(second) else {
            throw LinkFailure("A second mail that was taken back did not reach the relay: \(retracts())")
        }
        try await Task.sleep(for: .milliseconds(600))
        guard retracts().count == 2 else {
            throw LinkFailure("The link repeated a retract on the same connection: \(retracts())")
        }

        // The link is lost before any answer: what waits is asked again with the same keys.
        relay.drop()
        guard await until(15, { !retractions.relayTakesRetract }), open() == [first, second] else {
            throw LinkFailure("A lost link forgot what waits for the relay, or still counts on its relay.")
        }
        guard await until(15, { snapshots() == 2 }) else {
            throw LinkFailure("The link did not come back to the loopback relay.")
        }
        try await Task.sleep(for: .milliseconds(500))
        guard retracts().count == 2 else {
            throw LinkFailure("A retract went out before the new relay named it: \(retracts())")
        }
        relay.send(#"{"type":"hosted_roster","inboxes":[],"blob_max":262144,"retract":true}"#)
        guard await until(15, { retracts().count == 4 }),
              retracts()[2...].contains(where: { $0.contains(first) }), retracts()[2...].contains(where: { $0.contains(second) }) else {
            throw LinkFailure("After a lost link the open retracts were not asked again: \(retracts())")
        }

        // agent-mail cannot record the answer: the question stays and is asked again.
        try Data().write(to: refuse)
        relay.send(#"{"type":"retract_ack","key":"\#(first)","status":"removed"}"#)
        guard await until(15, { recorded().contains("_queue-drop \(first) --relay-removed removed") }) else {
            throw LinkFailure("The relay's answer was not handed to agent-mail: \(recorded())")
        }
        try await Task.sleep(for: .milliseconds(300))
        guard open() == [first, second], outcome(first) == nil else {
            throw LinkFailure("An answer agent-mail did not record ended the removal.")
        }
        try FileManager.default.removeItem(at: refuse)
        guard await until(20, { retracts().count == 5 }), retracts()[4].contains(first) else {
            throw LinkFailure("A retract whose answer was not recorded was not asked again: \(retracts())")
        }

        // The answers end it: removed for one, already read for the other.
        relay.send(#"{"type":"retract_ack","key":"\#(first)","status":"removed"}"#)
        guard await until(15, { open() == [second] }), outcome(first) == .removed else {
            throw LinkFailure("The relay's `removed` did not end the removal: \(waiting.load())")
        }
        relay.send(#"{"type":"retract_ack","key":"\#(second)","status":"read"}"#)
        guard await until(15, { open().isEmpty }), outcome(second) == .readAtRelay,
              recorded().contains("_queue-drop \(second) --relay-removed read") else {
            throw LinkFailure("The relay's `read` did not end the removal as already read: \(waiting.load())")
        }
        // agent-mail keeps refusing: after the third answer this connection stops asking, the
        // question stays on record, and the outcome says that the answer is not recorded.
        let third = "550e8400-e29b-41d4-a716-446655440103"
        try ask(third, "sample-web-7k2p", "@cloud-07")
        guard await until(15, { retracts().count == 6 }), retracts()[5].contains(third) else {
            throw LinkFailure("A third mail that was taken back did not reach the relay: \(retracts())")
        }
        try Data().write(to: refuse)
        for attempt in 1...HostedAgentsLink.retractRecordAttempts {
            relay.send(#"{"type":"retract_ack","key":"\#(third)","status":"removed"}"#)
            let handed = "_queue-drop \(third) --relay-removed removed"
            guard await until(15, { recorded().filter { $0 == handed }.count == attempt }) else {
                throw LinkFailure("Answer \(attempt) about the third mail was not handed to agent-mail: \(recorded())")
            }
            if attempt < HostedAgentsLink.retractRecordAttempts {
                guard await until(20, { retracts().count == 6 + attempt }) else {
                    throw LinkFailure("After failure \(attempt) the relay was not asked again: \(retracts())")
                }
            }
        }
        guard await until(15, { outcome(third) == .unrecorded(.removed, "agent-mail exited with status 1.") }),
              open() == [third] else {
            throw LinkFailure("An answer agent-mail keeps refusing did not end as not recorded: \(waiting.load())")
        }
        try await Task.sleep(for: .seconds(5))
        guard retracts().count == 5 + HostedAgentsLink.retractRecordAttempts else {
            throw LinkFailure("The link kept asking the relay after agent-mail refused three times: \(retracts())")
        }
        try FileManager.default.removeItem(at: refuse)

        // A status this Vitals does not know changes nothing and keeps the link.
        relay.send(#"{"type":"retract_ack","key":"\#(second)","status":"a later status"}"#)
        relay.send(#"{"type":"heartbeat"}"#)
        try await Task.sleep(for: .milliseconds(400))
        guard open() == [third], outcome(second) == .readAtRelay, snapshots() == 2 else {
            throw LinkFailure("An unknown retract status changed the outcome or dropped the link.")
        }
    }
}
