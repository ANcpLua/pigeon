import AppKit

/// For a check that opens windows. They are real and in their order, but fully transparent and out of the way of the
/// mouse. Some take the keyboard for a moment, so CI runs these checks and a Mac that somebody types on does not.
@MainActor
enum CheckApplication {
    static func start() {
        ScrollBars.stay()
        NSApplication.shared.setActivationPolicy(.accessory)
        typealias Plain = @convention(c) (NSWindow, Selector) -> Void
        typealias WithSender = @convention(c) (NSWindow, Selector, AnyObject?) -> Void
        let regardless = #selector(NSWindow.orderFrontRegardless), front = #selector(NSWindow.orderFront(_:))
        let keyAndFront = #selector(NSWindow.makeKeyAndOrderFront(_:))
        func original(_ selector: Selector) -> IMP { class_getMethodImplementation(NSWindow.self, selector)! }
        let (openRegardless, open, openWithKeyboard) = (original(regardless), original(front), original(keyAndFront))
        func hide(_ window: NSWindow) {
            window.alphaValue = 0
            window.ignoresMouseEvents = true
        }
        func replace(_ selector: Selector, _ block: Any) {
            method_setImplementation(class_getInstanceMethod(NSWindow.self, selector)!, imp_implementationWithBlock(block))
        }
        let showRegardless: @convention(block) (NSWindow) -> Void = { window in
            hide(window)
            unsafeBitCast(openRegardless, to: Plain.self)(window, regardless)
        }
        let show: @convention(block) (NSWindow, AnyObject?) -> Void = { window, sender in
            hide(window)
            unsafeBitCast(open, to: WithSender.self)(window, front, sender)
        }
        let showWithKeyboard: @convention(block) (NSWindow, AnyObject?) -> Void = { window, sender in
            hide(window)
            // A check is no app in front, and only a panel of this kind gets the keyboard then.
            if let panel = window as? NSPanel { panel.styleMask.insert(.nonactivatingPanel) }
            unsafeBitCast(openWithKeyboard, to: WithSender.self)(window, keyAndFront, sender)
        }
        replace(regardless, showRegardless)
        replace(front, show)
        replace(keyAndFront, showWithKeyboard)
    }

    /// Before a check takes the keyboard: waits until nobody has typed for 5 s, for a minute at most.
    static func keyboardTurn() {
        let end = Date().addingTimeInterval(60)
        while CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown) < 5, Date() < end {
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        }
    }
}
