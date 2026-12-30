import CoreGraphics
import Foundation
import Testing
@testable import Momentum

@MainActor
struct ConfigTests {
    @Test func missingBindingsGetDefaultsAndNullStaysUnbound() throws {
        let json = #"{ "bindings": { "focus-left": "ctrl+a", "retile": null } }"#
        let config = try JSONDecoder().decode(Config.self, from: Data(json.utf8))
        #expect(config.bindings[.focus(.left)] == KeyCombo(key: "a", modifiers: [.ctrl]))
        #expect(config.bindings[.retile] == .some(nil))
        #expect(config.bindings[.switchToDesktop(2)] == KeyCombo(key: "2", modifiers: [.alt]))
    }

    @Test func displayActionsAreDiscoverableAndUnbound() throws {
        let oldActions = Direction.allCases.map(Action.focus) + Direction.allCases.map(Action.move)
            + (1...9).map(Action.sendToDesktop) + (1...9).map(Action.switchToDesktop)
            + [.toggleFloat, .retile, .toggleKeepAwake]
        // Later actions come after the display actions.
        #expect(Array(Action.allCases.prefix(oldActions.count)) == oldActions)
        #expect(Array(Action.allCases.dropFirst(oldActions.count).prefix(2)) == [.sendToPreviousDisplay, .sendToNextDisplay])
        #expect(Action(rawValue: "send-to-previous-display") == .sendToPreviousDisplay)
        #expect(Action(rawValue: "send-to-next-display") == .sendToNextDisplay)
        #expect(Action.sendToPreviousDisplay.title == "Send window to previous display")
        #expect(Action.sendToNextDisplay.title == "Send window to next display")
        let oldConfig = try JSONDecoder().decode(Config.self, from: Data(#"{"gap":12,"bindings":{"focus-left":"ctrl+a"}}"#.utf8))
        #expect(oldConfig.bindings[.sendToPreviousDisplay] == nil)
        #expect(oldConfig.bindings[.sendToNextDisplay] == nil)
        #expect(oldConfig.bindings[.focus(.left)] == KeyCombo(string: "ctrl+a"))
        for action in oldActions where action != .focus(.left) {
            #expect(oldConfig.bindings[action] == Config.defaultBindings[action])
        }
    }

    @Test func displayBindingsRoundTripWithExplicitNullAndMissingDefaults() throws {
        let json = #"{"bindings":{"send-to-previous-display":"ctrl+alt+p","send-to-next-display":null}}"#
        let config = try JSONDecoder().decode(Config.self, from: Data(json.utf8))
        #expect(config.bindings[.sendToPreviousDisplay] == KeyCombo(string: "ctrl+alt+p"))
        #expect(config.bindings[.sendToNextDisplay] == .some(nil))
        let data = try JSONEncoder().encode(config)
        #expect(try JSONDecoder().decode(Config.self, from: data) == config)
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let bindings = try #require(object["bindings"] as? [String: Any])
        #expect(bindings["send-to-next-display"] is NSNull)
        #expect(bindings["send-to-previous-display"] as? String == "ctrl+alt+p")
        let missing = try JSONDecoder().decode(Config.self, from: Data("{}".utf8))
        #expect(missing.bindings[.sendToPreviousDisplay] == nil)
        #expect(missing.bindings[.sendToNextDisplay] == nil)
    }

    @Test func displayBindingDuplicatesRetainExistingRegistrationPriority() throws {
        let json = #"{"bindings":{"focus-left":"ctrl+a","send-to-next-display":"ctrl+a"}}"#
        let config = try JSONDecoder().decode(Config.self, from: Data(json.utf8))
        // HotKeyManager consumes this order: existing actions keep their earlier registration priority.
        let matching = Action.allCases.filter { config.bindings[$0] == KeyCombo(string: "ctrl+a") }
        #expect(matching == [.focus(.left), .sendToNextDisplay])
    }

    @Test func animationDefaultsToEnabledForExistingConfigs() throws {
        let config = try JSONDecoder().decode(Config.self, from: Data(#"{ "gap": 12 }"#.utf8))
        #expect(config.animationsEnabled)
    }

    @Test func animationsCanBeDisabledAndRoundTrip() throws {
        let config = try JSONDecoder().decode(Config.self, from: Data(#"{ "animationsEnabled": false }"#.utf8))
        #expect(!config.animationsEnabled)
        let data = try JSONEncoder().encode(config)
        #expect(try JSONDecoder().decode(Config.self, from: data) == config)
    }

    @Test func invalidAnimationSettingIsRejected() throws {
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(Config.self, from: Data(#"{ "animationsEnabled": "yes" }"#.utf8))
        }
    }

    @Test func reduceMotionOverrideDefaultsOffForExistingConfigs() throws {
        let config = try JSONDecoder().decode(Config.self, from: Data(#"{ "gap": 12 }"#.utf8))
        #expect(!config.ignoreReduceMotion)
    }

    @Test func reduceMotionOverrideRoundTrips() throws {
        let config = try JSONDecoder().decode(Config.self, from: Data(#"{ "ignoreReduceMotion": true }"#.utf8))
        #expect(config.ignoreReduceMotion)
        #expect(try JSONDecoder().decode(Config.self, from: JSONEncoder().encode(config)) == config)
    }

    @Test func invalidReduceMotionOverrideIsRejected() throws {
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(Config.self, from: Data(#"{ "ignoreReduceMotion": "yes" }"#.utf8))
        }
    }

    @Test func animationPolicyHonorsToggleAndOptionalReduceMotionOverride() {
        for enabled in [false, true] {
            for override in [false, true] {
                for reduceMotion in [false, true] {
                    var config = Config()
                    config.animationsEnabled = enabled
                    config.ignoreReduceMotion = override
                    let expected = enabled && (override || !reduceMotion)
                    #expect(config.shouldAnimate(reduceMotion: reduceMotion) == expected)
                }
            }
        }
    }

    @Test func roundTripsThroughJSON() throws {
        var config = Config()
        config.bindings[.retile] = .some(nil)
        let data = try JSONEncoder().encode(config)
        #expect(try JSONDecoder().decode(Config.self, from: data) == config)
    }

    @Test func outOfRangeSpacingIsRejected() throws {
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(Config.self, from: Data(#"{ "gap": -1 }"#.utf8)) }
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(Config.self, from: Data(#"{ "outerPadding": 101 }"#.utf8)) }
        let config = try JSONDecoder().decode(Config.self, from: Data(#"{ "gap": 0, "outerPadding": 100 }"#.utf8))
        #expect(config.gap == 0 && config.outerPadding == 100)
    }
}

@MainActor
struct HotKeyManagerTests {
    @Test func comboBoundTwiceFailsForTheLaterAction() {
        let manager = HotKeyManager()
        defer { manager.shutdown() }
        let combo = KeyCombo(key: "f12", modifiers: [.ctrl, .alt, .shift, .cmd])
        // `toggleFloat` comes before `retile` in `Action.allCases`.
        #expect(manager.register([.retile: combo, .toggleFloat: combo, .toggleKeepAwake: combo]) == [.retile, .toggleKeepAwake])
    }
}

@MainActor
struct SpaceMoverTests {
    /// Same shape as `AppleSymbolicHotKeys` in com.apple.symbolichotkeys.plist: Desktop 1 is ⌥1, Desktop 3 is off.
    let symbolicHotKeys: [String: Any] = {
        let xml = """
            <plist version="1.0"><dict>
            <key>118</key><dict><key>enabled</key><true/><key>value</key><dict>
                <key>parameters</key><array><integer>49</integer><integer>18</integer><integer>524288</integer></array>
                <key>type</key><string>standard</string></dict></dict>
            <key>120</key><dict><key>enabled</key><false/><key>value</key><dict>
                <key>parameters</key><array><integer>65535</integer><integer>20</integer><integer>262144</integer></array>
                <key>type</key><string>standard</string></dict></dict>
            </dict></plist>
            """
        return try! PropertyListSerialization.propertyList(from: Data(xml.utf8), format: nil) as! [String: Any]
    }()

    @Test func usesTheUsersDesktopShortcuts() {
        let desktop1 = SpaceMover.desktopShortcut(1, symbolicHotKeys: symbolicHotKeys)
        #expect(desktop1?.keyCode == 18 && desktop1?.flags == .maskAlternate)
        #expect(SpaceMover.desktopShortcut(3, symbolicHotKeys: symbolicHotKeys) == nil)
    }

    @Test func fallsBackToControlNumberWhenNeverCustomized() {
        let desktop2 = SpaceMover.desktopShortcut(2, symbolicHotKeys: symbolicHotKeys)
        #expect(desktop2?.keyCode == 19 && desktop2?.flags == .maskControl)
        #expect(SpaceMover.desktopShortcut(10, symbolicHotKeys: nil) == nil)
    }

    @Test func switchToTheShowingOrAMissingDesktopIsntRetried() async {
        for target: SpaceID? in [1, nil] {
            var sent = 0
            var waits = 0
            let result = await SpaceMover.switchTo(target, send: { sent += 1 },
                                                  currentSpaces: { [1] }, wait: { waits += 1 })
            #expect(sent == 1 && waits == 0)
            #expect(result == (target == nil ? .unchecked : .completed))
        }
    }

    @Test func successfulSwitchIsntRetried() async {
        var spaces: Set<SpaceID> = [1]
        var sent = 0
        let result = await SpaceMover.switchTo(2, send: { sent += 1; spaces = [2] },
                                              currentSpaces: { spaces }, wait: {})
        #expect(result == .completed)
        #expect(sent == 1)
    }

    @Test func ignoredSwitchRetriesWithoutRestartingTheDock() async {
        var sent = 0
        var waits = 0
        let result = await SpaceMover.switchTo(2, send: { sent += 1 },
                                              currentSpaces: { [1] }, wait: { waits += 1 })
        // Restarting the Dock after a timeout is TilingManager's last resort, not SpaceMover's.
        #expect(result == .timedOut)
        #expect(sent == 3 && waits == 60)
    }

    @Test func retryStopsOnceASpaceChanges() async {
        for successfulAttempt in [2, 3] {
            var spaces: Set<SpaceID> = [1]
            var sent = 0
            let result = await SpaceMover.switchTo(2, send: {
                sent += 1
                if sent == successfulAttempt { spaces = [2] }
            }, currentSpaces: { spaces }, wait: {})
            #expect(result == .completed)
            #expect(sent == successfulAttempt)
        }
    }

    @Test func switchOnAnotherDisplayAlsoStopsRetries() async {
        var spaces: Set<SpaceID> = [1, 10]
        var sent = 0
        let result = await SpaceMover.switchTo(2, send: { sent += 1 },
                                              currentSpaces: { spaces }, wait: { spaces = [1, 11] })
        #expect(result == .completed)
        #expect(sent == 1)
    }

    @Test func cancelledSwitchDoesntSendAnything() async {
        var sent = 0
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await SpaceMover.switchTo(2, send: { sent += 1 }, currentSpaces: { [1] }, wait: {})
        }
        #expect(await task.value == .cancelled)
        #expect(sent == 0)
    }

    @Test func cancellationDuringPollingStopsRetries() async {
        var sent = 0
        var waits = 0
        let task = Task {
            await SpaceMover.switchTo(2, send: { sent += 1 }, currentSpaces: { [1] }, wait: {
                waits += 1
                withUnsafeCurrentTask { $0?.cancel() }
            })
        }
        #expect(await task.value == .cancelled)
        #expect(sent == 1 && waits == 1)
    }

    @Test func unavailableShortcutReportsFailureWithoutPostingEvents() async {
        #expect(await SpaceMover.switchTo(desktop: 10, pressed: nil) == .shortcutUnavailable)
    }

    @Test func recognizesAHotkeyThatIsTheMacOSShortcut() {
        let desktop1 = SpaceMover.desktopShortcut(1, symbolicHotKeys: symbolicHotKeys)! // ⌥1
        #expect(SpaceMover.isShortcut(KeyCombo(key: "1", modifiers: [.alt]), desktop1))
        #expect(!SpaceMover.isShortcut(KeyCombo(key: "1", modifiers: [.cmd]), desktop1))
        #expect(!SpaceMover.isShortcut(KeyCombo(key: "1", modifiers: [.alt, .shift]), desktop1))
        #expect(!SpaceMover.isShortcut(KeyCombo(key: "2", modifiers: [.alt]), desktop1))
        // Extra flags macOS stores (here the function-key bit) don't count as modifiers.
        let withFn: SpaceMover.Shortcut = (keyCode: desktop1.keyCode, flags: [.maskAlternate, .maskSecondaryFn])
        #expect(SpaceMover.isShortcut(KeyCombo(key: "1", modifiers: [.alt]), withFn))
    }

    @Test func pressThatAlreadyReachedMacOSIsOnlySentOnRetries() async {
        var spaces: Set<SpaceID> = [1]
        var sent = 0
        // macOS switches on the real key press, so nothing is posted.
        let switched = await SpaceMover.switchTo(2, alreadySent: true, send: { sent += 1 },
                                                currentSpaces: { spaces }, wait: { spaces = [2] })
        #expect(switched == .completed && sent == 0)
        // macOS ignored the press: the retries still post the shortcut.
        sent = 0
        let ignored = await SpaceMover.switchTo(2, alreadySent: true, send: { sent += 1 },
                                               currentSpaces: { [1] }, wait: {})
        #expect(ignored == .timedOut && sent == 2)
    }

    @Test func recoveryIsUnavailableWithoutAFailedSwitch() async {
        let store = AppEnvironment.makeConfigStore(testing: true)
        defer { store.shutdown() }
        let manager = TilingManager(configStore: store)
        await manager.recoverDesktopSwitching()
        #expect(!manager.canRecoverDesktopSwitching)
        #expect(!manager.isRecoveringDock)
        #expect(manager.lastDesktopSwitchError == nil)
    }
}

@MainActor
struct BSPTreeTests {
    let bounds = CGRect(x: 0, y: 0, width: 1000, height: 600)

    /// Builds a tree: 1 on the left half, 2 top-right, 3 bottom-right.
    func threeWindowTree() -> BSPTree {
        var tree = BSPTree()
        tree.insert(1, at: nil, bounds: bounds)
        tree.insert(2, at: 1, bounds: bounds)
        tree.insert(3, at: 2, bounds: bounds)
        return tree
    }

    @Test func singleWindowFillsBounds() {
        var tree = BSPTree()
        tree.insert(1, at: nil, bounds: bounds)
        #expect(tree.layout(in: bounds, gap: 10) == [1: bounds])
    }

    @Test func secondWindowSplitsLongerSideWithGap() {
        var tree = BSPTree()
        tree.insert(1, at: nil, bounds: bounds)
        tree.insert(2, at: 1, bounds: bounds)
        let frames = tree.layout(in: bounds, gap: 10)
        #expect(frames[1] == CGRect(x: 0, y: 0, width: 495, height: 600))
        #expect(frames[2] == CGRect(x: 505, y: 0, width: 495, height: 600))
    }

    @Test func dwindleSplitsFocusedLeafVertically() {
        let frames = threeWindowTree().layout(in: bounds, gap: 0)
        #expect(frames[1] == CGRect(x: 0, y: 0, width: 500, height: 600))
        #expect(frames[2] == CGRect(x: 500, y: 0, width: 500, height: 300))
        #expect(frames[3] == CGRect(x: 500, y: 300, width: 500, height: 300))
    }

    @Test func insertWithoutFocusSplitsLastLeaf() {
        var tree = BSPTree()
        tree.insert(1, at: nil, bounds: bounds)
        tree.insert(2, at: nil, bounds: bounds)
        tree.insert(3, at: 99, bounds: bounds)
        #expect(tree == threeWindowTree())
    }

    @Test func duplicateInsertIsIgnored() {
        var tree = threeWindowTree()
        tree.insert(2, at: 1, bounds: bounds)
        #expect(tree == threeWindowTree())
    }

    @Test func removeCollapsesParent() {
        var tree = threeWindowTree()
        tree.remove(2)
        let frames = tree.layout(in: bounds, gap: 0)
        #expect(tree.windows == [1, 3])
        #expect(frames[3] == CGRect(x: 500, y: 0, width: 500, height: 600))

        tree.remove(1)
        tree.remove(3)
        #expect(tree.isEmpty)
    }

    @Test func directionalNeighbors() {
        let frames = threeWindowTree().layout(in: bounds, gap: 0)
        #expect(BSPTree.neighbor(of: 2, direction: .down, in: frames) == 3)
        #expect(BSPTree.neighbor(of: 3, direction: .up, in: frames) == 2)
        #expect(BSPTree.neighbor(of: 3, direction: .left, in: frames) == 1)
        #expect(BSPTree.neighbor(of: 2, direction: .left, in: frames) == 1)
        #expect(BSPTree.neighbor(of: 1, direction: .left, in: frames) == nil)
        #expect(BSPTree.neighbor(of: 1, direction: .up, in: frames) == nil)
    }

    @Test func swapExchangesPositions() {
        var tree = threeWindowTree()
        tree.swap(1, 3)
        let frames = tree.layout(in: bounds, gap: 0)
        #expect(frames[3] == CGRect(x: 0, y: 0, width: 500, height: 600))
        #expect(frames[1] == CGRect(x: 500, y: 300, width: 500, height: 300))
    }

    @Test func oddSizesKeepTheGapExact() {
        let odd = CGRect(x: 0, y: 0, width: 1001, height: 600)
        var tree = BSPTree()
        tree.insert(1, at: nil, bounds: odd)
        tree.insert(2, at: 1, bounds: odd)
        let frames = tree.layout(in: odd, gap: 8)
        #expect(frames[1] == CGRect(x: 0, y: 0, width: 496, height: 600))
        #expect(frames[2] == CGRect(x: 504, y: 0, width: 497, height: 600))
    }

    @Test func syncRemovesClosedWindowsAndSplitsFocusedForNewOnes() {
        var tree = threeWindowTree()
        tree.sync(with: [1, 3, 4], focused: 3, bounds: bounds)
        let frames = tree.layout(in: bounds, gap: 0)
        #expect(tree.windows == [1, 3, 4])
        #expect(frames[3] == CGRect(x: 500, y: 0, width: 500, height: 300))
        #expect(frames[4] == CGRect(x: 500, y: 300, width: 500, height: 300))

        let unchanged = tree
        tree.sync(with: [4, 1, 3], focused: 1, bounds: bounds)
        #expect(tree == unchanged)
    }

    @Test func windowAtPointIgnoresTheDraggedWindowAndGaps() {
        let frames = threeWindowTree().layout(in: bounds, gap: 10)
        let bottomRight = CGPoint(x: 750, y: 450)
        #expect(BSPTree.window(at: bottomRight, excluding: 1, in: frames) == 3)
        #expect(BSPTree.window(at: bottomRight, excluding: 3, in: frames) == nil)
        #expect(BSPTree.window(at: CGPoint(x: 500, y: 100), excluding: 2, in: frames) == nil)
    }
}
