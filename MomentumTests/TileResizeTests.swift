import CoreGraphics
import Testing
@testable import Momentum

@MainActor
struct TileResizeTests {
    private let area = CGRect(x: 0, y: 0, width: 1210, height: 810)
    private let gap: CGFloat = 10

    /// 1 on the left, 2 over 3 on the right.
    private func threeTiles() -> BSPTree {
        var tree = BSPTree()
        tree.insert(1, at: nil, bounds: area)
        tree.insert(2, at: 1, bounds: area)
        tree.insert(3, at: 2, bounds: area)
        return tree
    }

    @Test func theNearestDividerMovesWhicheverSideTheWindowIsOn() {
        var tree = threeTiles()
        #expect(tree.layout(in: area, gap: gap) == [1: CGRect(x: 0, y: 0, width: 600, height: 810), 2: CGRect(x: 610, y: 0, width: 600, height: 400),
                                                    3: CGRect(x: 610, y: 410, width: 600, height: 400)])
        tree.moveDivider(.left, nextTo: 1, by: 100, in: area, gap: gap)
        #expect(tree.layout(in: area, gap: gap)[1]?.width == 500)
        tree.moveDivider(.left, nextTo: 3, by: 100, in: area, gap: gap)
        #expect(tree.layout(in: area, gap: gap)[1]?.width == 400)
        tree.moveDivider(.right, nextTo: 2, by: 50, in: area, gap: gap)
        #expect(tree.layout(in: area, gap: gap)[1]?.width == 450)
        tree.moveDivider(.down, nextTo: 2, by: 100, in: area, gap: gap)
        #expect(tree.layout(in: area, gap: gap)[2] == CGRect(x: 460, y: 0, width: 750, height: 500))
        // Nothing divides the first window from above or below.
        let before = tree
        tree.moveDivider(.up, nextTo: 1, by: 100, in: area, gap: gap)
        #expect(tree == before)
        tree.evenOut()
        #expect(tree == threeTiles())
    }

    @Test func aDividerStopsAtTheMinimumSizesAndComesBackAtOnce() {
        var tree = threeTiles()
        for _ in 0..<20 { tree.moveDivider(.right, nextTo: 1, by: 100, in: area, gap: gap) }
        #expect(tree.layout(in: area, gap: gap)[2]?.width == BSPTree.smallestTile.width)
        tree.moveDivider(.left, nextTo: 1, by: 100, in: area, gap: gap)
        #expect(tree.layout(in: area, gap: gap)[2]?.width == 200)
        let minimums: [WindowID: CGSize] = [1: CGSize(width: 700, height: 0)]
        for _ in 0..<20 { tree.moveDivider(.left, nextTo: 1, by: 100, in: area, gap: gap, minimums: minimums) }
        #expect(tree.layout(in: area, gap: gap, minimums: minimums)[1]?.width == 700)
    }

    @Test func draggedEdgesMoveOnlyTheDividersNextToThem() {
        // Three columns, the first two in one split: 1, 2 | 3.
        var tree = BSPTree()
        tree.insert(1, at: nil, bounds: area); tree.insert(3, at: 1, bounds: area); tree.insert(2, at: 1, bounds: CGRect(x: 0, y: 0, width: 4000, height: 100))
        let start = tree.layout(in: area, gap: gap)
        #expect(start[2] == CGRect(x: 305, y: 0, width: 295, height: 810))
        tree.resize(2, to: CGRect(x: 305, y: 0, width: 395, height: 810), tolerance: 8, in: area, gap: gap)
        var tiles = tree.layout(in: area, gap: gap)
        #expect(tiles[1] == start[1] && tiles[2]?.width == 395 && tiles[3] == CGRect(x: 710, y: 0, width: 500, height: 810))
        tree.resize(2, to: CGRect(x: 205, y: 0, width: 495, height: 810), tolerance: 8, in: area, gap: gap)
        tiles = tree.layout(in: area, gap: gap)
        #expect(tiles[1]?.width == 195 && tiles[2] == CGRect(x: 205, y: 0, width: 495, height: 810) && tiles[3]?.minX == 710)
        // The display's own edges, and an app that is a little off its tile, change nothing.
        let before = tree
        tree.resize(1, to: CGRect(x: 60, y: 90, width: 135, height: 600), tolerance: 8, in: area, gap: gap)
        tree.resize(2, to: CGRect(x: 205, y: 0, width: 488, height: 805), tolerance: 8, in: area, gap: gap)
        #expect(tree == before)
    }

    @Test func aCornerMovesBothDividers() {
        var tree = threeTiles()
        tree.resize(3, to: CGRect(x: 510, y: 510, width: 700, height: 300), tolerance: 8, in: area, gap: gap)
        #expect(tree.layout(in: area, gap: gap) == [1: CGRect(x: 0, y: 0, width: 500, height: 810), 2: CGRect(x: 510, y: 0, width: 700, height: 500),
                                                    3: CGRect(x: 510, y: 510, width: 700, height: 300)])
    }

    @Test func rotatingTurnsTheSplitAroundTheWindow() {
        var tree = threeTiles()
        tree.rotateSplit(of: 3)
        #expect(tree.layout(in: area, gap: gap)[3] == CGRect(x: 915, y: 0, width: 295, height: 810))
        tree.rotateSplit(of: 1)
        #expect(tree.layout(in: area, gap: gap)[1] == CGRect(x: 0, y: 0, width: 1210, height: 400))
        tree.rotateSplit(of: 1); tree.rotateSplit(of: 2)
        #expect(tree == threeTiles())
        var single = BSPTree(); single.insert(1, at: nil, bounds: area); single.rotateSplit(of: 1)
        #expect(single.layout(in: area, gap: gap)[1] == area)
    }

    @Test func splitsWithoutTilesOnOneSideAreSkipped() {
        var tree = threeTiles()
        // 2 floats for lack of room, so 1 and 3 share the area.
        tree.rotateSplit(of: 3, hidden: [2])
        var shown = tree; shown.remove(2)
        #expect(shown.layout(in: area, gap: gap)[3] == CGRect(x: 0, y: 410, width: 1210, height: 400))
        tree.moveDivider(.up, nextTo: 3, by: 100, in: area, gap: gap, hidden: [2])
        shown = tree; shown.remove(2)
        #expect(shown.layout(in: area, gap: gap)[3]?.height == 500)
        #expect(tree.windows == [1, 2, 3])
    }

    @Test func aNarrowTileFurtherAwayStopsShrinking() {
        // Three columns, the last two in one split: 1 | 2, 3.
        var tree = BSPTree()
        tree.insert(1, at: nil, bounds: area); tree.insert(2, at: 1, bounds: area)
        tree.insert(3, at: 2, bounds: CGRect(x: 0, y: 0, width: 4000, height: 100))
        tree.resize(2, to: CGRect(x: 610, y: 0, width: 490, height: 810), tolerance: 8, in: area, gap: gap)
        #expect(tree.layout(in: area, gap: gap)[3]?.width == BSPTree.smallestTile.width)
        tree.resize(1, to: CGRect(x: 0, y: 0, width: 700, height: 810), tolerance: 8, in: area, gap: gap)
        #expect(tree.layout(in: area, gap: gap) == [1: CGRect(x: 0, y: 0, width: 700, height: 810), 2: CGRect(x: 710, y: 0, width: 390, height: 810),
                                                    3: CGRect(x: 1110, y: 0, width: 100, height: 810)])
    }

    /// Whatever is dragged, tiles never overlap or leave the area, and edges that weren't dragged stay.
    @Test func randomResizesKeepTheAreaTiled() async {
        var random = SystemRandomNumberGenerator()
        for _ in 0..<80 {
            await Task.yield() // Other tests wait for the main thread.
            var tree = BSPTree()
            for id in 1...WindowID.random(in: 2...6, using: &random) {
                tree.insert(id, at: tree.windows.randomElement(using: &random), bounds: area)
                if Bool.random(using: &random) { tree.rotateSplit(of: id) }
            }
            let big = CGRect(x: 0, y: 0, width: 5000, height: 5000)
            for _ in 0..<4 {
                let id = tree.windows.randomElement(using: &random)!, before = tree.layout(in: big, gap: gap), tile = before[id]!
                let width = max(1, tile.width + CGFloat(Int.random(in: -300...300, using: &random)))
                let frame = CGRect(x: tile.minX, y: tile.minY, width: width, height: tile.height)
                tree.resize(id, to: frame, tolerance: 8, in: big, gap: gap)
                let after = tree.layout(in: big, gap: gap), tiles = Array(after.values)
                // A split that was turned for lack of room turns back when the drag gives it enough (MD-26).
                let hasTurned = before.contains { after[$0.key]?.height != $0.value.height }
                #expect(hasTurned || after[id]?.minX == tile.minX && after[id]?.minY == tile.minY)
                #expect(tiles.allSatisfy { big.contains($0) && $0.width >= 100 && $0.height >= 100 })
                for (index, one) in tiles.enumerated() { #expect(!tiles.dropFirst(index + 1).contains { one.intersects($0) }) }
            }
        }
    }

    // MARK: Through the manager

    private func twoTiles() async -> (TilingFixture, TilingManager, FakeTilingWindow, FakeTilingWindow) {
        let f = TilingFixture()
        let first = FakeTilingWindow(1, CGRect(x: 10, y: 30, width: 200, height: 100), space: 10)
        let second = FakeTilingWindow(2, CGRect(x: 10, y: 30, width: 200, height: 100), space: 10)
        f.windows = [first, second]; f.focusedID = 1
        let manager = f.manager(); manager.retile()
        await manager.sizeCheckTask?.value
        return (f, manager, first, second)
    }

    @Test func theShortcutsResizeAndRotateAndRetileEvensOut() async {
        let (f, manager, first, second) = await twoTiles(); defer { f.cleanup() }
        let left = first.frame, right = second.frame
        manager.perform(.moveDivider(.right))
        #expect(first.frame.width == left.width + 100 && second.frame.width == right.width - 100 && second.frame.maxX == right.maxX)
        manager.perform(.rotateSplit)
        #expect(first.frame.width == second.frame.width && first.frame.maxY + 8 == second.frame.minY)
        manager.perform(.rotateSplit)
        #expect(first.frame.width == left.width + 100)
        manager.perform(.retile)
        #expect(first.frame == left && second.frame == right)
        // A floating window has no divider.
        manager.perform(.toggleFloat)
        let floating = first.frame
        manager.perform(.moveDivider(.right)); manager.perform(.rotateSplit)
        #expect(first.frame == floating)
    }

    @Test func aSplitThatWouldNotFitTheOtherWayStays() async {
        let (f, manager, first, second) = await twoTiles(); defer { f.cleanup() }
        let key = LayoutKey(displayID: 1, spaceID: 10), sideBySide = [first.frame, second.frame], tree = manager.layoutState.trees[key]
        // Stacked, these need more than the display's height. That is only known once they were stacked.
        first.minimumSize = CGSize(width: 0, height: 500); second.minimumSize = CGSize(width: 0, height: 500)
        manager.perform(.rotateSplit)
        await manager.sizeCheckTask?.value
        #expect([first.frame, second.frame] == sideBySide && manager.layoutState.trees[key] != tree)
        // Now it is known, rotating changes no tile, so it does nothing.
        manager.perform(.rotateSplit)
        #expect([first.frame, second.frame] == sideBySide && manager.layoutState.trees[key] != tree)
    }

    @Test func theOtherTileMakesRoomDuringTheDragAndTheSizeStays() async {
        let (f, manager, first, second) = await twoTiles(); defer { f.cleanup() }
        let left = first.frame, right = second.frame
        var during: [CGRect] = []
        f.mouse = true
        f.onWait = {
            during.append(second.frame)
            guard during.count < 3 else { f.mouse = false; return }
            first.frame.size.width += 60; first.serverFrame = first.frame
        }
        manager.trackDrag(of: 1, isResize: true)
        await manager.dragTask?.value
        #expect(during.map(\.minX) == [right.minX, right.minX + 60, right.minX + 120])
        #expect(first.frame.width == left.width + 120 && second.frame.minX == right.minX + 120 && second.frame.maxX == right.maxX)
        #expect(f.moves.isEmpty && f.dropTargets.allSatisfy { $0 == nil })
        // The dragged window is only written to after the release.
        #expect(first.writes.last == first.frame || first.writes.count == 1)
    }

    @Test func aDragBackLeavesTheTilesAsTheyWereAndAnOuterEdgeSnapsBack() async {
        let (f, manager, first, second) = await twoTiles(); defer { f.cleanup() }
        let left = first.frame, right = second.frame
        var step = 0
        f.mouse = true
        f.onWait = {
            step += 1
            first.frame.size.width = left.width + (step == 1 ? 200 : 3); first.serverFrame = first.frame
            if step == 2 { f.mouse = false }
        }
        manager.trackDrag(of: 1, isResize: true)
        await manager.dragTask?.value
        #expect(first.frame == left && second.frame == right)
        first.frame = CGRect(x: left.minX + 90, y: left.minY, width: left.width - 90, height: left.height)
        manager.trackDrag(of: 1, isResize: true)
        await manager.dragTask?.value
        #expect(first.frame == left && second.frame == right)
    }

    @Test func aNeighborThatRefusesToShrinkGetsItsSizeBack() async {
        let (f, manager, first, second) = await twoTiles(); defer { f.cleanup() }
        let left = first.frame
        second.minimumSize = CGSize(width: 400, height: 0)
        first.frame.size.width += 300; first.serverFrame = first.frame
        manager.trackDrag(of: 1, isResize: true)
        await manager.dragTask?.value
        await manager.sizeCheckTask?.value
        #expect(second.frame.width == 400 && first.frame.maxX + 8 == second.frame.minX && first.frame.width > left.width)
    }

    @Test func theActionsAreUnboundAndSavedByName() {
        #expect(Action(rawValue: "move-divider-left") == .moveDivider(.left) && Action(rawValue: "rotate-split") == .rotateSplit)
        #expect(Action.moveDivider(.up).title == "Move divider up" && Action.rotateSplit.title == "Rotate split")
        #expect(SettingsShortcutGroup.resize.actions == Direction.allCases.map(Action.moveDivider) + [.rotateSplit])
        #expect(!Config().bindings.keys.contains(.rotateSplit))
    }
}
