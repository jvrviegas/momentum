import AppKit
import QuartzCore

/// How a connected app wants the focused window outlined (AI-14).
struct OutlineStyle: Equatable {
    /// sRGB, as 0xRRGGBB.
    let color: UInt32
    let width: CGFloat
}

/// Outlines one window with a click-through panel just above it. macOS doesn't say when another app's window
/// moves, so the panel reads the window's frame on every display refresh, but only while something may be moving it.
final class WindowOutline: NSObject {
    struct Target: Equatable {
        let window: WindowID
        /// The Desktop the window is on. The outline hides once the window leaves it.
        let space: SpaceID
        let style: OutlineStyle
    }

    private var target: Target?
    private var frame: CGRect?
    private var panel: NSPanel?
    private var link: CADisplayLink?
    private var followUntil = 0.0
    private var mouseDownMonitor: Any?

    /// How long to keep reading the frame after the last change. Apps report a move up to 110 ms late.
    private static let settleTime = 0.5

    func show(_ target: Target?) {
        guard let target else { hide(); return }
        if mouseDownMonitor == nil {
            // A drag moves the window before macOS reports it.
            mouseDownMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in self?.follow() }
        }
        if target != self.target || panel?.isVisible != true {
            self.target = target
            frame = nil
        }
        place()
        follow()
    }

    /// Something may be moving the window, so keep up with it for a while.
    func follow() {
        guard target != nil else { return }
        followUntil = CACurrentMediaTime() + Self.settleTime
        guard link == nil else { return }
        link = NSScreen.main?.displayLink(target: self, selector: #selector(tick))
        link?.add(to: .main, forMode: .common)
    }

    private func hide() {
        target = nil
        frame = nil
        panel?.orderOut(nil)
        stopFollowing()
        if let mouseDownMonitor { NSEvent.removeMonitor(mouseDownMonitor) }
        mouseDownMonitor = nil
    }

    private func stopFollowing() {
        link?.invalidate()
        link = nil
    }

    @objc private func tick() {
        place()
        if NSEvent.pressedMouseButtons & 1 == 0, CACurrentMediaTime() > followUntil { stopFollowing() }
    }

    private func place() {
        guard let target else { return }
        guard Spaces.space(for: target.window) == target.space, let live = Spaces.frame(of: target.window),
              let primary = NSScreen.screens.first else {
            frame = nil
            panel?.orderOut(nil)
            return
        }
        guard live != frame else { return }
        let isNew = frame == nil
        frame = live
        followUntil = max(followUntil, CACurrentMediaTime() + Self.settleTime)
        let panel = panel ?? Self.makePanel()
        self.panel = panel
        let width = target.style.width
        // The same flip converts in both directions.
        panel.setFrame(DisplayTopology.axFrame(fromAppKit: live.insetBy(dx: -width, dy: -width), primaryFrame: primary.frame),
                       display: true)
        guard isNew else { return }
        if let layer = panel.contentView?.layer {
            layer.borderColor = target.style.cgColor
            layer.borderWidth = width
            layer.cornerRadius = Spaces.cornerRadius(of: target.window) + width
        }
        // A panel stays on the Desktop where it was ordered in.
        if !panel.isOnActiveSpace { panel.orderOut(nil) }
        panel.order(.above, relativeTo: Int(target.window))
    }

    private static func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.transient, .ignoresCycle]
        let view = NSView()
        view.wantsLayer = true
        view.layer?.cornerCurve = .continuous
        view.setAccessibilityElement(false)
        panel.contentView = view
        return panel
    }
}

private extension OutlineStyle {
    var cgColor: CGColor {
        CGColor(srgbRed: CGFloat(color >> 16 & 0xFF) / 255, green: CGFloat(color >> 8 & 0xFF) / 255, blue: CGFloat(color & 0xFF) / 255, alpha: 1)
    }
}
