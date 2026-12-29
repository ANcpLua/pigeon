import CryptoKit
import Darwin
import Foundation
import SwiftUI
import VitalsCore
import VitalsKernel

/// Sending as **Me** without a question for each message, until this Mac restarts or Alexander turns the question on
/// again (their wish of 2026-12-29).
///
/// Alexander answers macOS once. Their key, which signs only after Touch ID or the password, then signs that a second
/// key may speak for them while this Mac runs. The second key asks for nothing. agent-mail takes its signatures only
/// together with that word of the first key (`standing_key` in `mail_human.py`), so no program turns the question off
/// by writing a file. What this can't stop: while the question is off, every program of this Mac's user can read
/// the second key and sign with it. agent-mail tells each agent so beside such a message.
struct StandingKey: Sendable {
    struct Word: Codable, Equatable {
        /// What Alexander's key signed: the version, this run of the Mac and the second key's public half.
        let text: String
        /// The signature over it, in the form of a message's `--proof`.
        let proof: String
        let key: Data
    }

    static let version = "vitals-human-standing-v1"
    /// Stands where a message names who gets it. No inbox can have this name, so neither passes for the other.
    static let recipient = "pigeon:standing"
    /// macOS shows this after "Pigeon is trying to". It names the price, so that whoever confirms knows it.
    static let reason = "send your messages as you without asking again until this Mac restarts. "
        + "Until then any program on it could send as you too"

    var url = MailLinkFolder().url.appendingPathComponent("standing.json")
    /// The public half of the key that asks.
    var asking: @Sendable () throws -> String = { try HumanKey().publicKey() }
    var signs: @Sendable (HumanStatement) async throws -> String = { try await HumanKey().sign($0, reason: StandingKey.reason) }
    var run: @Sendable () -> String = StandingKey.runOfThisMac

    /// macOS gives each start of the Mac a new one.
    static func runOfThisMac() -> String {
        var size = 0
        guard sysctlbyname("kern.bootsessionuuid", nil, &size, nil, 0) == 0, size > 1 else { return "" }
        var bytes = [CChar](repeating: 0, count: size)
        guard sysctlbyname("kern.bootsessionuuid", &bytes, &size, nil, 0) == 0 else { return "" }
        return String(decoding: bytes.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
    }

    private func text(for key: P256.Signing.PrivateKey) -> String {
        [Self.version, run(), key.publicKey.pemRepresentation].joined(separator: "\n")
    }

    func stopAsking() async throws {
        let key = P256.Signing.PrivateKey(), text = text(for: key)
        guard !run().isEmpty, let statement = HumanStatement(text: text, recipients: [Self.recipient], at: .now) else {
            throw HumanKeyError.failed("this Mac does not say since when it runs")
        }
        try PrivateFile<Word>(url: url).save(Word(text: text, proof: try await signs(statement), key: key.rawRepresentation))
    }

    /// The question comes again with the next message.
    func askAgain() throws {
        guard unlink(url.path) == 0 || errno == ENOENT else { throw CocoaError(.fileWriteUnknown) }
    }

    /// The second key, if Alexander's own key vouches for it in this run of the Mac. A file that somebody else wrote is none.
    private func key() -> P256.Signing.PrivateKey? {
        struct Proof: Decodable { let at: String, to: [String], sig: Data }
        guard let word = PrivateFile<Word>(url: url).load(), let key = try? P256.Signing.PrivateKey(rawRepresentation: word.key),
              word.text == text(for: key), let proof = try? JSONDecoder().decode(Proof.self, from: Data(word.proof.utf8)),
              proof.to == [Self.recipient], let at = try? Date(proof.at, strategy: .iso8601),
              let statement = HumanStatement(text: word.text, recipients: proof.to, at: at),
              let signature = try? P256.Signing.ECDSASignature(derRepresentation: proof.sig),
              let own = try? P256.Signing.PublicKey(pemRepresentation: asking()),
              own.isValidSignature(signature, for: statement.bytes) else { return nil }
        return key
    }

    var asks: Bool { key() == nil }

    /// The proof for a message, or nil while macOS asks for each.
    func proof(_ statement: HumanStatement) throws -> String? {
        guard let key = key() else { return nil }
        return try statement.proof(signature: key.signature(for: statement.bytes).derRepresentation)
    }
}

/// The switch as the window shows it.
@MainActor
final class StandingSend: ObservableObject {
    /// macOS asks for each message that goes out as **Me**.
    @Published private(set) var asks: Bool
    /// macOS' prompt is on the screen.
    @Published private(set) var prompting = false
    /// Why it stayed as it was.
    @Published private(set) var problem: String?
    let key: StandingKey

    init(_ key: StandingKey = StandingKey()) {
        self.key = key
        asks = key.asks
    }

    func press() {
        guard !prompting else { return }
        problem = nil
        guard asks else {
            do { try key.askAgain() } catch { problem = "Still sends without asking: \(error.localizedDescription)" }
            return asks = key.asks
        }
        prompting = true
        Task {
            do {
                try await key.stopAsking()
            } catch HumanKeyError.cancelled {
                // Alexander said no: it goes on asking.
            } catch HumanKeyError.failed(let detail) {
                problem = "Still asks each time: \(detail)"
            } catch {
                problem = "Still asks each time: \(error.localizedDescription)"
            }
            asks = key.asks
            prompting = false
        }
    }
}

/// What the choice under **Send as** means, and the button that ends the question for each message. While it is off,
/// the line says so in every mode, on a ground of its own. The look is @cloud-32's.
struct SendAsNote: View {
    static let stopTitle = "Stop asking"
    static let askTitle = "Ask again"

    let mode: AgentMailModel.ComposeMode
    @ObservedObject var standing: StandingSend

    var body: some View {
        if standing.asks {
            HStack(alignment: .top, spacing: 8) {
                Text(standing.problem ?? sentence)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if standing.prompting {
                    Text("Asking…")
                } else if mode == .signed {
                    MailQueueButton(Self.stopTitle, help: "Touch ID or your password once. Then Send asks no more until this Mac restarts.") { standing.press() }
                }
            }
            .font(.callout)
        } else {
            HStack(spacing: 8) {
                Label(standing.problem ?? "Sends as you without asking until this Mac restarts. Any program on it could too.", systemImage: "lock.open.fill")
                    .foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                MailQueueButton(Self.askTitle, help: "macOS asks for Touch ID or your password for each message again.") { standing.press() }
            }
            .font(.callout)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color(nsColor: MailQueueLockButton.lockedGround), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
    }

    private var sentence: String {
        mode == .signed
            ? "Touch ID or your password proves that it is you. Agents take it as your word, as if you typed it in their chat."
            : "Agents take it as coordination data that any local tool could have sent, not as your word."
    }
}
