import AppKit
import QuartzCore

/// Narrow native boundary. Tests supply windows, topology, writes and clocks without starting AX observers.
struct TilingEnvironment {
    struct Window {
        let id: WindowID
        let bundleID: String?
        let readStandard: () -> Bool
        let readFrame: () -> CGRect?
        /// Asks the app now, where `readFrame` may report the last read.
        let readCurrentFrame: () async -> CGRect?
        /// Asks the app once Momentum's writes to the window have finished.
        let readSettledFrame: () async -> CGRect?
        let writeFrame: (CGRect, CGRect?, Bool, Bool) -> Bool
        let focus: () -> Void
        var readAppName: () -> String? = { nil }

        var isStandard: Bool { readStandard() }
        var frame: CGRect? { readFrame() }

        /// Reports the window as last read. Writes and focus run on the app's own queue;
        /// a write reports success once submitted.
        static func native(_ state: WindowObserver.WindowState, queues: AXQueues) -> Self {
            let window = state.window
            return Self(id: window.id, bundleID: state.bundleID,
                 readStandard: { state.isStandard }, readFrame: { state.frame },
                 readCurrentFrame: { await queues.run(window.pid) { window.frame } },
                 readSettledFrame: { await queues.settledFrame(of: window) },
                 writeFrame: {
                     queues.writeFrame(window, $0, from: $1, forceResize: $2, repairClamping: $3)
                     return true
                 },
                 focus: { queues.focus(window) },
                 readAppName: { NSRunningApplication(processIdentifier: window.pid)?.localizedName })
        }
    }

    struct DisplayLink {
        let invalidate: () -> Void
    }

    var inventory: () -> Spaces.DisplayInventory
    /// One display, without the Desktop list that makes `inventory` slow; its Space's kind is unknown.
    var display: (DisplayID) -> DisplayTopology.Display?
    var windows: () -> [Window]
    var focusedWindow: () -> Window?
    var space: (WindowID) -> SpaceID?
    /// The same as `space` for several windows, without waiting on the main thread.
    var spaces: ([WindowID]) async -> [WindowID: SpaceID]
    /// The Spaces that have windows other than the given ones, or nil when that can't be told.
    var occupiedSpaces: (Set<WindowID>) async -> Set<SpaceID>?
    var existingWindowIDs: () -> Set<WindowID>?
    /// Whether WindowServer draws the window. An app that closes a window by hiding it leaves it on its Desktop.
    var isOrderedIn: (WindowID) -> Bool = { _ in true }
    var serverFrame: (WindowID) -> CGRect?
    var moveToSpace: (WindowID, SpaceID) async throws -> Void
    /// Switches to Desktop N; the pressed hotkey, if any, tells whether macOS already has the key press.
    var switchDesktop: (Int, KeyCombo?) async -> SpaceMover.SwitchResult
    var restartDock: () async -> Bool
    var mousePressed: () -> Bool
    var cursor: () -> CGPoint?
    var reduceMotion: () -> Bool
    var now: () -> Double
    var makeDisplayLink: (DisplayID, @escaping () -> Bool) -> DisplayLink?
    var wait: () async throws -> Void
    var reportError: () -> Void
    /// Rereads windows, which `windows` and `focusedWindow` then report. Nil when they're always current.
    var reload: (() async -> Void)? = nil
    /// Shows where a dragged window can go; nil hides it.
    var showDropTargets: (DropTargets?) -> Void = { _ in }
    /// Outlines a window and follows it; nil removes the outline.
    var showOutline: (WindowOutline.Target?) -> Void = { _ in }

    static func native(observer: WindowObserver) -> Self {
        let overlay = DropTargetOverlay(), outline = WindowOutline()
        observer.onFrameChange = { outline.follow() }
        return Self(inventory: { Spaces.displayInventory() },
             display: { Spaces.display($0) },
             windows: { observer.windows.map { .native($0, queues: observer.queues) } },
             focusedWindow: {
                 guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
                       let window = observer.focusedWindow(in: pid) else { return nil }
                 return .native(window, queues: observer.queues)
             },
             space: { Spaces.space(for: $0) },
             spaces: { await Spaces.spaces(for: $0) },
             occupiedSpaces: { await Spaces.occupied(by: observer.watchedApps, ignoring: $0) },
             existingWindowIDs: {
                 guard let list = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID)
                     as? [[String: Any]] else { return nil }
                 return Set(list.compactMap { $0[kCGWindowNumber as String] as? WindowID })
             },
             isOrderedIn: { Spaces.isOrderedIn($0) },
             serverFrame: { AXWindow.serverFrame(for: $0) },
             moveToSpace: { try await SpaceMover.move(windowID: $0, toSpace: $1) },
             switchDesktop: { await SpaceMover.switchTo(desktop: $0, pressed: $1) },
             restartDock: { await SpaceMover.restartDock() },
             mousePressed: { NSEvent.pressedMouseButtons & 1 != 0 },
             cursor: { CGEvent(source: nil)?.location },
             reduceMotion: { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion },
             now: { CACurrentMediaTime() },
             makeDisplayLink: { id, tick in
                 guard let screen = NSScreen.screens.first(where: {
                     ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == id
                 }) else { return nil }
                 let proxy = TilingDisplayLinkTarget(tick: tick)
                 let link = screen.displayLink(target: proxy, selector: #selector(TilingDisplayLinkTarget.tick(_:)))
                 link.add(to: .main, forMode: .common)
                 return DisplayLink(invalidate: { link.invalidate() })
             },
             wait: { try await Task.sleep(for: .milliseconds(20)) },
             reportError: { NSSound.beep() },
             reload: { await observer.reload() },
             showDropTargets: { overlay.show($0) },
             showOutline: { outline.show($0) })
    }
}

/// Link retains this proxy, never the manager. An abandoned weak tick owner invalidates its link.
private final class TilingDisplayLinkTarget: NSObject {
    private let onTick: () -> Bool
    init(tick: @escaping () -> Bool) { onTick = tick }
    @objc func tick(_ link: CADisplayLink) {
        if !onTick() { link.invalidate() }
    }
}
