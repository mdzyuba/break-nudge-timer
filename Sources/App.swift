import AppKit
import Combine
import SwiftUI

/// App entry point. The menu-bar item and the Settings window are AppKit (see `AppDelegate`): a SwiftUI
/// `MenuBarExtra` rebuilds its whole menu each time the countdown ticks, which makes the highlight jump
/// to the wrong line while the menu is open.
@main
struct BreakNudgeTimerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // A scene is required; its built-in "Settings…" (⌘,) would open an empty window, so route it to ours.
        Settings { EmptyView() }
            .commands {
                CommandGroup(replacing: .appSettings) {
                    Button("Settings…") { appDelegate.showSettings() }.keyboardShortcut(",")
                }
            }
    }
}

/// Owns the scheduler, the status item with its menu, and the Settings window.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var scheduler: BreakScheduler!
    private var statusItem: NSStatusItem!
    private var settingsWindow: NSWindow?
    /// The first menu line, updated in place while the menu is open; nil while it is closed.
    private var statusLine: NSMenuItem?
    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        Prefs.register()
        NotificationService.shared.requestAuthorization()
        scheduler = BreakScheduler()

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu

        // Refresh on scheduler changes and on settings changes (e.g. micro breaks turned off while idle),
        // coalesced so one tick redraws once. The main queue also runs while a menu is open.
        scheduler.objectWillChange.map { _ in () }
            .merge(with: NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).map { _ in () })
            .debounce(for: .milliseconds(20), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.refresh() } }
            .store(in: &cancellables)
        refresh()
    }

    /// Opening the app again while it runs shows Settings, so it stays reachable when macOS hides the
    /// status item for lack of room (e.g. behind the notch).
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return false
    }

    // MARK: Status item

    private func refresh() {
        guard let button = statusItem.button else { return }
        if scheduler.current != nil {
            button.image = Self.breakIcon
        } else {
            button.image = NSImage(systemSymbolName: scheduler.isPaused ? "pause.circle" : "cup.and.saucer",
                                   accessibilityDescription: "BreakNudgeTimer")
        }
        // Icon only takes about half the width, so it is less likely to be hidden on a crowded or notched menu bar.
        let showCountdown = Prefs.bool(Prefs.showCountdown)
        button.imagePosition = showCountdown ? .imageLeading : .imageOnly
        button.title = showCountdown ? " " + scheduler.menuTitle : ""
        statusLine?.title = statusText
    }

    private var statusText: String {
        if let b = scheduler.current {
            if b.style == .notification {
                return "\(b.kind.title) due — lock your Mac to take it (\(BreakScheduler.format(b.remaining)))"
            }
            return "\(b.kind.title) in progress — \(BreakScheduler.format(b.remaining)) left"
        }
        if let until = scheduler.pausedUntil, scheduler.isPaused {
            return "Paused until \(until.formatted(date: .omitted, time: .shortened))"
        }
        return "Next \(scheduler.next.kind.title.lowercased()) in \(BreakScheduler.format(scheduler.next.seconds))"
    }

    /// Red, filled cup shown in the menu bar while a break is due. The symbol is painted red into a
    /// bitmap rather than tinted, and the image is not a template, so the menu bar keeps the colour.
    private static let breakIcon: NSImage = {
        guard let symbol = NSImage(systemSymbolName: "cup.and.saucer.fill", accessibilityDescription: "Break time")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)) else { return NSImage() }
        let image = NSImage(size: symbol.size, flipped: false) { rect in
            symbol.draw(in: rect)
            NSColor.systemRed.set()
            rect.fill(using: .sourceAtop)
            return true
        }
        image.isTemplate = false
        image.accessibilityDescription = "Break time"
        return image
    }()

    // MARK: Menu

    /// Builds the menu once each time it opens; only `statusLine` changes while it stays open.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let line = NSMenuItem(title: statusText, action: nil, keyEquivalent: "")
        line.isEnabled = false
        menu.addItem(line)
        statusLine = line

        if let b = scheduler.current {
            // The overlay has its own buttons; the small reminder style also offers them here.
            if b.style == .notification {
                if Prefs.bool(Prefs.allowPostpone) { add("Postpone 5 Minutes", to: menu) { $0.postpone() } }
                if Prefs.bool(Prefs.allowSkip) { add("Skip Break", to: menu) { $0.finishBreak(completed: false) } }
            }
        } else {
            if scheduler.isPaused { add("Resume", to: menu) { $0.resume() } }
            menu.addItem(.separator())
            add("Take Break Now", to: menu) { $0.startBreak(.normal) }
            if Prefs.isMicroEnabled { add("Take Micro Break Now", to: menu) { $0.startBreak(.micro) } }
        }
        menu.addItem(.separator())
        add("Pause for an Hour", to: menu) { $0.pauseForHour() }
        add("Pause Until Tomorrow", to: menu) { $0.pauseUntilTomorrow() }
        add("Skip Next Break", to: menu) { $0.toggleSkipNext() }.state = scheduler.skipNext ? .on : .off
        menu.addItem(.separator())
        add("Settings…", key: ",", to: menu) { [weak self] _ in self?.showSettings() }
        add("Support / Donate ❤️", to: menu) { _ in
            NSWorkspace.shared.open(URL(string: "https://ko-fi.com/leodavidai")!)
        }
        menu.addItem(.separator())
        add("Quit BreakNudgeTimer", key: "q", to: menu) { _ in NSApp.terminate(nil) }
    }

    func menuDidClose(_ menu: NSMenu) { statusLine = nil }

    @discardableResult
    private func add(_ title: String, key: String = "", to menu: NSMenu,
                     _ action: @escaping (BreakScheduler) -> Void) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(runMenuItem(_:)), keyEquivalent: key)
        item.target = self
        item.representedObject = action
        menu.addItem(item)
        return item
    }

    @objc private func runMenuItem(_ item: NSMenuItem) {
        (item.representedObject as? (BreakScheduler) -> Void)?(scheduler)
        refresh()
    }

    // MARK: Settings window

    func showSettings() {
        if settingsWindow == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView()))
            w.title = "BreakNudgeTimer Settings"
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            w.isReleasedWhenClosed = false
            // Reuses the frame the earlier SwiftUI window saved under the same name.
            if !w.setFrameUsingName("settings") { w.setContentSize(NSSize(width: 520, height: 640)); w.center() }
            w.setFrameAutosaveName("settings")
            settingsWindow = w
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }
}
