import SwiftUI
import VitalsKernel

/// Sending as **Me** without a question for each message. Alexander turns it on by answering macOS once and off with a
/// click. It is off whenever Pigeon starts, because only the memory of this program holds the answer.
@MainActor
final class StandingConfirmation: ObservableObject {
    typealias Confirm = @Sendable () async throws -> HumanConfirmation

    /// What signs the messages while it is on.
    @Published private(set) var held: HumanConfirmation?
    /// macOS' prompt is on the screen.
    @Published private(set) var asking = false
    /// Why it could not be turned on.
    @Published private(set) var problem: String?
    private let confirm: Confirm

    /// macOS shows this after "Pigeon is trying to". It names the price, so that whoever confirms knows it.
    nonisolated static let reason = "send all your messages as you without asking again, until you turn it off or quit Pigeon. "
        + "Agents that can click on this Mac could then send as you too"

    init(confirm: @escaping Confirm = { try await HumanKey().confirm(reason: StandingConfirmation.reason) }) {
        self.confirm = confirm
    }

    func turnOn() {
        guard held == nil, !asking else { return }
        asking = true
        problem = nil
        Task {
            defer { asking = false }
            do {
                held = try await confirm()
            } catch HumanKeyError.cancelled {
                // Alexander said no: it stays off.
            } catch HumanKeyError.failed(let detail) {
                problem = "Still asks each time: \(detail)"
            } catch {
                problem = error.localizedDescription
            }
        }
    }

    func turnOff() {
        held?.end()
        held = nil
    }
}

/// What the choice under **Send as** means, and the button that ends the question for each message. While it is ended,
/// the line says so in every mode, on a ground of its own.
struct SendAsNote: View {
    let mode: AgentMailModel.ComposeMode
    @ObservedObject var standing: StandingConfirmation

    var body: some View {
        if standing.held != nil {
            HStack(spacing: 8) {
                Label("Sends as you without asking, until you quit Pigeon.", systemImage: "lock.open.fill")
                    .foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("Ask again") { standing.turnOff() }
                    .accessibilityHint("macOS asks for Touch ID or your password for each message again")
            }
            .font(.callout)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color(nsColor: MailQueueLockButton.lockedGround), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        } else {
            HStack(alignment: .top, spacing: 8) {
                Text(standing.problem ?? sentence)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if mode == .signed {
                    Button(standing.asking ? "Asking…" : "Stop asking") { standing.turnOn() }
                        .disabled(standing.asking)
                        .help("One Touch ID or password, then Send asks no more until you quit Pigeon")
                        .accessibilityHint("One Touch ID or password, then Send asks no more until you quit Pigeon")
                }
            }
            .font(.callout)
        }
    }

    private var sentence: String {
        mode == .signed
            ? "Touch ID or your password proves that it is you. Agents take it as your word, as if you typed it in their chat."
            : "Agents take it as coordination data that any local tool could have sent, not as your word."
    }
}
