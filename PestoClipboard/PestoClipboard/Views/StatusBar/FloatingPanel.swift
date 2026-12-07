import AppKit
import SwiftUI

// MARK: - Floating Panel

class FloatingPanel: NSPanel {
    private static let defaultWidth: CGFloat = 320
    private static let defaultHeight: CGFloat = 420
    private static let minWidth: CGFloat = 280
    private static let minHeight: CGFloat = 300
    private static let maxWidth: CGFloat = 600
    private static let maxHeight: CGFloat = 800

    private static let positionXKey = "FloatingPanelPositionX"
    private static let positionYKey = "FloatingPanelPositionY"
    private static let widthKey = "FloatingPanelWidth"
    private static let heightKey = "FloatingPanelHeight"

    /// The app that was frontmost before we showed the panel
    private var previousApp: NSRunningApplication?

    /// Store the hosting view to use as first responder
    private var hostingView: NSView?

    init<Content: View>(contentView: Content) {
        // Restore saved size or use defaults
        let width = UserDefaults.standard.object(forKey: Self.widthKey) as? CGFloat ?? Self.defaultWidth
        let height = UserDefaults.standard.object(forKey: Self.heightKey) as? CGFloat ?? Self.defaultHeight

        super.init(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.borderless, .nonactivatingPanel, .resizable],
            backing: .buffered,
            defer: false
        )

        configurePanel()
        setupContent(contentView, width: width, height: height)
        restorePosition()
    }

    private func configurePanel() {
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isMovableByWindowBackground = true
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        minSize = NSSize(width: Self.minWidth, height: Self.minHeight)
        maxSize = NSSize(width: Self.maxWidth, height: Self.maxHeight)
    }

    private func setupContent<Content: View>(_ contentView: Content, width: CGFloat, height: CGFloat) {
        let hosting = KeyAcceptingHostingView(rootView: contentView)
        hosting.frame = NSRect(x: 0, y: 0, width: width, height: height)
        hosting.autoresizingMask = [.width, .height]
        self.contentView = hosting
        self.hostingView = hosting
    }

    override var initialFirstResponder: NSView? {
        get { hostingView }
        set { }
    }

    // MARK: - Show/Hide

    func showPanel(statusItemFrame: NSRect? = nil) {
        previousApp = NSWorkspace.shared.frontmostApplication
        applyPopupPosition(statusItemFrame: statusItemFrame)
        makeKeyAndOrderFront(nil)

        if let hosting = hostingView {
            makeFirstResponder(hosting)
        }
    }

    func hidePanel() {
        savePosition()
        orderOut(nil)
        activatePreviousApp()
        previousApp = nil
    }

    private func activatePreviousApp() {
        guard let app = previousApp else { return }
        app.activate(options: .activateIgnoringOtherApps)
    }

    // MARK: - Positioning

    private func applyPopupPosition(statusItemFrame: NSRect?) {
        let size = frame.size
        let mouse = NSEvent.mouseLocation
        // anchor picks the screen to clamp to; origin is where the panel's bottom-left goes
        let anchor: NSPoint
        let origin: NSPoint

        switch SettingsManager.shared.popupPosition {
        case .cursor:
            anchor = mouse
            origin = NSPoint(x: mouse.x, y: mouse.y - size.height)
        case .menuBarIcon:
            let icon = statusItemFrame ?? NSRect(origin: mouse, size: .zero)
            anchor = NSPoint(x: icon.midX, y: icon.minY)
            origin = NSPoint(x: icon.midX - size.width / 2, y: icon.minY - size.height)
        case .windowCenter:
            let target = frontmostWindowFrame() ?? NSScreen.main?.visibleFrame ?? .zero
            anchor = NSPoint(x: target.midX, y: target.midY)
            origin = NSPoint(x: target.midX - size.width / 2, y: target.midY - size.height / 2)
        case .screenCenter:
            let target = NSScreen.main?.visibleFrame ?? .zero
            anchor = NSPoint(x: target.midX, y: target.midY)
            origin = NSPoint(x: target.midX - size.width / 2, y: target.midY - size.height / 2)
        case .lastPosition:
            anchor = NSPoint(x: frame.midX, y: frame.midY)
            origin = frame.origin
        }

        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(anchor) }) ?? NSScreen.main else {
            return
        }

        let screenFrame = screen.visibleFrame
        let x = max(screenFrame.minX, min(origin.x, screenFrame.maxX - size.width))
        let y = max(screenFrame.minY, min(origin.y, screenFrame.maxY - size.height))
        setFrameOrigin(NSPoint(x: x, y: y))
    }

    /// Frame of the frontmost window not owned by Pesto, in AppKit screen coordinates.
    /// Our own windows are skipped so an open Preferences window doesn't become the target.
    private func frontmostWindowFrame() -> NSRect? {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]],
              let window = windows.first(where: {
                  ($0[kCGWindowOwnerPID as String] as? pid_t) != ownPID && ($0[kCGWindowLayer as String] as? Int) == 0
              }),
              let boundsDict = window[kCGWindowBounds as String] as? NSDictionary,
              let bounds = CGRect(dictionaryRepresentation: boundsDict),
              let primaryScreen = NSScreen.screens.first
        else { return nil }

        // CGWindow bounds have a top-left origin on the primary screen; AppKit uses bottom-left
        return NSRect(x: bounds.minX, y: primaryScreen.frame.maxY - bounds.maxY, width: bounds.width, height: bounds.height)
    }

    private func centerOnScreen() {
        guard let screen = NSScreen.main else { return }
        let screenFrame = screen.visibleFrame
        let x = screenFrame.midX - frame.width / 2
        let y = screenFrame.midY - frame.height / 2
        setFrameOrigin(NSPoint(x: x, y: y))
    }

    // MARK: - Position Persistence

    private func savePosition() {
        UserDefaults.standard.set(frame.origin.x, forKey: Self.positionXKey)
        UserDefaults.standard.set(frame.origin.y, forKey: Self.positionYKey)
        UserDefaults.standard.set(frame.width, forKey: Self.widthKey)
        UserDefaults.standard.set(frame.height, forKey: Self.heightKey)
    }

    private func restorePosition() {
        let savedX = UserDefaults.standard.object(forKey: Self.positionXKey) as? CGFloat
        let savedY = UserDefaults.standard.object(forKey: Self.positionYKey) as? CGFloat

        if let x = savedX, let y = savedY {
            setFrameOrigin(NSPoint(x: x, y: y))

            if let screen = NSScreen.main, !screen.visibleFrame.intersects(frame) {
                centerOnScreen()
            }
        } else {
            centerOnScreen()
        }
    }

    // MARK: - Overrides

    override func mouseDragged(with event: NSEvent) {
        super.mouseDragged(with: event)
        savePosition()
    }

    override func setFrame(_ frameRect: NSRect, display flag: Bool) {
        super.setFrame(frameRect, display: flag)
        savePosition()
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

// MARK: - Key-accepting Hosting View

class KeyAcceptingHostingView<Content: View>: NSHostingView<Content> {
    override var acceptsFirstResponder: Bool { true }

    // Workaround for a Swift optimizer crash (EarlyPerfInliner /
    // isCallerAndCalleeLayoutConstraintsCompatible) when inlining into this
    // generic NSHostingView subclass's implicit deinit under -O. Providing an
    // explicit deinit that opts out of optimization keeps the inliner off it.
    @_optimize(none)
    deinit {}
}
