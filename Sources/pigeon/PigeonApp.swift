import AppKit
import VitalsCore
import VitalsKernel

/// The window to write to agents, as an app of its own. It runs while its window is open and ends with it, so a
/// closed window costs nothing. The link to the cloud is another process and goes on.
@MainActor
final class PigeonApp: NSObject, NSApplicationDelegate {
    private lazy var model = AgentMailModel(drafts: ComposeDraftStore(), sentStore: SentMailStore())
    private var panel: AgentMailPanel?
    private var requests: FileWatch?
    private let box = ComposeRequestBox()

    static func run() -> Never {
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
        requests = FileWatch(box.url) { [weak self] in MainActor.assumeIsolated { self?.answerRequest() } }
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

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        window().open()
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// A message on its way goes out first.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        model.keepDraft()
        guard model.sending else { return .terminateNow }
        Task {
            while model.sending { try? await Task.sleep(for: .milliseconds(100)) }
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    private func window() -> AgentMailPanel {
        if let panel { return panel }
        let mail = MailQueueSource.model(currentName: { [weak self] in self?.model.shownName($0) }) { [weak self] peer, reference in
            self?.model.write(to: peer, beginning: reference)
        }
        let made = AgentMailPanel(model: model, mail: mail, remembering: .standard)
        panel = made
        return made
    }

    /// A button in Vitals was pressed. The agent may not be in the list yet: it comes with the first reading.
    private func answerRequest() {
        guard let request = box.take() else { return }
        let window = window()
        window.open()
        NSApp.activate()
        if let inbox = request.inboxID { window.mail.show(only: .init(inboxID: inbox, name: request.inboxName ?? inbox)) }
        guard let text = request.text else { return }
        Task {
            for _ in 0..<50 where model.peers.isEmpty { try? await Task.sleep(for: .milliseconds(100)) }
            let peer = request.to.flatMap { name in model.peers.first { $0.name == name } }
            model.write(to: peer, beginning: text, whole: request.isWhole, asksReply: request.asksReply,
                        nobody: request.nobody ?? "The agent this was for is no longer there, so nobody is ticked.",
                        note: request.note)
        }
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
