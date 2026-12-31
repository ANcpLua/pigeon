import SwiftUI
import VitalsCore

/// Where an agent stands, in one word and one shape. What it means for a message stands below it (`AgentMailReach`).
extension AgentMailReach {
    var word: String {
        switch self {
        case .readsNow: "Works"
        case .wakes, .nextTurn: "Asleep"
        case .hosted: "Cloud"
        case .none: "Ended"
        }
    }

    var colour: Color {
        switch self {
        case .readsNow: Color(nsColor: .systemGreen)
        case .wakes: Color(nsColor: .systemBlue)
        case .nextTurn: Color(nsColor: .systemOrange)
        case .hosted: Color(nsColor: .systemTeal)
        case .none: Color(nsColor: .secondaryLabelColor)
        }
    }
}

/// Where a chat runs, or that Alexander named it. The list is sorted by it, and the named ones stand on top.
enum AgentLane: String, CaseIterable, Identifiable {
    case renamed, claudeCode, agy, claudeWeb, geminiWeb, other

    var id: String { rawValue }

    init(_ peer: AgentMailPeer) {
        guard !peer.isNamed else { self = .renamed; return }
        switch peer.harnessKind {
        case .claude: self = .claudeCode
        case .agy: self = .agy
        case .cloud: self = peer.via == "gemini-web" ? .geminiWeb : .claudeWeb
        case .app, .other: self = .other
        }
    }

    var title: String {
        switch self {
        case .renamed: "Renamed"
        case .claudeCode: "Claude Code"
        case .agy: "agy"
        case .claudeWeb: "claude.ai"
        case .geminiWeb: "gemini.google.com"
        case .other: "Other"
        }
    }

    var symbol: String {
        switch self {
        case .renamed: "tag"
        case .claudeCode: "terminal"
        case .agy: "sparkles"
        case .claudeWeb: "cloud"
        case .geminiWeb: "globe"
        case .other: "app"
        }
    }
}

extension AgentMailAudience.LeftOut {
    /// It can be reached. Only the filter for agents without a response leaves it out.
    var isQuiet: Bool { if case .quiet = why { true } else { false } }
}

/// What stands in one group of the list. On 2026-12-30 Alexander opened a Neon that did not come, and saw one fewer under
/// "agy" when a Helium had been quiet for an hour. So both stand in their group, and its number counts them.
struct LaneRows: Identifiable {
    struct Agent: Identifiable {
        let peer: AgentMailPeer
        /// Quiet for an hour or more, and without a tick: a message to all passes it by.
        let quiet: Bool
        /// Its chat has asked a question and waits.
        let asks: Bool

        /// The line about what a message meets. A working agent has none.
        var phrase: String? {
            let words = [AgentMailReach(peer).phrase, quiet ? "Left out unless ticked" : nil].compactMap(\.self)
            return words.isEmpty ? nil : words.joined(separator: " · ")
        }

        /// A row with a line more or less is another row to the list: in one step the old one goes and the new one comes. As one row it
        /// ended the window on 2026-12-31. An agent falls asleep, and its row moves down out of sight and gets a line more. If scrolling
        /// had brought that row into view, AppKit measures it in the middle of `endUpdates`, where it has no rows, and crashes (macOS
        /// 27.0.1 and 27.3, `ListStormChecks`).
        var id: String { "\(peer.name) \(phrase == nil) \(asks)" }
    }

    let lane: AgentLane
    let agents: [Agent]
    let new: [AgyNewWindow]
    var id: AgentLane { lane }

    var title: String {
        let quiet = agents.count(where: \.quiet)
        return ["\(lane.title) · \(agents.count + new.count)", quiet == 0 ? nil : "\(quiet) quiet",
                new.isEmpty ? nil : "\(new.count) new"].compactMap(\.self).joined(separator: " · ")
    }

    /// Who works stands first, then who was active last. A tick on a quiet one moves no row.
    /// - Parameter asking: Whose question waits, by name.
    static func all(_ audience: AgentMailAudience, activity: AgentMailActivity, newWindows: [AgyNewWindow], asking: Set<String> = []) -> [LaneRows] {
        func agent(_ peer: AgentMailPeer, quiet: Bool) -> Agent { Agent(peer: peer, quiet: quiet, asks: asking.contains(peer.name)) }
        let agents = audience.members.map { agent($0.peer, quiet: false) } + audience.leftOut.filter(\.isQuiet).map { agent($0.peer, quiet: true) }
        func place(_ one: Agent) -> (Int, TimeInterval, String) {
            (one.peer.live ? 0 : 1, -(activity.lastActive(one.peer) ?? .distantPast).timeIntervalSinceReferenceDate, one.peer.messagingName)
        }
        let lanes = Dictionary(grouping: agents.sorted { place($0) < place($1) }) { AgentLane($0.peer) }
        return AgentLane.allCases.map { LaneRows(lane: $0, agents: lanes[$0] ?? [], new: $0 == .agy ? newWindows : []) }
            .filter { !$0.agents.isEmpty || !$0.new.isEmpty }
    }
}

/// The agents to write to. The page around it is drawn anew when something else on it changes, this list only when
/// something in it did.
struct RecipientList: View, Equatable {
    let audience: AgentMailAudience
    let newWindows: [AgyNewWindow]
    let listings: [String: AgentMailListing]
    let activity: AgentMailActivity
    /// The message goes to everybody it can in this list, so nobody is ticked by hand.
    let toAll: Bool
    let selection: Set<String>
    /// Not observed: only the ticks and **View question** use it.
    let model: AgentMailModel

    nonisolated static func == (one: Self, other: Self) -> Bool {
        one.toAll == other.toAll && one.selection == other.selection && one.audience == other.audience && one.listings == other.listings
            && one.activity == other.activity && one.newWindows == other.newWindows
    }

    var body: some View {
        List {
            ForEach(LaneRows.all(audience, activity: activity, newWindows: newWindows, asking: model.questions.pendingAddresses)) { rows in
                Section {
                    ForEach(rows.new) { NewWindowRow(window: $0) }
                    ForEach(rows.agents) { row($0) }
                } header: {
                    Label(rows.title, systemImage: rows.lane.symbol)
                }
            }
            // Who gets nothing at all, said before the message goes out.
            let unreached = audience.leftOut.filter { !$0.isQuiet }
            if !unreached.isEmpty {
                Section("Left out · \(unreached.count)") {
                    ForEach(unreached) { LeftOutRow(entry: $0) }
                }
            }
        }
    }

    private func row(_ agent: LaneRows.Agent) -> some View {
        let name = agent.peer.name
        return RecipientRow(agent: agent, listing: listings[name], lastActive: activity.lastActive(agent.peer),
                            ticked: Binding(get: { toAll ? !agent.quiet : selection.contains(name) }, set: { selected in
                                if selected { model.selection.insert(name) } else { model.selection.remove(name) }
                            }),
                            locked: toAll) { model.openQuestions(for: name) }
    }
}

/// An agy window that was just opened. It has no box: nothing reaches its chat before that has begun.
struct NewWindowRow: View {
    let window: AgyNewWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text("New chat").font(.headline)
                Spacer(minLength: 6)
                Label("New", systemImage: "plus.bubble").font(.caption.bold()).foregroundStyle(Color(nsColor: .systemPurple)).fixedSize()
            }
            TimelineView(.periodic(from: .now, by: 60)) { _ in
                Text(below).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Text("Write its first message in its own window. Mail reaches it after that").font(.caption)
        }
        // Under the names, which stand beside their boxes.
        .padding(.leading, 24)
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
        .help((window.cwd as NSString).abbreviatingWithTildeInPath)
    }

    private var below: String {
        [window.cwd.isEmpty ? nil : (window.cwd as NSString).lastPathComponent,
         window.openedAt.map { "open " + AgentMailAudience.span(Date.now.timeIntervalSince($0)) }].compactMap(\.self).joined(separator: " · ")
    }
}

/// An agent with a box to tick: where it stands, its name, what its chat is about, and what a message meets.
struct RecipientRow: View {
    let agent: LaneRows.Agent
    let listing: AgentMailListing?
    let lastActive: Date?
    @Binding var ticked: Bool
    let locked: Bool
    let viewQuestion: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Toggle("", isOn: $ticked)
                .toggleStyle(.checkbox)
                .labelsHidden()
                .disabled(locked)
                .accessibilityLabel(spoken)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title ?? "@" + peer.messagingName).font(.headline).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 6)
                    Label(reach.word, systemImage: reach.symbol)
                        .font(.caption.bold())
                        .foregroundStyle(reach.colour)
                        .fixedSize()
                }
                // The idle time goes on while nothing else changes.
                TimelineView(.periodic(from: .now, by: 60)) { _ in
                    Text(below).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                if let phrase = agent.phrase { Text(phrase).font(.caption).lineLimit(1) }
                if agent.asks { Button("View question", action: viewQuestion).buttonStyle(.link).font(.caption) }
            }
            .accessibilityHidden(!agent.asks)
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .onTapGesture { if !locked { ticked.toggle() } }
        .help(peer.cwd.isEmpty ? "@" + peer.messagingName : (peer.cwd as NSString).abbreviatingWithTildeInPath)
    }

    private var peer: AgentMailPeer { agent.peer }
    private var reach: AgentMailReach { AgentMailReach(peer) }

    /// The chat's title, where it has one that says more than its address.
    private var title: String? {
        let words = listing?.title ?? (peer.hasRedundantCloudLabel ? nil : peer.label)
        return words.flatMap { $0.isEmpty || $0 == peer.messagingName ? nil : $0 }
    }

    private var below: String {
        [title == nil ? nil : "@" + peer.messagingName, listing?.model,
                peer.cwd.isEmpty ? nil : (peer.cwd as NSString).lastPathComponent,
                peer.live || peer.harnessKind == .cloud ? nil : lastActive.map { "idle " + AgentMailAudience.span(Date.now.timeIntervalSince($0)) },
                peer.lastCallAt.map { "last call " + RelativeAge.text(since: $0) }]
            .compactMap(\.self).joined(separator: " · ")
    }

    private var spoken: String {
        [title ?? "@" + peer.messagingName, reach.word, below, agent.phrase, agent.asks ? "asks a question" : nil]
            .compactMap(\.self).filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

/// An agent that gets nothing, with the reason in words and a shape: a filter left it out, or agent-mail has no way to it.
struct LeftOutRow: View {
    let entry: AgentMailAudience.LeftOut

    var body: some View {
        let reason = entry.reason(now: .now)
        VStack(alignment: .leading, spacing: 3) {
            Text("@" + entry.peer.messagingName).font(.headline)
            Label(reason.prefix(1).uppercased() + reason.dropFirst(), systemImage: "nosign").font(.caption)
        }
        .foregroundStyle(.secondary)
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("@\(entry.peer.messagingName), left out: \(reason)")
    }
}
