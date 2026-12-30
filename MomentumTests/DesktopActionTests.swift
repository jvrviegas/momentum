import CoreGraphics
import Foundation
import Testing
@testable import Momentum

@MainActor
struct DesktopActionTests {
    private func snapshot(_ spaces: [(id: Int, type: Int)], showing: Int) throws -> Spaces.DisplaySnapshot {
        try #require(Spaces.displaySnapshot(for: "main", in: [["Display Identifier": "main", "Current Space": ["id64": showing],
            "Spaces": spaces.map { ["id64": $0.id, "type": $0.type] }]]))
    }

    @Test func theNearestDesktopSkipsEmptyOnesAndWrapsAround() throws {
        let desktops = try snapshot((1...8).map { ($0 * 10, 0) }, showing: 30)
        let occupied: Set<SpaceID> = [10, 20, 30, 50, 70, 80]
        #expect(Spaces.neighbor(.next, in: desktops, occupied: occupied) == 5)
        #expect(Spaces.neighbor(.previous, in: desktops, occupied: occupied) == 2)
        #expect(Spaces.neighbor(.next, in: desktops, occupied: [10, 20, 30]) == 1)
        #expect(Spaces.neighbor(.previous, in: desktops, occupied: [30, 50, 80]) == 8)
        // From an empty Desktop too.
        #expect(Spaces.neighbor(.next, in: desktops, occupied: [40]) == 4)
        #expect(Spaces.neighbor(.previous, in: desktops, occupied: [40]) == 4)
        #expect(Spaces.neighbor(.next, in: desktops, occupied: [30]) == nil)
        #expect(Spaces.neighbor(.next, in: desktops, occupied: []) == nil)
    }

    @Test func aFullscreenSpaceCountsFromItsPlaceBetweenDesktops() throws {
        let desktops = try snapshot([(10, 0), (20, 0), (90, 4), (30, 0), (40, 0)], showing: 90)
        #expect(desktops.position == 2)
        #expect(Spaces.neighbor(.next, in: desktops, occupied: [10, 20, 30, 40]) == 3)
        #expect(Spaces.neighbor(.previous, in: desktops, occupied: [10, 20, 30, 40]) == 2)
    }

    @Test func desktopsWithoutAShortcutAreSkippedAndAnUnknownPlaceGoesNowhere() throws {
        let desktops = try snapshot((1...11).map { ($0 * 10, 0) }, showing: 90)
        #expect(Spaces.neighbor(.next, in: desktops, occupied: [20, 90, 100, 110]) == 2)
        let unknown = try snapshot([(10, 0), (20, 0)], showing: 99)
        #expect(Spaces.neighbor(.next, in: unknown, occupied: [10, 20]) == nil)
    }

    @Test func nextAndPreviousDesktopSwitchWhereWindowsAre() async {
        let f = TilingFixture(); defer { f.cleanup() }
        f.oneDisplay(desktops: [10, 11, 12, 13], showing: 11)
        f.occupied = [10, 13]
        let manager = f.manager()
        manager.perform(.nextDesktop); await manager.desktopSwitchTask?.value
        manager.perform(.previousDesktop); await manager.desktopSwitchTask?.value
        #expect(f.switchNumbers == [4, 1])
        // The shortcut that asked is never macOS's own.
        #expect(f.switchPresses == [nil, nil])
        f.occupied = [11]
        manager.perform(.nextDesktop); await manager.desktopSwitchTask?.value
        #expect(f.switches == 2 && manager.lastDesktopSwitchError == nil)
        // Like the numbered switch, these work while tiling is paused.
        f.occupied = [12]
        manager.isEnabled = false
        manager.perform(.nextDesktop); await manager.desktopSwitchTask?.value
        #expect(f.switchNumbers.last == 3)
    }

    @Test func aNewerSwitchReplacesOneStillReadingWindows() async {
        let f = TilingFixture(); defer { f.cleanup() }
        f.oneDisplay(desktops: [10, 11, 12, 13], showing: 11)
        f.occupied = [13]
        let manager = f.manager()
        manager.perform(.nextDesktop)
        let replaced = manager.desktopSwitchTask
        manager.perform(.switchToDesktop(3))
        await replaced?.value; await manager.desktopSwitchTask?.value
        #expect(f.switchNumbers == [3])
    }

    @Test func sendingAndFollowingShowsTheDesktopThenFocusesTheWindow() async {
        let f = TilingFixture(); defer { f.cleanup() }
        f.oneDisplay(desktops: [10, 11, 12], showing: 10)
        let window = FakeTilingWindow(1, CGRect(x: 10, y: 30, width: 200, height: 100), space: 10)
        f.windows = [window]; f.focusedID = 1
        let manager = f.manager()
        manager.perform(.sendAndFollowToDesktop(3)); await manager.moveTask?.value
        #expect(f.moves.map(\.1) == [12] && f.switchNumbers == [3] && window.focused == 1)
        window.space = 10
        manager.perform(.sendAndFollowToDesktop(4))
        #expect(manager.lastDesktopMoveError != nil && f.switches == 1)
    }

    @Test func aFailedMoveOrSwitchDoesntFollow() async {
        let f = TilingFixture(); defer { f.cleanup() }
        f.oneDisplay(desktops: [10, 11, 12], showing: 10)
        let window = FakeTilingWindow(1, CGRect(x: 10, y: 30, width: 200, height: 100), space: 10)
        f.windows = [window]; f.focusedID = 1
        f.moveFailure = SpaceMover.MoveError.timedOut
        let manager = f.manager()
        manager.perform(.sendAndFollowToDesktop(3)); await manager.moveTask?.value
        #expect(f.switches == 0 && window.focused == 0 && manager.lastDesktopMoveError != nil)
        f.moveFailure = nil
        f.switchResults = [.shortcutUnavailable]
        manager.perform(.sendAndFollowToDesktop(3)); await manager.moveTask?.value
        #expect(f.switches == 1 && window.focused == 0 && manager.lastDesktopSwitchError != nil)
    }

    @Test func displaysWithTheirOwnDesktopsNeitherGuessNorMoveAnything() async {
        let f = TilingFixture(); defer { f.cleanup() }
        f.windows = [FakeTilingWindow(1, CGRect(x: 10, y: 30, width: 200, height: 100), space: 10)]; f.focusedID = 1
        f.occupied = [11, 21]
        let manager = f.manager()
        #expect(await manager.performForApp(.nextDesktop)?.contains("each display has its own") == true)
        #expect(await manager.performForApp(.sendAndFollowToDesktop(2))?.contains("each display has its own") == true)
        #expect(f.switches == 0 && f.moves.isEmpty && f.errors == 1)
        // Sending without following needs no number from macOS.
        #expect(await manager.performForApp(.sendToDesktop(2)) == nil)
        #expect(f.moves.map(\.1) == [11])
    }

    @Test func theOutlineFollowsFocusAndOnlyShowsOnAVisibleDesktop() async {
        let f = TilingFixture(); defer { f.cleanup() }
        f.oneDisplay(desktops: [10, 11], showing: 10)
        f.windows = [FakeTilingWindow(1, CGRect(x: 10, y: 30, width: 200, height: 100), space: 10),
                     FakeTilingWindow(2, CGRect(x: 300, y: 30, width: 200, height: 100), space: 10)]
        f.focusedID = 1
        let manager = f.manager(), style = OutlineStyle(color: 0x7aa2f7, width: 2)
        manager.retile()
        #expect(f.outlines.isEmpty) // Nobody asked for one.
        manager.outline = style
        #expect(f.outlines.last == .init(window: 1, space: 10, style: style))
        f.focusedID = 2; manager.retile()
        #expect(f.outlines.last == .init(window: 2, space: 10, style: style))
        manager.perform(.toggleFloat)
        #expect(f.outlines.last == .init(window: 2, space: 10, style: style))
        f.focusedID = nil; manager.retile()
        #expect(f.outlines.last == .some(nil))
        f.focusedID = 1; manager.retile()
        f.display(1, space: 90, kind: .fullscreen); f.windows[0].space = 90; manager.retile()
        #expect(f.outlines.last == .some(nil))
        f.display(1, space: 10); f.windows[0].space = 10; manager.retile()
        #expect(f.outlines.last == .init(window: 1, space: 10, style: style))
        manager.isEnabled = false
        #expect(f.outlines.last == .some(nil))
        manager.isEnabled = true
        #expect(f.outlines.last == .init(window: 1, space: 10, style: style))
        manager.outline = nil
        #expect(f.outlines.last == .some(nil))
        let shown = f.outlines.count
        manager.retile()
        #expect(f.outlines.count == shown)
    }

    @Test func newDesktopActionsAreUnboundAndSavedByName() throws {
        #expect(Action(rawValue: "next-desktop") == .nextDesktop && Action(rawValue: "previous-desktop") == .previousDesktop)
        #expect(Action(rawValue: "send-and-follow-to-desktop-9") == .sendAndFollowToDesktop(9))
        #expect(Config().bindings.keys.allSatisfy { ![.nextDesktop, .previousDesktop, .sendAndFollowToDesktop(1)].contains($0) })
        let config = try JSONDecoder().decode(Config.self, from: Data(#"{"bindings":{"next-desktop":"ctrl+tab"}}"#.utf8))
        #expect(config.bindings[.nextDesktop] == KeyCombo(string: "ctrl+tab"))
    }
}
