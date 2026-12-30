import CoreGraphics
import Testing
@testable import Momentum

@MainActor
struct ScratchpadTests {
    /// One display with Desktops 10 to 13, showing 10, and two tiles.
    private func fixture() -> (TilingFixture, TilingManager, FakeTilingWindow, FakeTilingWindow) {
        let f = TilingFixture()
        f.oneDisplay(desktops: [10, 11, 12, 13], showing: 10)
        let first = FakeTilingWindow(1, CGRect(x: 10, y: 30, width: 200, height: 100), space: 10)
        let second = FakeTilingWindow(2, CGRect(x: 10, y: 30, width: 200, height: 100), space: 10)
        f.windows = [first, second]; f.focusedID = 2
        follow(f)
        let manager = f.manager(); manager.retile()
        return (f, manager, first, second)
    }

    /// As macOS does it, focusing a window makes it the focused one.
    private func follow(_ f: TilingFixture) {
        for window in f.windows { window.onFocus = { [unowned f, id = window.id] in f.focusedID = id } }
    }

    private func act(_ manager: TilingManager, _ action: Action, _ f: TilingFixture) async {
        manager.perform(action); await manager.moveTask?.value
        await manager.sizeCheckTask?.value
    }

    private let area = CGRect(x: 48, y: 68, width: 904, height: 684)
    private let key = LayoutKey(displayID: 1, spaceID: 10)

    @Test func aWindowGoesAwayAndComesBackLargeOverTheTiles() async {
        let (f, manager, first, second) = fixture(); defer { f.cleanup() }
        await act(manager, .sendToScratchpad, f)
        #expect(second.space == 13 && manager.scratchpad == [2] && f.focusedID == 1)
        #expect(manager.layoutState.trees[key]?.windows == [1] && first.frame == CGRect(x: 8, y: 28, width: 984, height: 764))
        f.focusedID = 1
        await act(manager, .toggleScratchpad, f)
        #expect(second.space == 10 && second.frame == area && second.focused == 1)
        #expect(first.frame == CGRect(x: 8, y: 28, width: 984, height: 764) && manager.layoutState.trees[key]?.windows == [1])
        await act(manager, .toggleScratchpad, f)
        #expect(second.space == 13 && first.focused == 2 && f.focusedID == 1)
        #expect(f.errors == 0 && f.switches == 0)
    }

    @Test func anOpenScratchpadThatLostTheFocusComesForwardInsteadOfHiding() async {
        let (f, manager, _, second) = fixture(); defer { f.cleanup() }
        await act(manager, .sendToScratchpad, f)
        f.focusedID = 1; await act(manager, .toggleScratchpad, f)
        f.focusedID = 1; manager.retile()
        await act(manager, .toggleScratchpad, f)
        #expect(second.space == 10 && second.focused == 2)
        await act(manager, .toggleScratchpad, f)
        #expect(second.space == 13)
    }

    @Test func severalWindowsShareTheSpaceAndTheLastOneKeepsTheFocus() async {
        let (f, manager, first, second) = fixture(); defer { f.cleanup() }
        let third = FakeTilingWindow(3, CGRect(x: 10, y: 30, width: 200, height: 100), space: 10)
        f.windows.append(third); follow(f); manager.retile()
        await act(manager, .sendToScratchpad, f)
        f.focusedID = 1; await act(manager, .toggleScratchpad, f)
        // Sent while it shows, a window joins it right away.
        f.focusedID = 3; await act(manager, .sendToScratchpad, f)
        #expect(third.space == 10 && manager.scratchpad == [2, 3])
        #expect(second.frame == CGRect(x: 48, y: 68, width: 448, height: 684) && third.frame == CGRect(x: 504, y: 68, width: 448, height: 684))
        #expect(manager.layoutState.trees[key]?.windows == [1])
        await act(manager, .focus(.left), f)
        #expect(f.focusedID == 2)
        await act(manager, .toggleScratchpad, f)
        #expect(second.space == 13 && third.space == 13)
        f.focusedID = 1; await act(manager, .toggleScratchpad, f)
        #expect(f.focusedID == 2 && first.space == 10)
        // Closing one gives the other the space.
        f.windows.removeAll { $0.id == 2 }; f.focusedID = 3; manager.retile()
        #expect(manager.scratchpad == [3] && third.frame == area)
    }

    @Test func leavingTheDesktopHidesItToo() async {
        let (f, manager, _, second) = fixture(); defer { f.cleanup() }
        await act(manager, .sendToScratchpad, f)
        f.focusedID = 1; await act(manager, .toggleScratchpad, f)
        f.oneDisplay(desktops: [10, 11, 12, 13], showing: 11); f.focusedID = nil
        manager.retile(); await manager.tuckAwayTask?.value
        #expect(second.space == 13)
        // There, it shows over that Desktop.
        await act(manager, .toggleScratchpad, f)
        #expect(second.space == 11 && second.frame == area)
        // The last Desktop itself hides windows on the one before it.
        f.oneDisplay(desktops: [10, 11, 12, 13], showing: 13); f.focusedID = nil
        manager.retile(); await manager.tuckAwayTask?.value
        #expect(second.space == 12)
    }

    @Test func sendingAWindowToADesktopTakesItOut() async {
        let (f, manager, first, second) = fixture(); defer { f.cleanup() }
        await act(manager, .sendToScratchpad, f)
        f.focusedID = 1; await act(manager, .toggleScratchpad, f)
        // To this Desktop: it becomes a tile again.
        await act(manager, .sendToDesktop(1), f)
        #expect(manager.scratchpad.isEmpty && Set(manager.layoutState.trees[key]?.windows ?? []) == [1, 2])
        #expect(first.frame.width == 488 && second.frame.width == 488)
        // The scratchpad was empty meanwhile, so this window hides instead of joining an open one.
        await act(manager, .sendToScratchpad, f)
        #expect(second.space == 13)
        f.focusedID = 1; await act(manager, .toggleScratchpad, f)
        await act(manager, .sendToDesktop(2), f)
        #expect(second.space == 11 && manager.scratchpad.isEmpty)
        await act(manager, .toggleScratchpad, f)
        #expect(second.space == 11 && f.errors == 1) // Nothing to show.
    }

    @Test func aWindowPeopleMovedStaysThereUntilItShowsAgain() async {
        let (f, manager, _, second) = fixture(); defer { f.cleanup() }
        await act(manager, .sendToScratchpad, f)
        f.focusedID = 1; await act(manager, .toggleScratchpad, f)
        second.frame = CGRect(x: 100, y: 100, width: 500, height: 400); second.serverFrame = second.frame
        manager.configurationDidChange()
        #expect(second.frame == CGRect(x: 100, y: 100, width: 500, height: 400))
        await act(manager, .toggleFloat, f)
        #expect(manager.scratchpad == [2] && second.frame.width == 500)
        await act(manager, .toggleScratchpad, f)
        f.focusedID = 1; await act(manager, .toggleScratchpad, f)
        #expect(second.frame == area)
    }

    @Test func withoutAnotherDesktopOrAWindowNothingMoves() async {
        let (f, manager, _, second) = fixture(); defer { f.cleanup() }
        f.oneDisplay(desktops: [10], showing: 10)
        #expect(await manager.performForApp(.sendToScratchpad)?.contains("only one") == true)
        #expect(second.space == 10 && manager.scratchpad.isEmpty && f.moves.isEmpty)
        f.oneDisplay(desktops: [10, 11], showing: 10)
        f.moveFailure = SpaceMover.MoveError.timedOut
        #expect(await manager.performForApp(.sendToScratchpad) != nil)
        // It's still a tile.
        #expect(manager.scratchpad.isEmpty && manager.layoutState.trees[key]?.contains(2) == true)
        manager.isEnabled = false
        #expect(await manager.performForApp(.toggleScratchpad) == "Window Tiling is paused.")
    }

    @Test func hiddenScratchpadWindowsDontMakeADesktopOccupied() async {
        let (f, manager, _, _) = fixture(); defer { f.cleanup() }
        await act(manager, .sendToScratchpad, f)
        #expect(await manager.automationStateWithWindows().displays.first?.occupiedDesktops == [1])
        f.focusedID = 1
        manager.perform(.nextDesktop); await manager.desktopSwitchTask?.value
        #expect(f.switches == 0)
        #expect(Action(rawValue: "toggle-scratchpad") == .toggleScratchpad && Action(rawValue: "send-to-scratchpad") == .sendToScratchpad)
        #expect(Config().bindings[.toggleScratchpad] == nil)
    }
}
