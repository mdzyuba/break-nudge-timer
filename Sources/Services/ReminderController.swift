import AppKit
import SwiftUI

/// Panel that takes clicks without activating the app. With `becomesKeyOnlyIfNeeded` it does not become
/// the key window for button clicks either, so keyboard focus stays in the user's app.
final class ReminderPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// Hosting view that acts on the first click, so a button in the reminder works without a click to focus it first.
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Shows the small reminder card in the top-right corner, for the "small reminder" break style.
@MainActor
final class ReminderController {
    private weak var scheduler: BreakScheduler?
    private var panel: ReminderPanel?
    private var screenObserver: NSObjectProtocol?

    init(scheduler: BreakScheduler) {
        self.scheduler = scheduler
        // Displays added, removed or rearranged: keep the card in the corner of the menu-bar display.
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.position() } }
    }

    func show() {
        guard let scheduler, panel == nil else { return }
        let host = FirstMouseHostingView(rootView: ReminderView(onClose: { [weak self] in self?.hide() })
            .environmentObject(scheduler))
        let size = host.fittingSize
        let p = ReminderPanel(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .statusBar
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.hidesOnDeactivate = false
        p.becomesKeyOnlyIfNeeded = true
        p.isReleasedWhenClosed = false
        p.contentView = host
        panel = p
        position()
        p.alphaValue = 0
        p.orderFrontRegardless()
        p.displayIfNeeded()
        p.invalidateShadow()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.3
            p.animator().alphaValue = 1
        }
    }

    /// Top-right corner of the primary display, the one with the menu bar (where macOS puts its banners).
    private func position() {
        guard let p = panel, let screen = NSScreen.screens.first else { return }
        let v = screen.visibleFrame
        p.setFrameOrigin(NSPoint(x: v.maxX - p.frame.width - 12, y: v.maxY - p.frame.height - 12))
    }

    /// Removed at once rather than faded: the break is already over, so the card has nothing left to show.
    func hide() {
        panel?.orderOut(nil)
        panel = nil
    }
}

/// The reminder card: break name, countdown, message, Postpone/Skip, and a close button that hides
/// only the card (the menu-bar icon stays red until the break is over).
struct ReminderView: View {
    @EnvironmentObject var scheduler: BreakScheduler
    @AppStorage(Prefs.allowSkip) private var allowSkip = true
    @AppStorage(Prefs.allowPostpone) private var allowPostpone = true
    let onClose: () -> Void

    var body: some View {
        if let b = scheduler.current {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: b.kind == .micro ? "eye" : "figure.walk")
                    .font(.title2)
                    .foregroundStyle(.red)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Time for a \(b.kind.title.lowercased())").font(.headline)
                        Spacer()
                        Text(BreakScheduler.format(b.remaining)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    Text(Prefs.message(b.kind))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Lock your Mac (⌃⌘Q) to take it. The timer runs only while it is locked or asleep.")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                    if allowPostpone || allowSkip {
                        HStack(spacing: 8) {
                            if allowPostpone { Button("Postpone 5 min") { scheduler.postpone() } }
                            if allowSkip { Button("Skip") { scheduler.finishBreak(completed: false) } }
                        }
                        .controlSize(.small)
                        .padding(.top, 2)
                    }
                }
                Button(action: onClose) {
                    Image(systemName: "xmark").font(.caption.weight(.bold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Hide this card. The menu-bar icon stays red until the break is over.")
            }
            .padding(14)
            .frame(width: 340)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.quaternary))
        }
    }
}
