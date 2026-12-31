import AppKit
import Foundation
import VitalsCore
import VitalsKernel

struct LinkFailure: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

private let help = """
Usage: open -a Pigeon, for the window
       pigeon [on | off | state | queue [--unlimited] | link [--wait] | selftest]
       pigeon [answer for-you | answer not-read | clear from-you | clear all]

Carries mail and checklists between the agents on this Mac and the chats in the cloud, over the relay.

  on, off    turns the link on and off. The program that holds it sees it at once
  state      prints how the link stands, as JSON; "running" is false when no program holds it, and
             "asksBeforeSendingAsMe" is false while a message as you goes out without Touch ID
  queue      prints the mail that is on its way, as JSON: the 20 that have waited longest, or every one
  answer     sends everybody who wrote to you, or whose mail nobody has read yet, one short answer that you have
             read it. In your own terminal: agent-mail lets no agent write as you
  clear      empties the list of what you sent, or the whole view. Every mail still arrives
  link       holds the link while it is turned on. launchd starts this with --wait, which waits until the
             place is free; without it a second one says that there is one already and ends
  selftest   checks the link with invented mail against a relay on this Mac
"""

private func out(_ line: String) { FileHandle.standardOutput.write(Data((line + "\n").utf8)) }
private func fail(_ line: String, _ code: Int32) -> Never {
    FileHandle.standardError.write(Data(("pigeon: " + line + "\n").utf8))
    exit(code)
}

let folder = MailLinkFolder()
let arguments = Array(CommandLine.arguments.dropFirst())

switch arguments {
case ["link"], ["link", "--wait"]:
    let held: FileHandle?
    do { held = try folder.hold(waiting: arguments.count == 2) } catch { fail(error.localizedDescription, 1) }
    guard held != nil else {
        out("Another pigeon holds the link already.")
        exit(0)
    }
    let retractions = MailRetractions(store: MailRetractionStore())
    let service = LinkService(folder: folder, retractions: retractions, setup: {
        HostedAgentsConfiguration.setup(endpoint: ProcessInfo.processInfo.environment["PIGEON_URL"])
    }, makeLink: { HostedAgentsLink(configuration: $0, retracts: retractions) })
    // A handler that does nothing, because the programs started here would go on ignoring the signal.
    signal(SIGTERM) { _ in }
    let ending = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
    ending.setEventHandler {
        MainActor.assumeIsolated { service.stop() }
        // The relay hears of the end in the moment that the closing frame needs.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { exit(0) }
    }
    ending.resume()
    service.start()
    withExtendedLifetime((held, ending)) { dispatchMain() }
case ["on"], ["off"]:
    do { try folder.set(on: arguments == ["on"]) } catch { fail(error.localizedDescription, 1) }
case ["state"]:
    struct Shown: Encodable {
        let running: Bool
        let on: Bool
        /// Whether macOS asks for Touch ID or the password for each message that goes out as Alexander.
        let asksBeforeSendingAsMe: Bool
        let link: MailLinkState?
    }
    let state = folder.state()
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    encoder.dateEncodingStrategy = .iso8601
    do {
        out(String(decoding: try encoder.encode(Shown(running: state != nil, on: folder.isOn, asksBeforeSendingAsMe: StandingKey().asks, link: state)), as: UTF8.self))
    } catch { fail(error.localizedDescription, 1) }
case ["queue"], ["queue", "--unlimited"]:
    do { out(try MailQueueReading.printed(unlimited: arguments.count == 2)) } catch {
        fail((error as? MailQueueReading.Unread)?.full ?? error.localizedDescription, 1)
    }
case ["answer", "for-you"], ["answer", "not-read"], ["clear", "from-you"], ["clear", "all"]:
    Task {
        do {
            let done = try await AnswerCommand.run(arguments)
            out(done.text)
            exit(done.fine ? 0 : 1)
        } catch {
            fail((error as? LinkFailure)?.description ?? error.localizedDescription, 1)
        }
    }
    dispatchMain()
case ["selftest"]:
    Task {
        do {
            try await HostedAgentsChecks.run()
            out("PASS  link: switch, one at a time, checklists, mail both ways, mail taken back, heartbeat, waiting for mail")
            exit(0)
        } catch {
            fail(String(describing: error), 1)
        }
    }
    dispatchMain()
case ["window-selftest"]:
    // Opens windows and takes the keyboard for seconds, so CI runs it and nobody's Mac.
    CheckApplication.start()
    do {
        try AgentMailPanelChecks.run()
        try MailQueuePanelChecks.run()
        try ListStormChecks.run()
        out("PASS  window: agents, message, mail, questions, what is taken back, and a storm of changes in the lists")
    } catch { fail(String(describing: error), 1) }
case let words where (3...4).contains(words.count) && words.starts(with: ["window-selftest", "storm"]):
    // pigeon window-selftest storm SEED [SECONDS]: one storm again, or another for longer.
    guard let seed = UInt64(words[2]), let seconds = words.count == 3 ? ListStormChecks.scene : Double(words[3]) else {
        fail("a storm takes a seed, and seconds if it shall last longer", 2)
    }
    CheckApplication.start()
    do { try ListStormChecks.run(seeds: [seed], seconds: seconds) } catch { fail(String(describing: error), 1) }
case let words where words.count == 2 && words[0] == "preview":
    ScrollBars.stay()
    NSApplication.shared.setActivationPolicy(.accessory)
    do { for name in try AgentMailPanelChecks.writePreviews(to: URL(fileURLWithPath: words[1])) { out(name) } }
    catch { fail(String(describing: error), 1) }
case [] where getppid() == 1:
    // Opened from the Dock, Spotlight or Vitals.
    PigeonApp.run()
case [], ["help"], ["-h"], ["--help"]:
    out(help)
default:
    fail("unknown command\n" + help, 2)
}
