import AppKit
import Observation
import os

/// Names main-thread tiling work in Instruments traces.
let tilingSignposter = OSSignposter(subsystem: "com.joaoviegas.Momentum", category: "tiling")

/// Independent layouts for each logical display and native Desktop.
@Observable final class TilingManager {
    var isEnabled = true {
        didSet {
            if !isEnabled {
                moveTask?.cancel(); pointerReleaseTask?.cancel(); cancelAnimations()
                setAside.removeAll(); noRoomMessage = nil
            }
            refresh()
            updateOutline()
            onStateChange?()
        }
    }
    private(set) var isTrusted = false {
        didSet { onStateChange?() }
    }
    /// Says which windows float because they don't fit (MD-31).
    private(set) var noRoomMessage: String?
    private(set) var lastDesktopMoveError: String?
    private(set) var lastDesktopSwitchError: String?
    private(set) var isRecoveringDock = false
    private(set) var canRecoverDesktopSwitching = false

    /// Tells the automation interface that tiling, displays or Desktops may have changed.
    @ObservationIgnored var onStateChange: (() -> Void)?
    /// Space at the edges of displays that connected apps keep free of tiles (AI-09).
    @ObservationIgnored private var reservations: [DisplayID: EdgeReservation] = [:]
    /// How a connected app wants the focused window outlined, or nil for no outline (AI-14).
    @ObservationIgnored var outline: OutlineStyle? {
        didSet { if outline != oldValue { updateOutline() } }
    }
    @ObservationIgnored private var outlined: WindowOutline.Target?

    @ObservationIgnored private let configStore: ConfigStore
    @ObservationIgnored private let observer = WindowObserver()
    @ObservationIgnored private let environment: TilingEnvironment
    @ObservationIgnored private let usesNativeEnvironment: Bool
    @ObservationIgnored private(set) var layoutState = DisplayLayoutState()
    @ObservationIgnored private var inventory = Spaces.DisplayInventory(topology: DisplayTopology(displays: []), desktops: [:])
    @ObservationIgnored private var windows: [WindowID: TilingEnvironment.Window] = [:]
    @ObservationIgnored private var floating: Set<WindowID> = []
    @ObservationIgnored private var isUpdatingLayout = false
    @ObservationIgnored private var deferredRefreshTask: Task<Void, Never>?
    @ObservationIgnored private var reloadTask: Task<Void, Never>?
    @ObservationIgnored private var needsReload = false
    @ObservationIgnored private(set) var actionTask: Task<Void, Never>?
    @ObservationIgnored private(set) var desktopSwitchTask: Task<Void, Never>?
    @ObservationIgnored private(set) var moveTask: Task<Void, Never>?
    @ObservationIgnored private(set) var pointerReleaseTask: Task<Void, Never>?
    @ObservationIgnored private(set) var dragTask: Task<Void, Never>?
    @ObservationIgnored private var isSuspended = false
    @ObservationIgnored private var isTrackingDrag = false
    @ObservationIgnored private var dragResized = false
    @ObservationIgnored private var dragSource: LayoutKey?
    /// The dragged window's layout before the drag. Each step of a resize starts from it (MD-39).
    @ObservationIgnored private var dragStart: BSPTree?
    @ObservationIgnored private var animations: [DisplayID: AnimationState] = [:]
    /// Sizes apps kept when Momentum asked for less (MD-22). Forgotten on Retile and when the window closes.
    @ObservationIgnored private var minimumSizes: [WindowID: CGSize] = [:]
    /// The frame Momentum last asked each window to take. A size check that no longer matches it is out of date,
    /// and a window still at its origin belongs to that frame's display (`placement`).
    @ObservationIgnored private var requested: [WindowID: CGRect] = [:]
    /// How many frames Momentum has written to each window. A size check that sees another write since it was
    /// queued may have read the window while it was moving (MD-22).
    @ObservationIgnored private var writeCounts: [WindowID: Int] = [:]
    /// Windows each layout set aside because they don't fit. Momentum moves them to the center once.
    @ObservationIgnored private var setAside: [LayoutKey: Set<WindowID>] = [:]
    @ObservationIgnored private(set) var sizeCheckTask: Task<Void, Never>?
    /// Windows in the scratchpad (MD-43). They float, and hide on the last Desktop.
    @ObservationIgnored private(set) var scratchpad: [WindowID] = [] {
        didSet { if scratchpad.isEmpty { scratchpadSpace = nil } }
    }
    @ObservationIgnored private var scratchpadTree = BSPTree()
    /// The Desktop that shows the scratchpad, or nil while it's hidden.
    @ObservationIgnored private var scratchpadSpace: SpaceID?
    /// The scratchpad window that had the focus last, and the window that had it before the scratchpad showed.
    @ObservationIgnored private var scratchpadFocus: WindowID?
    @ObservationIgnored private var focusBeforeScratchpad: WindowID?
    @ObservationIgnored private(set) var tuckAwayTask: Task<Void, Never>?

    /// Apps that size windows in steps (like Terminal's character grid) can end up to this much larger than
    /// asked without having a minimum size (MD-23). Terminal rounds by about 3 pt at its default font.
    private static let sizeStep: CGFloat = 8
    /// How far a shortcut moves a divider, as in Hyprland-based desktops like Omarchy.
    private static let dividerStep: CGFloat = 100
    /// How much of the tiling area stays free around the scratchpad, so the tiles under it show.
    private static let scratchpadMargin: CGFloat = 40

    private struct AnimationState {
        let key: LayoutKey
        let bounds: CGRect
        var model = WindowAnimation()
        var frames: [WindowID: CGRect] = [:]
        var targets: [WindowID: CGRect] = [:]
        var link: TilingEnvironment.DisplayLink?
        /// Tells this animation's Space checks apart from those of an animation that replaced it.
        let id = UUID()
        var spaceCheck: Task<Void, Never>?
        /// Windows the last Space check found on another Space, or on none.
        var offSpace: Set<WindowID> = []
    }

    init(configStore: ConfigStore, environment: TilingEnvironment? = nil, initiallyTrusted: Bool = false) {
        self.configStore = configStore
        self.environment = environment ?? .native(observer: observer)
        usesNativeEnvironment = environment == nil
        // Only injected environments can bypass the independent production Accessibility wait.
        isTrusted = environment != nil && initiallyTrusted
    }

    private var config: Config { configStore.config }

    func start() async {
        if !usesNativeEnvironment { refresh(); return }
        await Permissions.waitForAccessibility()
        isTrusted = true
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 1)
        observer.onEvent = { [weak self] in
            self?.refresh()
            // A refresh reports the state itself, but there is none while tiling is paused.
            if self?.isEnabled == false { self?.onStateChange?() }
        }
        observer.onUserDrag = { [weak self] window, resized in
            self?.trackDrag(of: window.id, isResize: resized)
        }
        observer.start()
        refresh()
    }

    func configurationDidChange() { refresh() }
    func retile() { startOver(); refresh() }
    func dismissDesktopMoveError() { lastDesktopMoveError = nil }
    func dismissDesktopSwitchError() {
        lastDesktopSwitchError = nil
        canRecoverDesktopSwitching = false
    }

    func recoverDesktopSwitching() async {
        guard canRecoverDesktopSwitching, !isRecoveringDock, !isSuspended else { return }
        desktopSwitchTask?.cancel()
        isRecoveringDock = true
        defer { isRecoveringDock = false }
        if await environment.restartDock() { dismissDesktopSwitchError() }
        else { lastDesktopSwitchError = "The Dock couldn't be restarted. Try again or restart it manually." }
    }

    /// Without which Desktops have windows, because only `automationStateWithWindows` waits for that.
    var automationState: AutomationState { automationState(occupied: nil) }

    func automationStateWithWindows() async -> AutomationState {
        automationState(occupied: await environment.occupiedSpaces(Set(scratchpad)))
    }

    private func automationState(occupied: Set<SpaceID>?) -> AutomationState {
        AutomationState(inventory: inventoryNow(), tiling: !isTrusted ? .needsPermission : isEnabled ? .active : .paused,
                        occupied: occupied)
    }

    func reserve(_ reservations: [DisplayID: EdgeReservation]) {
        guard reservations != self.reservations else { return }
        self.reservations = reservations
        refresh()
    }

    private func inventoryNow() -> Spaces.DisplayInventory {
        let live = environment.inventory()
        guard !reservations.isEmpty else { return live }
        return .init(topology: .init(displays: live.topology.displays.map(reserving)), desktops: live.desktops)
    }

    private func reserving(_ display: DisplayTopology.Display) -> DisplayTopology.Display {
        reservations[display.id].map(display.reserving) ?? display
    }

    private func refresh() {
        guard isEnabled, isTrusted, !isSuspended, !isTrackingDrag else { return }
        guard let reload = environment.reload else { reconcile(); return }
        // Reading windows waits on other apps, so it runs off the main thread; reconcile once it lands.
        // Events during a reload ask for one more, so the layout always ends on the latest windows.
        guard reloadTask == nil else { needsReload = true; return }
        reloadTask = Task { [weak self] in
            let signpost = tilingSignposter.beginInterval("reload", id: tilingSignposter.makeSignpostID())
            await reload()
            tilingSignposter.endInterval("reload", signpost)
            guard let self else { return }
            reloadTask = nil
            reconcile()
            if needsReload { needsReload = false; refresh() }
        }
    }

    /// `prioritizing` joins its layout ahead of the other windows, so it's the last one set aside (MD-29).
    private func reconcile(prioritizing: WindowID? = nil) {
        guard isEnabled, isTrusted, !isSuspended, !isTrackingDrag else { return }
        // A synchronous frame write (as in tests) can deliver another event while an update is in flight.
        // Finish that update before reconciling again; no timed debounce is needed.
        guard !isUpdatingLayout else { deferRefresh(); return }
        isUpdatingLayout = true
        let signpost = tilingSignposter.beginInterval("refresh")
        defer { isUpdatingLayout = false; tilingSignposter.endInterval("refresh", signpost) }
        inventory = inventoryNow()
        for (id, state) in animations where bounds(for: state.key, in: inventory) != state.bounds {
            cancelAnimation(on: id)
        }
        tuckAwayScratchpad()
        let current = environment.windows()
        // Listing every window is slow, and only a window without a Space needs it.
        lazy var existing = environment.existingWindowIDs()
        var memberships: [WindowID: DisplayLayoutState.Membership] = [:]
        let remembered = Set(layoutState.trees.values.flatMap(\.windows)).union(floating).union(scratchpad).union(current.map(\.id))
        for id in remembered {
            if let space = environment.space(id) { memberships[id] = .space(space) }
            else if existing?.contains(id) == false { memberships[id] = .closed }
        }
        floating = floating.filter { memberships[$0] != .closed }
        scratchpad = scratchpad.filter { memberships[$0] != .closed }
        minimumSizes = minimumSizes.filter { memberships[$0.key] != .closed }
        requested = requested.filter { memberships[$0.key] != .closed }
        writeCounts = writeCounts.filter { memberships[$0.key] != .closed }

        var visible: [LayoutKey: DisplayLayoutState.VisibleLayout] = [:]
        var ids: [LayoutKey: [WindowID]] = [:]
        for display in inventory.topology.eligibleDisplays {
            guard let space = display.activeSpace?.id else { continue }
            ids[LayoutKey(displayID: display.id, spaceID: space)] = []
        }
        windows.removeAll(keepingCapacity: true)
        for window in current {
            guard window.isStandard, windows[window.id] == nil, let frame = window.frame,
                  let display = inventory.topology.owner(of: placement(of: window.id, at: frame)), display.isEligible,
                  let space = display.activeSpace?.id, memberships[window.id] == .space(space) else { continue }
            windows[window.id] = window
            if !isFloating(window) { ids[LayoutKey(displayID: display.id, spaceID: space), default: []].append(window.id) }
        }
        // An app that hasn't answered lists none of its windows, and a Desktop that was hidden when an app last
        // answered has none either. Windows no app reports but that are still on this Desktop and drawn keep their
        // place (MD-18); closing, moving to another Desktop, hiding, or being reported as not tileable still removes
        // them. An app that closes a window by hiding it leaves it on its Desktop, but WindowServer doesn't draw it.
        let reported = Set(current.map(\.id))
        for (key, tree) in layoutState.trees where ids[key] != nil {
            ids[key]?.append(contentsOf: tree.windows.filter {
                !reported.contains($0) && memberships[$0] == .space(key.spaceID) && environment.isOrderedIn($0)
            })
        }
        for (key, list) in ids {
            guard let display = inventory.topology.displays.first(where: { $0.id == key.displayID }) else { continue }
            visible[key] = .init(bounds: display.tilingBounds(padding: config.outerPadding), windows: list)
        }
        // The display that holds each Desktop. One that several displays list (shared Spaces) has no single owner.
        var spaceOwners: [SpaceID: DisplayID] = [:]
        var sharedSpaces: Set<SpaceID> = []
        for (display, snapshot) in inventory.desktops {
            for space in snapshot.desktopSpaces where spaceOwners.updateValue(display, forKey: space) != nil {
                sharedSpaces.insert(space)
            }
        }
        for space in sharedSpaces { spaceOwners[space] = nil }
        layoutState.reconcile(visible: visible, connectedDisplays: Set(inventory.topology.displays.map(\.id)),
                              membership: memberships, focused: environment.focusedWindow()?.id,
                              prioritized: prioritizing, spaceOwners: spaceOwners)
        for key in visible.keys { apply(key) }
        layOutScratchpad()
        setAside = setAside.filter { layoutState.trees[$0.key] != nil }
        updateNoRoomMessage(on: visible.keys)
        updateOutline()
        onStateChange?()
    }

    /// Outlines the focused window, tiled or floating, while a display shows its Desktop.
    private func updateOutline() {
        var target: WindowOutline.Target?
        if let outline, isEnabled, isTrusted, let window = environment.focusedWindow(), window.isStandard,
           let space = environment.space(window.id),
           inventory.topology.eligibleDisplays.contains(where: { $0.activeSpace?.id == space }) {
            target = .init(window: window.id, space: space, style: outline)
        }
        guard target != nil || outlined != nil else { return }
        outlined = target
        environment.showOutline(target)
    }

    private func deferRefresh() {
        guard deferredRefreshTask == nil else { return }
        deferredRefreshTask = Task { [weak self] in
            guard let self else { return }
            deferredRefreshTask = nil
            refresh()
        }
    }

    private func apply(_ key: LayoutKey) {
        guard let bounds = bounds(for: key, in: inventory),
              let arrangement = arrangement(for: key, bounds: bounds) else { return }
        let targets = arrangement.frames
        let current = Dictionary(uniqueKeysWithValues: targets.keys.compactMap { id in
            windows[id]?.frame.map { (id, $0) }
        })
        // Programmatic AX writes while the button is held look like user drags to the observer.
        if environment.mousePressed() { refreshAfterPointerRelease(); return }
        placeAside(arrangement.setAside, in: key, bounds: bounds)
        for (id, frame) in targets { requested[id] = frame }
        guard config.shouldAnimate(reduceMotion: environment.reduceMotion()) else {
            cancelAnimation(on: key.displayID)
            writeImmediately(targets)
            return
        }
        if let previous = animations[key.displayID], previous.key != key || previous.bounds != bounds {
            cancelAnimation(on: key.displayID)
        }
        var state = animations[key.displayID] ?? AnimationState(key: key, bounds: bounds)
        state.model.retarget(to: targets, currentFrames: current, at: environment.now())
        guard state.model.isActive else { cancelAnimation(on: key.displayID); return }
        state.frames = current
        state.targets = targets
        if state.link == nil {
            state.link = environment.makeDisplayLink(key.displayID) { [weak self] in
                guard let self else { return false }
                return animateFrame(on: key.displayID)
            }
        }
        guard state.link != nil else {
            cancelAnimation(on: key.displayID)
            writeImmediately(targets)
            return
        }
        animations[key.displayID] = state
    }

    private func refreshAfterPointerRelease() {
        guard pointerReleaseTask == nil else { return }
        pointerReleaseTask = Task { [weak self] in
            guard let self else { return }
            defer { pointerReleaseTask = nil }
            do {
                while environment.mousePressed() {
                    try Task.checkCancellation()
                    try await environment.wait()
                }
                try Task.checkCancellation()
                refresh()
            } catch { } // Disabled/cancelled work must not write frames.
        }
    }

    private func writeImmediately(_ targets: [WindowID: CGRect]) {
        var written: [WindowID: CGRect] = [:]
        for (id, frame) in targets {
            guard let window = windows[id], let current = window.frame, current != frame else { continue }
            _ = write(window, frame, from: current, forceResize: current.size != frame.size, repairClamping: true)
            written[id] = frame
        }
        checkSizes(written)
    }

    private func arrangement(for key: LayoutKey, bounds: CGRect) -> DisplayLayoutState.Arrangement? {
        layoutState.arrangement(for: key, bounds: bounds, gap: config.gap, minimums: minimumSizes)
    }

    /// Moves windows that no longer fit to the center of the display (MD-27). After that they float
    /// wherever people put them.
    private func placeAside(_ ids: Set<WindowID>, in key: LayoutKey, bounds: CGRect) {
        let placed = setAside[key] ?? []
        setAside[key] = ids
        for id in ids.subtracting(placed) {
            guard let window = windows[id], let current = window.frame else { continue }
            let frame = Self.centered(current.size, in: bounds)
            requested[id] = frame
            if frame != current { _ = write(window, frame, from: current, forceResize: false, repairClamping: true) }
        }
    }

    private func write(_ window: TilingEnvironment.Window, _ frame: CGRect, from previous: CGRect?,
                       forceResize: Bool, repairClamping: Bool) -> Bool {
        writeCounts[window.id, default: 0] += 1
        return window.writeFrame(frame, previous, forceResize, repairClamping)
    }

    /// Where Momentum put the window. An app that kept it larger than asked doesn't move it to another display.
    private func placement(of id: WindowID, at frame: CGRect) -> CGRect {
        guard let asked = requested[id], asked.width > 0, asked.height > 0,
              abs(frame.minX - asked.minX) <= 1, abs(frame.minY - asked.minY) <= 1 else { return frame }
        return asked
    }

    /// Centered in `bounds`, or at its top or left edge where `size` is larger.
    static func centered(_ size: CGSize, in bounds: CGRect) -> CGRect {
        func origin(_ start: CGFloat, _ available: CGFloat, _ length: CGFloat) -> CGFloat {
            length > available ? start : (start + (available - length) / 2).rounded(.down)
        }
        return CGRect(x: origin(bounds.minX, bounds.width, size.width), y: origin(bounds.minY, bounds.height, size.height),
                      width: size.width, height: size.height)
    }

    private func isSetAside(_ id: WindowID) -> Bool {
        setAside.values.contains { $0.contains(id) }
    }

    /// Learns minimum sizes from the sizes apps kept after Momentum's last write to each window (MD-22).
    private func checkSizes(_ frames: [WindowID: CGRect]) {
        var checks: [Task<Void, Never>] = []
        for (id, frame) in frames {
            guard let window = windows[id] else { continue }
            let writes = writeCounts[id]
            checks.append(Task { [weak self] in
                let size = await window.readSettledFrame()?.size
                guard let self, learnMinimumSize(of: id, requested: frame, kept: size, writes: writes) else { return }
                refresh()
            })
        }
        guard !checks.isEmpty else { return }
        // Waits for earlier checks too, so awaiting the latest one waits for every check still running.
        let earlier = sizeCheckTask
        sizeCheckTask = Task {
            await earlier?.value
            for check in checks { await check.value }
        }
    }

    private func learnMinimumSize(of id: WindowID, requested frame: CGRect, kept size: CGSize?, writes: Int?) -> Bool {
        // A newer layout, the user's drag, or a write since the check was queued (a layout that moves the window
        // back toward the same frame) makes the answer out of date. The window's next check measures it again.
        guard let size, requested[id] == frame, writeCounts[id] == writes, !environment.mousePressed() else { return false }
        if abs(size.width - frame.width) > 2 || abs(size.height - frame.height) > 2 {
            let app = windows[id]?.bundleID ?? "?"
            tilingSignposter.emitEvent("size", """
                \(app, privacy: .public) asked \(Int(frame.width))x\(Int(frame.height)) \
                kept \(Int(size.width))x\(Int(size.height))
                """)
        }
        let known = minimumSizes[id] ?? .zero
        var minimum = known
        if size.width > frame.width + Self.sizeStep { minimum.width = max(known.width, size.width.rounded(.up)) }
        if size.height > frame.height + Self.sizeStep { minimum.height = max(known.height, size.height.rounded(.up)) }
        guard minimum != known else { return false }
        minimumSizes[id] = minimum
        return true
    }

    /// Retile measures minimum sizes again and makes the tiles in view equal (MD-24).
    private func startOver() {
        minimumSizes.removeAll()
        for key in layoutState.trees.keys where bounds(for: key, in: inventory) != nil { layoutState.evenOut(key) }
    }

    private func updateNoRoomMessage(on keys: some Collection<LayoutKey>) {
        let ids = keys.flatMap { setAside[$0] ?? [] }
        let message: String? = switch ids.count {
        case 0: nil
        case 1: "\(windows[ids[0]]?.readAppName() ?? "A window") floats until there's room to tile it."
        default: "\(ids.count) windows float until there's room to tile them."
        }
        if message != noRoomMessage { noRoomMessage = message }
    }

    private func animateFrame(on display: DisplayID) -> Bool {
        guard var state = animations[display] else { return false }
        guard !isUpdatingLayout else { return true }
        isUpdatingLayout = true
        let signpost = tilingSignposter.beginInterval("tick")
        defer { isUpdatingLayout = false; tilingSignposter.endInterval("tick", signpost) }
        // Still showing the animation's Space also means the display is still eligible: a Space's kind never changes.
        guard isEnabled, isTrusted, !isSuspended, !isTrackingDrag,
              let live = environment.display(display).map(reserving), live.activeSpace?.id == state.key.spaceID,
              live.tilingBounds(padding: config.outerPadding) == state.bounds,
              state.offSpace.isDisjoint(with: state.targets.keys) else {
            cancelAnimation(on: display)
            refresh()
            return false
        }
        if state.spaceCheck == nil { state.spaceCheck = checkSpaces(of: state, on: display) }
        if environment.mousePressed() { return true }
        if !config.shouldAnimate(reduceMotion: environment.reduceMotion()) {
            writeImmediately(state.targets)
            cancelAnimation(on: display)
            return false
        }
        let resizing = state.model.resizingWindows
        for (id, frame) in state.model.frames(at: environment.now()) {
            guard let window = windows[id] else { continue }
            let finalResize = resizing.contains(id) && !state.model.isAnimating(id)
            let write = tilingSignposter.beginInterval("write", "\(window.bundleID ?? "?", privacy: .public)")
            let succeeded = self.write(window, frame, from: state.frames[id], forceResize: finalResize,
                                       repairClamping: finalResize)
            tilingSignposter.endInterval("write", write)
            state.frames[id] = succeeded ? frame : nil
        }
        animations[display] = state
        if !state.model.isActive {
            checkSizes(state.targets)
            cancelAnimation(on: display)
            return false
        }
        return true
    }

    /// Windows' Spaces are read off the main thread, because WindowServer can take milliseconds to answer
    /// while windows resize; a window that left the animation's Space stops it on the next frame.
    private func checkSpaces(of state: AnimationState, on display: DisplayID) -> Task<Void, Never> {
        let windows = Array(state.targets.keys), animation = state.id, space = state.key.spaceID
        return Task { [weak self, environment] in
            let spaces = await environment.spaces(windows)
            guard let self, animations[display]?.id == animation else { return }
            animations[display]?.spaceCheck = nil
            // The next frame compares these with its targets, so a window the animation stopped moving doesn't count.
            animations[display]?.offSpace = Set(windows.filter { spaces[$0] != space })
        }
    }

    private func cancelAnimation(on display: DisplayID) {
        animations[display]?.spaceCheck?.cancel()
        animations[display]?.link?.invalidate()
        animations[display] = nil
    }

    private func cancelAnimations() {
        for id in Array(animations.keys) { cancelAnimation(on: id) }
    }

    private func bounds(for key: LayoutKey, in snapshot: Spaces.DisplayInventory) -> CGRect? {
        guard let display = snapshot.topology.displays.first(where: { $0.id == key.displayID }),
              display.isEligible, display.activeSpace?.id == key.spaceID else { return nil }
        return display.tilingBounds(padding: config.outerPadding)
    }

    private func key(for window: TilingEnvironment.Window, in snapshot: Spaces.DisplayInventory) -> LayoutKey? {
        guard window.isStandard, let frame = window.frame,
              let display = snapshot.topology.owner(of: placement(of: window.id, at: frame)), display.isEligible,
              let space = display.activeSpace?.id, environment.space(window.id) == space else { return nil }
        return LayoutKey(displayID: display.id, spaceID: space)
    }

    private func isFloating(_ window: TilingEnvironment.Window) -> Bool {
        floating.contains(window.id) || scratchpad.contains(window.id) || window.bundleID.map(config.floatingBundleIDs.contains) == true
    }

    /// Runs `action` for a connected app and returns why it couldn't, or nil once it's done.
    func performForApp(_ action: Action) async -> String? {
        guard isTrusted else { return "Momentum needs its tiling permissions." }
        guard !isSuspended, !isRecoveringDock, !isTrackingDrag else { return "Momentum is busy moving a window." }
        switch action {
        case .switchToDesktop, .previousDesktop, .nextDesktop:
            perform(action, isKeyPress: false)
            // macOS's shortcut can be Momentum's too. Sending it then fires that one, which takes over the switch.
            while let task = desktopSwitchTask {
                await task.value
                if task == desktopSwitchTask { break }
            }
            return lastDesktopSwitchError
        case .toggleScratchpad where !isEnabled, .sendToScratchpad where !isEnabled: break
        case .sendToDesktop, .sendAndFollowToDesktop, .toggleScratchpad, .sendToScratchpad:
            dismissDesktopMoveError(); dismissDesktopSwitchError()
            perform(action)
            await actionTask?.value
            await moveTask?.value
            return lastDesktopMoveError ?? lastDesktopSwitchError
        default: break
        }
        guard isEnabled else { return "Window Tiling is paused." }
        perform(action)
        await actionTask?.value
        return nil
    }

    /// `isKeyPress` is false when no key was pressed, so macOS can't have the shortcut already.
    func perform(_ action: Action, isKeyPress: Bool = true) {
        guard isTrusted, !isSuspended, !isRecoveringDock, !isTrackingDrag else { return }
        switch action {
        case .switchToDesktop, .previousDesktop, .nextDesktop, .toggleKeepAwake, .toggleFlow, .endFlow: break
        default:
            guard let reload = environment.reload else { break }
            // Act on the windows as they are now, in the order the shortcuts were pressed.
            let signpost = tilingSignposter.beginInterval("action", id: tilingSignposter.makeSignpostID())
            let previous = actionTask
            actionTask = Task { [weak self] in
                await previous?.value
                await reload()
                self?.performNow(action, isKeyPress: isKeyPress)
                tilingSignposter.endInterval("action", signpost)
            }
            return
        }
        performNow(action, isKeyPress: isKeyPress)
    }

    private func performNow(_ action: Action, isKeyPress: Bool) {
        guard isTrusted, !isSuspended, !isRecoveringDock, !isTrackingDrag else { return }
        switch action {
        case .sendToDesktop(let number): sendToDesktop(number, follows: false)
        case .sendAndFollowToDesktop(let number): sendToDesktop(number, follows: true)
        case .switchToDesktop(let number):
            let pressed = isKeyPress ? config.bindings[.switchToDesktop(number)] ?? nil : nil
            switchDesktop(pressed: pressed) { number }
        case .previousDesktop: switchDesktop { [weak self] in await self?.neighborDesktop(.previous) }
        case .nextDesktop: switchDesktop { [weak self] in await self?.neighborDesktop(.next) }
        case _ where !isEnabled: break
        case .focus(let direction): focus(direction)
        case .move(let direction): swap(direction)
        case .toggleFloat:
            guard let window = environment.focusedWindow(), window.isStandard, !scratchpad.contains(window.id) else { return }
            // Floating by choice or for lack of room, the window joins tiling ahead of the others (MD-29).
            if floating.remove(window.id) != nil || isSetAside(window.id) {
                reconcile(prioritizing: window.id)
                if isSetAside(window.id) { environment.reportError() }
            } else {
                floating.insert(window.id)
                reconcile()
            }
        case .retile:
            startOver()
            reconcile()
        case .moveDivider(let direction):
            editFocusedLayout { [config, minimumSizes] tree, window, bounds, hidden in
                tree.moveDivider(direction, nextTo: window, by: Self.dividerStep, in: bounds, gap: config.gap,
                                 minimums: minimumSizes, hidden: hidden)
            }
        case .toggleScratchpad: toggleScratchpad()
        case .sendToScratchpad: sendToScratchpad()
        case .rotateSplit: editFocusedLayout { tree, window, _, hidden in tree.rotateSplit(of: window, hidden: hidden) }
        case .toggleKeepAwake, .toggleFlow, .endFlow: break
        case .sendToPreviousDisplay: sendToDisplay(.previous)
        case .sendToNextDisplay: sendToDisplay(.next)
        }
    }

    private func switchDesktop(pressed: KeyCombo? = nil, to number: @escaping () async -> Int?) {
        cancelAnimations()
        desktopSwitchTask?.cancel()
        dismissDesktopSwitchError()
        desktopSwitchTask = Task { [weak self] in
            guard let number = await number(), !Task.isCancelled else { return }
            await self?.showDesktop(number, pressed: pressed)
        }
    }

    /// The Desktop with a window that comes before or after this one, or nil to stay here.
    private func neighborDesktop(_ step: DisplayTopology.Step) async -> Int? {
        guard let occupied = await environment.occupiedSpaces(Set(scratchpad)), !Task.isCancelled else { return nil }
        guard let desktops = inventoryNow().sharedDesktops else {
            lastDesktopSwitchError = Self.unknownNumbers
            return nil
        }
        return Spaces.neighbor(step, in: desktops, occupied: occupied)
    }

    private static let unknownNumbers = "Momentum can't tell how macOS numbers Desktops while each display has its own."

    /// Returns whether macOS switched, or can't tell.
    @discardableResult
    private func showDesktop(_ number: Int, pressed: KeyCombo? = nil) async -> Bool {
        var result = await environment.switchDesktop(number, pressed)
        // After a wake or display change the Dock can ignore Desktop shortcuts until it restarts.
        // Restarting it restores minimized windows on some macOS builds, so it's the last resort.
        if result == .timedOut, !Task.isCancelled {
            isRecoveringDock = true
            let restarted = await environment.restartDock()
            isRecoveringDock = false
            guard restarted else {
                canRecoverDesktopSwitching = true
                lastDesktopSwitchError = "The Dock couldn't be restarted. Try again or restart it manually."
                return false
            }
            // The key press is long over, so this one always sends the shortcut.
            result = await environment.switchDesktop(number, nil)
        }
        guard !Task.isCancelled else { return false }
        switch result {
        case .timedOut:
            canRecoverDesktopSwitching = true
            lastDesktopSwitchError = "Desktop switching didn't respond, even after restarting the Dock. You can restart it again manually."
        case .shortcutUnavailable:
            lastDesktopSwitchError = "Enable the Switch to Desktop \(number) shortcut in System Settings → Keyboard → Keyboard Shortcuts → Mission Control."
        case .completed, .unchecked: return true
        case .cancelled: break
        }
        return false
    }

    private func focus(_ direction: Direction) {
        reconcile()
        if let window = environment.focusedWindow(), scratchpad.contains(window.id) {
            let frames = Dictionary(uniqueKeysWithValues: scratchpad.compactMap { id in windows[id]?.frame.map { (id, $0) } })
            if let neighbor = BSPTree.neighbor(of: window.id, direction: direction, in: frames) { windows[neighbor]?.focus() }
            return
        }
        guard let window = environment.focusedWindow(), let key = key(for: window, in: inventory),
              let bounds = bounds(for: key, in: inventory), let local = arrangement(for: key, bounds: bounds)?.frames,
              local[window.id] != nil else { return }
        if let neighbor = BSPTree.neighbor(of: window.id, direction: direction, in: local) {
            windows[neighbor]?.focus()
            return
        }
        var frames: [WindowID: CGRect] = [:]
        var owners: [WindowID: DisplayID] = [:]
        for candidate in layoutState.trees.keys {
            guard let bounds = self.bounds(for: candidate, in: inventory),
                  let arrangement = arrangement(for: candidate, bounds: bounds) else { continue }
            for (id, frame) in arrangement.frames where windows[id] != nil {
                frames[id] = frame
                owners[id] = candidate.displayID
            }
        }
        if let neighbor = inventory.topology.crossDisplayNeighbor(of: window.id, direction: direction,
                                                                  frames: frames, owners: owners) {
            windows[neighbor]?.focus()
        }
    }

    private func swap(_ direction: Direction) {
        reconcile()
        guard let window = environment.focusedWindow(), let key = key(for: window, in: inventory),
              let bounds = bounds(for: key, in: inventory) else { return }
        if layoutState.swap(window.id, direction: direction, in: key, bounds: bounds, gap: config.gap,
                            minimums: minimumSizes) { apply(key) }
    }

    private func editFocusedLayout(_ edit: (inout BSPTree, WindowID, CGRect, Set<WindowID>) -> Void) {
        reconcile()
        guard let window = environment.focusedWindow(), let key = key(for: window, in: inventory),
              let bounds = bounds(for: key, in: inventory) else { return }
        if layoutState.edit(key, bounds: bounds, gap: config.gap, minimums: minimumSizes, {
            edit(&$0, window.id, bounds, $1)
        }) { apply(key) }
    }

    private func sendToDesktop(_ number: Int, follows: Bool) {
        let snapshot = inventoryNow()
        guard let window = environment.focusedWindow(), let key = key(for: window, in: snapshot),
              let desktops = snapshot.desktops[key.displayID] else { return }
        guard let target = Spaces.desktopSpace(number, in: desktops) else {
            lastDesktopMoveError = SpaceMover.MoveError.desktopUnavailable(number).localizedDescription
            environment.reportError()
            return
        }
        lastDesktopMoveError = nil
        guard environment.space(window.id) != target else {
            if leaveScratchpad(window.id) { reconcile() }
            return
        }
        guard !follows || snapshot.sharedDesktops != nil else {
            lastDesktopMoveError = Self.unknownNumbers
            environment.reportError()
            return
        }
        startMove { [environment] in
            try await environment.moveToSpace(window.id, target)
            self.leaveScratchpad(window.id)
            try Task.checkCancellation()
            let live = environment.inventory()
            guard live.topology.displays.contains(where: { $0.id == key.displayID }),
                  live.desktops[key.displayID]?.desktopSpaces.contains(target) == true else {
                throw DisplayMover.MoveError.destinationChanged
            }
            guard environment.space(window.id) == target else { throw SpaceMover.MoveError.timedOut }
            // Unless asked to follow, remain on the source Desktop; no focus or cursor change.
            if follows, await self.showDesktop(number) { window.focus() }
        }
    }

    private func sendToDisplay(_ step: DisplayTopology.Step) {
        let snapshot = inventoryNow()
        guard let window = environment.focusedWindow(), let source = key(for: window, in: snapshot),
              let destination = snapshot.topology.destination(from: source.displayID, step: step) else { return }
        leaveScratchpad(window.id)
        // A single eligible display is a true no-op, including layout/frame writes.
        reconcile()
        transfer(window, to: destination, in: snapshot)
    }

    // MARK: Scratchpad

    @discardableResult
    private func leaveScratchpad(_ id: WindowID) -> Bool {
        guard let index = scratchpad.firstIndex(of: id) else { return false }
        scratchpad.remove(at: index)
        return true
    }

    private func sendToScratchpad() {
        reconcile()
        guard let window = environment.focusedWindow(), window.isStandard, !scratchpad.contains(window.id),
              let key = key(for: window, in: inventory) else { return }
        guard scratchpadSpace != key.spaceID else {
            scratchpad.append(window.id)
            reconcile()
            return
        }
        guard let hidden = hidingPlace(on: key.displayID, in: inventory) else { return }
        let tiles = bounds(for: key, in: inventory).flatMap { arrangement(for: key, bounds: $0)?.frames } ?? [:]
        let next = Direction.allCases.lazy.compactMap { BSPTree.neighbor(of: window.id, direction: $0, in: tiles) }.first
            ?? tiles.keys.filter { $0 != window.id }.min()
        startMove { [environment] in
            try await environment.moveToSpace(window.id, hidden)
            self.scratchpad.append(window.id)
            next.flatMap { self.windows[$0] }?.focus()
        }
    }

    /// Hides the scratchpad when one of its windows has the focus. Otherwise shows it, or brings it forward.
    private func toggleScratchpad() {
        let snapshot = inventoryNow(), focused = environment.focusedWindow()
        if let focused, scratchpad.contains(focused.id), let key = key(for: focused, in: snapshot) {
            guard let hidden = hidingPlace(on: key.displayID, in: snapshot) else { return }
            scratchpadFocus = focused.id
            let previous = focusBeforeScratchpad.flatMap { windows[$0] }
            startMove { [environment] in
                self.scratchpadSpace = nil
                for id in self.scratchpad where environment.space(id) == key.spaceID { try await environment.moveToSpace(id, hidden) }
                if let previous, environment.space(previous.id) == key.spaceID { previous.focus() }
            }
        } else {
            let ids = scratchpad.filter { environment.space($0) != nil }
            guard !ids.isEmpty, let display = currentDisplay(in: snapshot), let space = display.activeSpace?.id else {
                environment.reportError()
                return
            }
            focusBeforeScratchpad = focused?.id
            startMove { try await self.showScratchpad(ids, on: space) }
        }
    }

    private func showScratchpad(_ ids: [WindowID], on space: SpaceID) async throws {
        scratchpadSpace = space
        for id in ids where environment.space(id) != space { try await environment.moveToSpace(id, space) }
        // An app lists a window only while its Desktop shows, and a moment after it got there.
        var shown: [TilingEnvironment.Window] = []
        for attempt in 0..<15 {
            if attempt > 0 { try await environment.wait() }
            await environment.reload?()
            shown = environment.windows().filter { ids.contains($0.id) }
            if shown.count == ids.count { break }
        }
        for window in shown {
            windows[window.id] = window
            requested[window.id] = nil
        }
        layOutScratchpad()
        // Each one has to come in front of the tiles, and the last one keeps the focus.
        let last = shown.first { $0.id == scratchpadFocus } ?? shown.last
        for window in shown where window.id != last?.id {
            window.focus()
            try await environment.wait()
        }
        last?.focus()
    }

    /// Side by side over the tiles. A window that people move or resize stays that way until the scratchpad changes.
    private func layOutScratchpad() {
        guard let space = scratchpadSpace, !environment.mousePressed(),
              let display = inventoryNow().topology.eligibleDisplays.first(where: { $0.activeSpace?.id == space }) else { return }
        let bounds = display.tilingBounds(padding: config.outerPadding + Self.scratchpadMargin)
        scratchpadTree.sync(with: scratchpad.filter { windows[$0] != nil }, focused: nil, bounds: bounds)
        var written: [WindowID: CGRect] = [:]
        for (id, frame) in scratchpadTree.layout(in: bounds, gap: config.gap, minimums: minimumSizes.filter { scratchpad.contains($0.key) })
        where requested[id] != frame {
            guard let window = windows[id], let current = window.frame else { continue }
            requested[id] = frame
            _ = write(window, frame, from: current, forceResize: current.size != frame.size, repairClamping: true)
            written[id] = frame
        }
        checkSizes(written)
    }

    /// Leaving the Desktop hides the scratchpad too, so it's never left behind.
    private func tuckAwayScratchpad() {
        let displays = inventory.topology.displays
        guard let space = scratchpadSpace, displays.allSatisfy({ $0.activeSpace != nil }),
              !displays.contains(where: { $0.activeSpace?.id == space }) else { return }
        scratchpadSpace = nil
        guard let owner = inventory.desktops.first(where: { $0.value.desktopSpaces.contains(space) })?.key,
              let hidden = hiddenDesktop(on: owner, in: inventory) else { return }
        let ids = scratchpad.filter { environment.space($0) == space }
        tuckAwayTask = Task { [weak self, environment] in
            for id in ids { try? await environment.moveToSpace(id, hidden) }
            self?.onStateChange?()
        }
    }

    private func hidingPlace(on display: DisplayID, in snapshot: Spaces.DisplayInventory) -> SpaceID? {
        if let hidden = hiddenDesktop(on: display, in: snapshot) { return hidden }
        lastDesktopMoveError = "The scratchpad hides windows on another Desktop, and this display has only one."
        environment.reportError()
        return nil
    }

    /// The last Desktop that no display shows.
    private func hiddenDesktop(on display: DisplayID, in snapshot: Spaces.DisplayInventory) -> SpaceID? {
        let shown = Set(snapshot.topology.displays.compactMap { $0.activeSpace?.id })
        return snapshot.desktops[display]?.desktopSpaces.last { !shown.contains($0) }
    }

    /// The display with the focused window, or else with the pointer.
    private func currentDisplay(in snapshot: Spaces.DisplayInventory) -> DisplayTopology.Display? {
        let displays = snapshot.topology.eligibleDisplays
        if let window = environment.focusedWindow(), let key = key(for: window, in: snapshot) {
            return displays.first { $0.id == key.displayID }
        }
        return environment.cursor().flatMap { point in displays.first { $0.frame.contains(point) } } ?? displays.first
    }

    private func transfer(_ window: TilingEnvironment.Window, to destination: DisplayTopology.Display,
                          in snapshot: Spaces.DisplayInventory, followFocus: Bool = true) {
        guard window.isStandard, let current = window.frame, let space = destination.activeSpace?.id,
              let source = snapshot.topology.owner(of: placement(of: window.id, at: current)) else { return }
        let target: CGRect
        if isFloating(window) {
            target = DisplayMover.floatingFrame(current, from: source.usableFrame, to: destination.usableFrame)
        } else {
            let destinationKey = LayoutKey(displayID: destination.id, spaceID: space)
            let bounds = destination.tilingBounds(padding: config.outerPadding)
            var tree = layoutState.trees[destinationKey] ?? BSPTree()
            var ids = environment.windows().filter { other in
                other.id != window.id && other.isStandard && !isFloating(other) && environment.space(other.id) == space
                    && other.frame.flatMap { snapshot.topology.owner(of: placement(of: other.id, at: $0))?.id }
                        == destination.id
            }.map(\.id)
            ids.append(window.id)
            tree.sync(with: ids, focused: layoutState.lastFocused[destinationKey], bounds: bounds)
            let order = (layoutState.joinOrder[destinationKey] ?? []).filter { $0 != window.id } + [window.id]
            let setAside = tree.windowsThatDontFit(in: bounds, gap: config.gap, minimums: minimumSizes, order: order)
            if setAside.contains(window.id) {
                // It floats at the center until there's room (MD-30).
                target = Self.centered(current.size, in: bounds)
            } else {
                for id in setAside { tree.remove(id) }
                guard let placement = tree.layout(in: bounds, gap: config.gap, minimums: minimumSizes)[window.id]
                else { return }
                target = placement
            }
        }
        let client = DisplayMover.Client(topology: { self.inventoryNow().topology },
            membership: { self.environment.space(window.id) }, frame: window.readCurrentFrame,
            serverFrame: { self.environment.serverFrame(window.id) },
            moveSpace: { try await self.environment.moveToSpace(window.id, $0) },
            writeFrame: { target in
                let previous = window.frame
                return self.write(window, target, from: previous, forceResize: previous?.size != target.size,
                                  repairClamping: true)
            }, wait: environment.wait)
        startMove {
            try await DisplayMover.move(to: destination, frame: target, client: client)
            try Task.checkCancellation()
            if followFocus && window.isStandard { window.focus() }
        }
    }

    private func startMove(_ operation: @escaping () async throws -> Void) {
        desktopSwitchTask?.cancel()
        lastDesktopMoveError = nil
        cancelAnimations()
        isSuspended = true
        moveTask = Task { [weak self] in
            guard let self else { return }
            defer { isSuspended = false; refresh() }
            do { try await operation() }
            catch is CancellationError { }
            catch { lastDesktopMoveError = error.localizedDescription; environment.reportError() }
        }
    }

    /// Internal event seam for injected coordinator tests; only native observer callbacks call this live.
    /// Called after release too: macOS reports a quick drag only once it ends.
    func trackDrag(of id: WindowID, isResize: Bool) {
        guard isEnabled, !isSuspended, environment.windows().first(where: { $0.id == id })?.isStandard == true else { return }
        guard !isTrackingDrag else { if isResize { dragResized = true }; return }
        cancelAnimations()
        isTrackingDrag = true
        dragResized = isResize
        dragSource = layoutState.trees.first(where: { $0.value.contains(id) })?.key
        dragStart = dragSource.flatMap { layoutState.trees[$0] }
        // The window follows the pointer, so its frame now and the pointer tell where it is later.
        let grab = environment.mousePressed()
            ? environment.serverFrame(id).flatMap { frame in environment.cursor().map { (frame: frame, pointer: $0) } }
            : nil
        dragTask = Task { [weak self] in
            guard let self else { return }
            while environment.mousePressed() {
                environment.showDropTargets(dropTargets(for: id, grab: grab))
                if dragResized { makeRoom(for: id) }
                try? await environment.wait()
            }
            environment.showDropTargets(nil)
            // The drop needs where the drag left the window.
            await environment.reload?()
            isTrackingDrag = false
            guard let window = environment.windows().first(where: { $0.id == id }) else { return }
            drop(window, source: dragSource, resized: dragResized)
        }
    }

    /// Gives the other tiles the space that the window being resized leaves them (MD-39).
    private func makeRoom(for id: WindowID) {
        guard isEnabled, let source = dragSource, let bounds = bounds(for: source, in: inventory),
              let frame = environment.serverFrame(id), resize(id, to: frame, in: source, bounds: bounds),
              let tiles = arrangement(for: source, bounds: bounds)?.frames else { return }
        for (other, tile) in tiles where other != id && requested[other] != tile {
            guard let window = windows[other] else { continue }
            _ = write(window, tile, from: requested[other] ?? window.frame, forceResize: false, repairClamping: false)
            requested[other] = tile
        }
    }

    /// Returns whether a tile changed. An app that sizes in steps can be a little off its tile without a drag.
    private func resize(_ id: WindowID, to frame: CGRect, in key: LayoutKey, bounds: CGRect) -> Bool {
        layoutState.edit(key, bounds: bounds, gap: config.gap, minimums: minimumSizes) { tree, hidden in
            tree = dragStart ?? tree
            tree.resize(id, to: frame, tolerance: Self.sizeStep, in: bounds, gap: config.gap, minimums: minimumSizes, hidden: hidden)
        }
    }

    /// Where the dragged tiled window can go, and where it goes if released now, as `drop` decides (MD-32).
    private func dropTargets(for id: WindowID, grab: (frame: CGRect, pointer: CGPoint)?) -> DropTargets? {
        guard isEnabled, !dragResized, let source = dragSource, let bounds = bounds(for: source, in: inventory),
              let tiles = arrangement(for: source, bounds: bounds)?.frames, tiles[id] != nil else { return nil }
        let padding = config.outerPadding
        let displays = inventory.topology.eligibleDisplays.filter { $0.id != source.displayID }
        let places = tiles.filter { $0.key != id }.sorted { $0.key < $1.key }.map(\.value)
            + displays.map { $0.tilingBounds(padding: padding) }
        let pointer = environment.cursor()
        var landing: CGRect?
        if let grab, let pointer,
           let owner = inventory.topology.owner(of: grab.frame.offsetBy(dx: pointer.x - grab.pointer.x,
                                                                        dy: pointer.y - grab.pointer.y)),
           owner.id != source.displayID {
            // Across displays, the window's center picks the display.
            landing = owner.isEligible ? owner.tilingBounds(padding: padding) : nil
        } else if let pointer, let target = BSPTree.window(at: pointer, excluding: id, in: tiles) {
            landing = tiles[target]
        }
        return DropTargets(window: id, places: places, landing: landing)
    }

    /// Internal event seam for injected coordinator tests; only native observer callbacks call this live.
    func drop(_ window: TilingEnvironment.Window, source: LayoutKey?, resized: Bool) {
        guard isEnabled, isTrusted, !isSuspended, !isRecoveringDock, !environment.mousePressed(), window.isStandard else { return }
        let snapshot = inventoryNow()
        if let source, source.displayID != window.frame.flatMap({ snapshot.topology.owner(of: $0)?.id }),
           layoutState.trees[source]?.contains(window.id) == true, !isFloating(window),
           let frame = window.frame, let destination = snapshot.topology.owner(of: frame), destination.isEligible {
            // Cross-display drop inserts rather than swapping. OS may already have moved Space membership.
            transfer(window, to: destination, in: snapshot, followFocus: false)
            return
        }
        if !resized, let source, key(for: window, in: snapshot) == source,
           let cursor = environment.cursor(), let bounds = bounds(for: source, in: snapshot),
           let frames = arrangement(for: source, bounds: bounds)?.frames, frames[window.id] != nil,
           let target = BSPTree.window(at: cursor, excluding: window.id, in: frames) {
            layoutState.swap(window.id, with: target, in: source)
        }
        if resized, let source, key(for: window, in: snapshot) == source, let frame = window.frame,
           let bounds = bounds(for: source, in: snapshot) {
            _ = resize(window.id, to: frame, in: source, bounds: bounds)
        }
        dragStart = nil
        reconcile()
    }
}
