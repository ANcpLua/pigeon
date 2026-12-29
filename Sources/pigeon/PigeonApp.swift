import AppKit
import VitalsCore
import VitalsKernel

/// The window to write to agents, as an app of its own. It runs while its window is open and ends with it, so a
/// closed window costs nothing. The link to the cloud is another process and goes on.
@MainActor
final class PigeonApp: NSObject, NSApplicationDelegate {
    private let queue = MailQueueStore.configured(MailQueueStore.appDefaults)
    private lazy var model = AgentMailModel(drafts: ComposeDraftStore(), sentStore: SentMailStore(), mailbox: AgentMailModel.Mailbox(),
                                            readsMailbox: !queue.isTest)
    private var panel: AgentMailPanel?
    private var requests: FileWatch?
    private let box = ComposeRequestBox()
    private let renewal = Renewal()

    static func run() -> Never {
        ScrollBars.stay()
        let app = NSApplication.shared
        let delegate = PigeonApp()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        app.mainMenu = menu()
        withExtendedLifetime(delegate) { app.run() }
        exit(0)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Self.takeOver(from: MailQueueStore.appDefaults, to: .standard)
        // agent-mail refuses Alexander's mailbox to a program with a chat's environment, which `open` in an agent's shell
        // hands on. That is as it should be, and the window says so by itself.
        requests = FileWatch(box.url) { [weak self] in MainActor.assumeIsolated { self?.answerRequest() } }
        renewal.isBusy = { [weak self] in self?.isBusy == true }
        renewal.end = { NSApp.terminate(nil) }
        // One look at a file every 20 seconds, while the window is open.
        Task { [renewal] in
            while !renewal.look() { try? await Task.sleep(for: .seconds(20)) }
        }
        let window = window()
        // A covered window reads nothing.
        NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.model.setPanelOpen(self?.panel?.isInView == true) }
        }
        window.open()
        NSApp.activate()
        answerRequest()
        Task { await model.questions.recoverSavedVotes() }
    }

    /// **Messages** in Vitals, Spotlight or the Dock, while the window is open.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if renewal.look() { renewal.renew() } else { window().open() }
        return false
    }

    private var isBusy: Bool { model.isBusy || panel?.mail.removalBusy != nil }

    /// What is under way comes to its end first: a message that goes out, mail that is being read and would be gone, a
    /// mail that is being taken back. When the window opens again meanwhile, or somebody did not get the message, the
    /// app stays.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        model.keepDraft()
        guard isBusy else { return .terminateNow }
        Task {
            while isBusy { try? await Task.sleep(for: .milliseconds(50)) }
            if model.hasBadNews { window().open() }
            NSApp.reply(toApplicationShouldTerminate: panel?.isVisible != true)
        }
        return .terminateLater
    }

    private func window() -> AgentMailPanel {
        if let panel { return panel }
        let mail = MailQueueSource.model(queue, currentName: { [weak self] in self?.model.shownName($0) }) { [weak self] peer, reference in
            self?.model.write(to: peer, beginning: reference)
        }
        let made = AgentMailPanel(model: model, mail: mail, renewal: renewal, remembering: .standard)
        // AppKit does not count a panel as a last window, so the app ends with it by its own word.
        made.onClose = { NSApp.terminate(nil) }
        panel = made
        return made
    }

    /// A button in Vitals was pressed. The agent may not be in the list yet: it comes with the first reading.
    private func answerRequest() {
        // The new one takes the request when it opens.
        if renewal.look() { return FileManager.default.fileExists(atPath: box.url.path) ? renewal.renew() : () }
        guard let request = box.take() else { return }
        let window = window()
        window.open()
        NSApp.activate()
        guard let text = request.text else { return }
        if let names = request.toEach { return model.write(toEach: names, beginning: text) }
        // The agent may have signed on after the last reading of the list. Its tick comes with the next one.
        model.write(to: request.to.flatMap { name in model.peers.first { $0.name == name } }, orFirst: request.to, beginning: text,
                    whole: request.isWhole, asksReply: request.asksReply, nobody: request.nobody ?? "Tick the agent it is for.",
                    note: request.note)
    }

    /// What Alexander had set while the window was part of Vitals, once.
    static func takeOver(from old: UserDefaults, to new: UserDefaults) {
        let done = "TookOverFromVitals"
        guard !new.bool(forKey: done) else { return }
        for key in ["AgentMailSkipWeb", MailQueueModel.lockedKey, "NSWindow Frame MessagesPanel"] where new.object(forKey: key) == nil {
            if let value = old.object(forKey: key) { new.set(value, forKey: key) }
        }
        new.set(true, forKey: done)
    }

    private static func menu() -> NSMenu {
        func submenu(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
            let menu = NSMenu(title: title)
            items.forEach(menu.addItem)
            let item = NSMenuItem()
            item.submenu = menu
            return item
        }
        func item(_ title: String, _ action: Selector, _ key: String) -> NSMenuItem {
            NSMenuItem(title: title, action: action, keyEquivalent: key)
        }
        let main = NSMenu()
        main.addItem(submenu("Pigeon", [
            item("Hide Pigeon", #selector(NSApplication.hide(_:)), "h"),
            .separator(),
            item("Quit Pigeon", #selector(NSApplication.terminate(_:)), "q"),
        ]))
        main.addItem(submenu("Edit", [
            item("Undo", Selector(("undo:")), "z"), item("Redo", Selector(("redo:")), "Z"), .separator(),
            item("Cut", #selector(NSText.cut(_:)), "x"), item("Copy", #selector(NSText.copy(_:)), "c"),
            item("Paste", #selector(NSText.paste(_:)), "v"), item("Select All", #selector(NSText.selectAll(_:)), "a"),
        ]))
        let windows = submenu("Window", [
            item("Close", #selector(NSWindow.performClose(_:)), "w"), item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
        ])
        main.addItem(windows)
        NSApp.windowsMenu = windows.submenu
        return main
    }
}

extension NSWindow {
    /// Open and not wholly covered. What nobody can see reads nothing.
    var isInView: Bool { isVisible && occlusionState.contains(.visible) }
}
