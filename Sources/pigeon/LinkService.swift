import Foundation
import VitalsKernel

@MainActor
protocol HostedAgentsLinkControl: AnyObject {
    func start(onStatus: @escaping (Date?) -> Void)
    func stop()
}

/// Runs the link while its switch is on and the relay is set up, and writes down how it stands. The switch is a file,
/// so an app, a shell and an agent all turn it the same way.
@MainActor
final class LinkService {
    private let folder: MailLinkFolder
    private let setup: () -> HostedAgentsConfiguration.Setup
    private let problems: () -> [String]
    private let retractions: MailRetractions
    private let makeLink: (HostedAgentsConfiguration) -> any HostedAgentsLinkControl
    private var link: (id: UUID, configuration: HostedAgentsConfiguration, client: any HostedAgentsLinkControl)?
    private var watch: FileWatch?
    private var timer: Task<Void, Never>?
    private var written: MailLinkState?
    private var phase = (MailLinkState.Phase.off, Date?.none)

    init(folder: MailLinkFolder, retractions: MailRetractions, setup: @escaping () -> HostedAgentsConfiguration.Setup,
         problems: @escaping () -> [String] = { HostedRules.read().problems },
         makeLink: @escaping (HostedAgentsConfiguration) -> any HostedAgentsLinkControl) {
        self.folder = folder
        self.retractions = retractions
        self.setup = setup
        self.problems = problems
        self.makeLink = makeLink
        retractions.onChange = { [weak self] in self?.write() }
    }

    func start() {
        watch = FileWatch(folder.switchFile) { [weak self] in MainActor.assumeIsolated { self?.refresh() } }
        refresh()
        // A key that was registered or replaced, and an instruction file that no longer goes to the web chats.
        timer = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60), tolerance: .seconds(20))
                self?.refresh()
            }
        }
    }

    /// Writes no last state: the lock goes with the program, and that is what others look at.
    func stop() {
        timer?.cancel()
        timer = nil
        watch = nil
        endLink()
    }

    func refresh() {
        defer { write() }
        let configuration: HostedAgentsConfiguration
        switch setup() {
        case .ready(let found): configuration = found
        case .missing:
            endLink()
            return set(.notSetUp)
        case .unreadable:
            // Somebody is changing the registry, or a mistake stands in it. A link that stands goes on.
            guard !folder.isOn || link == nil else { return }
            endLink()
            return set(folder.isOn ? .notSetUp : .off)
        }
        guard folder.isOn else {
            endLink()
            return set(.off)
        }
        guard link?.configuration != configuration else { return }
        endLink()
        let id = UUID()
        let client = makeLink(configuration)
        link = (id, configuration, client)
        set(.connecting)
        client.start { [weak self] date in
            guard let self, self.link?.id == id else { return }
            self.set(date == nil ? .connecting : .connected, since: date)
        }
    }

    private func endLink() {
        let previous = link
        link = nil
        previous?.client.stop()
    }

    private func set(_ phase: MailLinkState.Phase, since: Date? = nil) {
        self.phase = (phase, since)
        write()
    }

    private func write() {
        let state = MailLinkState(phase: phase.0, since: phase.1, takesRetract: retractions.relayTakesRetract, problems: problems())
        guard state != written else { return }
        do {
            try folder.save(state)
            written = state
        } catch {
            HostedAgentsLink.log.error("The link's state could not be written: \(error.localizedDescription, privacy: .public)")
        }
    }
}
