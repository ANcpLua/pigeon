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

/// Where a chat runs. The list is sorted by it.
enum AgentLane: String, CaseIterable, Identifiable {
    case claudeCode, agy, claudeWeb, geminiWeb, other

    var id: String { rawValue }

    init(_ peer: AgentMailPeer) {
        switch peer.harnessKind {
        case .claude: self = .claudeCode
        case .agy: self = .agy
        case .cloud: self = peer.via == "gemini-web" ? .geminiWeb : .claudeWeb
        case .app, .other: self = .other
        }
    }

    var title: String {
        switch self {
        case .claudeCode: "Claude Code"
        case .agy: "agy"
        case .claudeWeb: "claude.ai"
        case .geminiWeb: "gemini.google.com"
        case .other: "Other"
        }
    }

    var symbol: String {
        switch self {
        case .claudeCode: "terminal"
        case .agy: "sparkles"
        case .claudeWeb: "cloud"
        case .geminiWeb: "globe"
        case .other: "app"
        }
    }
}

/// The agents to write to. The page around it is drawn anew when something else on it changes, this list only when
/// something in it did.
struct RecipientList: View, Equatable {
    let audience: AgentMailAudience
    let listings: [String: AgentMailListing]
    let activity: AgentMailActivity
    let toAll: Bool
    let selection: Set<String>
    /// Not observed: only the ticks and **View question** use it.
    let model: AgentMailModel

    nonisolated static func == (one: Self, other: Self) -> Bool {
        one.toAll == other.toAll && one.selection == other.selection && one.audience == other.audience && one.listings == other.listings
            && one.activity == other.activity
    }

    var body: some View {
        List {
            let lanes = Dictionary(grouping: audience.members) { AgentLane($0.peer) }
            ForEach(AgentLane.allCases.filter { lanes[$0] != nil }) { lane in
                Section {
                    ForEach(lanes[lane] ?? []) { member in
                        let name = member.peer.name
                        RecipientRow(member: member, listing: listings[name], lastActive: activity.lastActive(member.peer),
                                     asks: model.questions.pendingAddresses.contains(name),
                                     ticked: Binding(
                                         get: { toAll || selection.contains(name) },
                                         set: { selected in
                                             if selected { model.selection.insert(name) } else { model.selection.remove(name) }
                                         }
                                     ), locked: toAll) { model.openQuestions(for: name) }
                    }
                } header: {
                    Label("\(lane.title) · \(lanes[lane]?.count ?? 0)", systemImage: lane.symbol)
                }
            }
            // Whom "All agents" does not write to, said before the message goes out.
            if !audience.leftOut.isEmpty {
                Section("Left out · \(audience.leftOut.count)") {
                    ForEach(audience.leftOut) { LeftOutRow(entry: $0) }
                }
            }
        }
    }
}

/// An agent with a box to tick: where it stands, its name, what its chat is about, and what a message meets.
struct RecipientRow: View {
    let member: AgentMailAudience.Member
    let listing: AgentMailListing?
    let lastActive: Date?
    let asks: Bool
    @Binding var ticked: Bool
    let locked: Bool
    let viewQuestion: () -> Void

    var body: some View {
        let peer = member.peer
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
                    Label(member.reach.word, systemImage: member.reach.symbol)
                        .font(.caption.bold())
                        .foregroundStyle(member.reach.colour)
                        .fixedSize()
                }
                // The idle time goes on while nothing else changes.
                TimelineView(.periodic(from: .now, by: 60)) { _ in
                    Text(below).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                if let phrase = member.reach.phrase { Text(phrase).font(.caption) }
                if asks { Button("View question", action: viewQuestion).buttonStyle(.link).font(.caption) }
            }
            .accessibilityHidden(!asks)
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .onTapGesture { if !locked { ticked.toggle() } }
        .help(peer.cwd.isEmpty ? "@" + peer.messagingName : (peer.cwd as NSString).abbreviatingWithTildeInPath)
    }

    /// The chat's title, where it has one that says more than its address.
    private var title: String? {
        let peer = member.peer
        let words = listing?.title ?? (peer.hasRedundantCloudLabel ? nil : peer.label)
        return words.flatMap { $0.isEmpty || $0 == peer.messagingName ? nil : $0 }
    }

    private var below: String {
        let peer = member.peer
        return [title == nil ? nil : "@" + peer.messagingName, listing?.model,
                peer.cwd.isEmpty ? nil : (peer.cwd as NSString).lastPathComponent,
                peer.live || peer.harnessKind == .cloud ? nil : lastActive.map { "idle " + AgentMailAudience.span(Date.now.timeIntervalSince($0)) },
                peer.lastCallAt.map { "last call " + RelativeAge.text(since: $0) }]
            .compactMap(\.self).joined(separator: " · ")
    }

    private var spoken: String {
        [title ?? "@" + member.peer.messagingName, member.reach.word, below, member.reach.phrase, asks ? "asks a question" : nil]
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
