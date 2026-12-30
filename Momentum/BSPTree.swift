import CoreGraphics

/// CGWindowID of a managed window.
typealias WindowID = UInt32

enum Direction: String, Codable, CaseIterable {
    case left, right, up, down
}

/// Binary space partitioning tree used for dwindle-style tiling.
/// All geometry uses top-left origin coordinates (y grows downward), matching the Accessibility API.
struct BSPTree: Equatable {
    enum Axis: Equatable {
        /// Children placed side by side.
        case horizontal
        /// Children stacked top and bottom.
        case vertical
    }

    indirect enum Node: Equatable {
        case leaf(WindowID)
        /// The number is the first child's share of the space, half in a new split.
        case split(Axis, CGFloat, Node, Node)
    }

    private(set) var root: Node?

    /// What a window needs, in a layout that makes room for minimum sizes, before its own minimum is known.
    /// Without it, a side could be left 0 pt wide.
    static let smallestTile = CGSize(width: 100, height: 100)

    /// Windows in traversal order (left/top first).
    var windows: [WindowID] {
        guard let root else { return [] }
        return Self.leaves(of: root)
    }

    var isEmpty: Bool { root == nil }

    func contains(_ window: WindowID) -> Bool {
        windows.contains(window)
    }

    /// Inserts `window` by splitting the `focused` leaf (or the last leaf when `focused` isn't in the tree)
    /// along its longer side. The new window takes the right/bottom half.
    mutating func insert(_ window: WindowID, at focused: WindowID?, bounds: CGRect) {
        guard !contains(window) else { return }
        guard let root else {
            self.root = .leaf(window)
            return
        }
        guard let target = focused.flatMap({ contains($0) ? $0 : nil }) ?? windows.last else { return }
        let frame = layout(in: bounds, gap: 0)[target] ?? bounds
        let axis: Axis = frame.width >= frame.height ? .horizontal : .vertical
        self.root = Self.replacing(target, in: root, with: .split(axis, 0.5, .leaf(target), .leaf(window)))
    }

    /// Removes `window`; its sibling takes over the parent's space.
    mutating func remove(_ window: WindowID) {
        guard let root else { return }
        self.root = Self.removing(window, from: root)
    }

    /// Exchanges the positions of two windows.
    mutating func swap(_ a: WindowID, _ b: WindowID) {
        guard let root, a != b, contains(a), contains(b) else { return }
        self.root = Self.mapLeaves(root) { $0 == a ? b : ($0 == b ? a : $0) }
    }

    /// Matches the tree to `current`: removes windows that are gone, then inserts new ones in order by splitting `focused`.
    mutating func sync(with current: [WindowID], focused: WindowID?, bounds: CGRect) {
        let keep = Set(current)
        for id in windows where !keep.contains(id) {
            remove(id)
        }
        for id in current where !contains(id) {
            insert(id, at: focused, bounds: bounds)
        }
    }

    /// Makes every split equal again.
    mutating func evenOut() {
        root = root.map(Self.evened)
    }

    /// Moves the divider nearest to `window` along `direction` that way. `hidden` windows have no tile (MD-27).
    mutating func moveDivider(_ direction: Direction, nextTo window: WindowID, by distance: CGFloat, in rect: CGRect,
                              gap: CGFloat, minimums: [WindowID: CGSize] = [:], hidden: Set<WindowID> = []) {
        let path = path(to: window, in: rect, gap: gap, minimums: minimums, hidden: hidden)
        let axis: Axis = direction == .left || direction == .right ? .horizontal : .vertical
        guard let index = path.lastIndex(where: { $0.axis == axis }) else { return }
        let offset = direction == .left || direction == .up ? -distance : distance
        move([index: path[index].divider + offset], on: path, gap: gap, minimums: minimums, hidden: hidden)
    }

    /// Moves the dividers next to `window` to where its edges are in `frame`. Edges that are less than
    /// `tolerance` away from its tile stay, and so do those at the edge of the display.
    mutating func resize(_ window: WindowID, to frame: CGRect, tolerance: CGFloat, in rect: CGRect, gap: CGFloat,
                         minimums: [WindowID: CGSize] = [:], hidden: Set<WindowID> = []) {
        var shown = self
        for id in hidden { shown.remove(id) }
        guard let tile = shown.layout(in: rect, gap: gap, minimums: minimums)[window] else { return }
        let path = path(to: window, in: rect, gap: gap, minimums: minimums, hidden: hidden)
        var dividers: [Int: CGFloat] = [:]
        func pull(_ axis: Axis, isFirst: Bool, from old: CGFloat, to new: CGFloat) {
            guard abs(new - old) > tolerance,
                  let index = path.lastIndex(where: { $0.axis == axis && $0.isFirst == isFirst }) else { return }
            dividers[index] = isFirst ? new : new - gap
        }
        pull(.horizontal, isFirst: true, from: tile.maxX, to: frame.maxX)
        pull(.horizontal, isFirst: false, from: tile.minX, to: frame.minX)
        pull(.vertical, isFirst: true, from: tile.maxY, to: frame.maxY)
        pull(.vertical, isFirst: false, from: tile.minY, to: frame.minY)
        move(dividers, on: path, gap: gap, minimums: minimums, hidden: hidden)
    }

    /// Lays out the split that holds `window` the other way.
    mutating func rotateSplit(of window: WindowID, hidden: Set<WindowID> = []) {
        root = root.flatMap { Self.rotating(window, in: $0, hidden: hidden) } ?? root
    }

    /// The window whose tile contains `point`, ignoring `excluded`.
    static func window(at point: CGPoint, excluding excluded: WindowID, in frames: [WindowID: CGRect]) -> WindowID? {
        frames.first { $0.key != excluded && $0.value.contains(point) }?.key
    }

    /// Computes a frame for every window. `gap` is the spacing between sibling windows.
    /// A split gives a side its windows' `minimums` when its share isn't enough, and lays out the other way
    /// while its own direction doesn't fit. Splits whose windows fit keep their shares.
    func layout(in rect: CGRect, gap: CGFloat, minimums: [WindowID: CGSize] = [:]) -> [WindowID: CGRect] {
        var result: [WindowID: CGRect] = [:]
        if let root { Self.layout(root, in: rect, gap: gap, minimums: minimums, into: &result) }
        return result
    }

    /// Whether every window fits in `rect` at its minimum size.
    func fits(in rect: CGRect, gap: CGFloat, minimums: [WindowID: CGSize]) -> Bool {
        guard let root, !minimums.isEmpty else { return true }
        return Self.minimumSizes(of: root, gap: gap, minimums: minimums)
            .contains { $0.width <= rect.width && $0.height <= rect.height }
    }

    /// The windows to set aside so the rest fit: windows are tiled in `order` (oldest first), and each one that
    /// doesn't fit with the windows before it is set aside. Windows missing from `order` come last.
    func windowsThatDontFit(in rect: CGRect, gap: CGFloat, minimums: [WindowID: CGSize],
                            order: [WindowID]) -> Set<WindowID> {
        guard !fits(in: rect, gap: gap, minimums: minimums) else { return [] }
        let all = windows
        let ordered = order.filter(all.contains) + all.filter { !order.contains($0) }
        var setAside: Set<WindowID> = []
        var tiled = BSPTree()
        for id in ordered {
            var trial = self
            for other in all where other != id && !tiled.contains(other) { trial.remove(other) }
            if trial.fits(in: rect, gap: gap, minimums: minimums) { tiled = trial } else { setAside.insert(id) }
        }
        return setAside
    }

    /// The nearest window in `direction` from `window`, based on computed frames.
    static func neighbor(of window: WindowID, direction: Direction, in frames: [WindowID: CGRect]) -> WindowID? {
        guard let origin = frames[window] else { return nil }
        let epsilon: CGFloat = 1

        let candidates = frames.filter { id, frame in
            guard id != window else { return false }
            switch direction {
            case .left:  return frame.maxX <= origin.minX + epsilon && overlaps(frame.minY...frame.maxY, origin.minY...origin.maxY)
            case .right: return frame.minX >= origin.maxX - epsilon && overlaps(frame.minY...frame.maxY, origin.minY...origin.maxY)
            case .up:    return frame.maxY <= origin.minY + epsilon && overlaps(frame.minX...frame.maxX, origin.minX...origin.maxX)
            case .down:  return frame.minY >= origin.maxY - epsilon && overlaps(frame.minX...frame.maxX, origin.minX...origin.maxX)
            }
        }

        // Prefer the closest edge, then the best-aligned center on the perpendicular axis.
        return candidates.min { lhs, rhs in
            let l = score(lhs.value, from: origin, direction: direction)
            let r = score(rhs.value, from: origin, direction: direction)
            return l.distance != r.distance ? l.distance < r.distance : l.alignment < r.alignment
        }?.key
    }

    // MARK: - Helpers

    private static func overlaps(_ a: ClosedRange<CGFloat>, _ b: ClosedRange<CGFloat>) -> Bool {
        a.lowerBound < b.upperBound - 1 && b.lowerBound < a.upperBound - 1
    }

    private static func score(_ frame: CGRect, from origin: CGRect, direction: Direction) -> (distance: CGFloat, alignment: CGFloat) {
        switch direction {
        case .left:  return (origin.minX - frame.maxX, abs(frame.midY - origin.midY))
        case .right: return (frame.minX - origin.maxX, abs(frame.midY - origin.midY))
        case .up:    return (origin.minY - frame.maxY, abs(frame.midX - origin.midX))
        case .down:  return (frame.minY - origin.maxY, abs(frame.midX - origin.midX))
        }
    }

    private static func leaves(of node: Node) -> [WindowID] {
        switch node {
        case .leaf(let id): return [id]
        case .split(_, _, let a, let b): return leaves(of: a) + leaves(of: b)
        }
    }

    private static func replacing(_ target: WindowID, in node: Node, with replacement: Node) -> Node {
        switch node {
        case .leaf(let id): return id == target ? replacement : node
        case .split(let axis, let share, let a, let b):
            return .split(axis, share, replacing(target, in: a, with: replacement), replacing(target, in: b, with: replacement))
        }
    }

    private static func removing(_ target: WindowID, from node: Node) -> Node? {
        switch node {
        case .leaf(let id): return id == target ? nil : node
        case .split(let axis, let share, let a, let b):
            let newA = removing(target, from: a)
            let newB = removing(target, from: b)
            switch (newA, newB) {
            case let (a?, b?): return .split(axis, share, a, b)
            case let (a?, nil): return a
            case let (nil, b?): return b
            case (nil, nil): return nil
            }
        }
    }

    private static func mapLeaves(_ node: Node, _ transform: (WindowID) -> WindowID) -> Node {
        switch node {
        case .leaf(let id): return .leaf(transform(id))
        case .split(let axis, let share, let a, let b): return .split(axis, share, mapLeaves(a, transform), mapLeaves(b, transform))
        }
    }

    private static func evened(_ node: Node) -> Node {
        guard case .split(let axis, _, let a, let b) = node else { return node }
        return .split(axis, 0.5, evened(a), evened(b))
    }

    /// Nil when no split around `window` has tiles on both sides.
    private static func rotating(_ window: WindowID, in node: Node, hidden: Set<WindowID>) -> Node? {
        guard case .split(let axis, let share, let a, let b) = node else { return nil }
        let isFirst = leaves(of: a).contains(window)
        if let inner = rotating(window, in: isFirst ? a : b, hidden: hidden) {
            return .split(axis, share, isFirst ? inner : a, isFirst ? b : inner)
        }
        guard leaves(of: node).contains(window), !hidden.isSuperset(of: leaves(of: isFirst ? b : a)) else { return nil }
        return .split(axis.flipped, share, a, b)
    }

    // MARK: Dividers

    /// A split around a window, as the layout shows it. Splits with tiles on one side only aren't on the path.
    private struct Step {
        let split: Node
        let axis: Axis
        /// Whether the window is in the first child.
        let isFirst: Bool
        let rect: CGRect
        /// Where the first child ends.
        let divider: CGFloat
    }

    /// The splits from the whole layout down to `window`.
    private func path(to window: WindowID, in rect: CGRect, gap: CGFloat, minimums: [WindowID: CGSize],
                      hidden: Set<WindowID>) -> [Step] {
        guard contains(window), !hidden.contains(window) else { return [] }
        var steps: [Step] = [], node = root, rect = rect
        while case .split(let own, let share, let a, let b)? = node {
            let isFirst = Self.leaves(of: a).contains(window)
            node = isFirst ? a : b
            guard let shownA = Self.showing(a, hidden: hidden), let shownB = Self.showing(b, hidden: hidden) else { continue }
            let (axis, length) = Self.split(rect, axis: own, share: share, shownA, shownB, gap: gap, minimums: minimums)
            steps.append(Step(split: .split(own, share, shownA, shownB), axis: axis, isFirst: isFirst, rect: rect,
                              divider: rect.start(along: axis) + length))
            let (first, second) = Self.sides(of: rect, axis: axis, length: length, gap: gap)
            rect = isFirst ? first : second
        }
        return steps
    }

    private static func showing(_ node: Node, hidden: Set<WindowID>) -> Node? {
        hidden.reduce(node) { node, id in node.flatMap { removing(id, from: $0) } }
    }

    /// Moves `dividers`, given by their place on `path`, as far as the windows' minimum sizes allow. The other
    /// dividers on the path stay where they are, so only the tiles next to a moved one change size.
    private mutating func move(_ dividers: [Int: CGFloat], on path: [Step], gap: CGFloat, minimums: [WindowID: CGSize],
                               hidden: Set<WindowID>) {
        guard !dividers.isEmpty, var rect = path.first?.rect else { return }
        var dividers = dividers
        // A moved divider also stops before the window, and what is stacked with it, would be too small. Without
        // this, it would push the divider on the window's other side.
        for (index, wanted) in dividers {
            let step = path[index]
            guard let inner = path.indices.last(where: { $0 > index && path[$0].axis == step.axis }),
                  case .split(_, _, let a, let b) = path[inner].split,
                  let need = Self.extent(of: Self.minimumSizes(of: step.isFirst ? b : a, gap: gap, minimums: minimums), along: step.axis,
                                         within: path[inner].rect.length(along: step.axis.flipped)) else { continue }
            let other = dividers[inner] ?? path[inner].divider
            dividers[index] = step.isFirst ? max(wanted, other + gap + need) : min(wanted, other - gap - need)
        }
        var shares: [CGFloat] = []
        for (index, step) in path.enumerated() {
            guard case .split(let own, var share, let a, let b) = step.split else { return }
            let axis = step.axis, start = rect.start(along: axis), length = rect.length(along: axis) - gap
            let across = rect.length(along: axis.flipped)
            let isMoved = dividers[index] != nil || start != step.rect.start(along: axis)
                || rect.length(along: axis) != step.rect.length(along: axis)
            // A split shown the other way for lack of room has no share of its own to change (MD-26).
            if isMoved, axis == own,
               let needA = Self.extent(of: Self.minimumSizes(of: a, gap: gap, minimums: minimums), along: axis, within: across),
               let needB = Self.extent(of: Self.minimumSizes(of: b, gap: gap, minimums: minimums), along: axis, within: across),
               needA + needB <= length {
                share = min(max((dividers[index] ?? step.divider) - start, needA), length - needB) / length
            }
            shares.append(share)
            let (shown, first) = Self.split(rect, axis: own, share: share, a, b, gap: gap, minimums: minimums)
            let (one, other) = Self.sides(of: rect, axis: shown, length: first, gap: gap)
            rect = step.isFirst ? one : other
        }
        root = root.map { Self.sharing(shares[...], in: $0, path: path[...], hidden: hidden) }
    }

    /// Writes `shares` into the splits of `path`, skipping those that aren't on it.
    private static func sharing(_ shares: ArraySlice<CGFloat>, in node: Node, path: ArraySlice<Step>, hidden: Set<WindowID>) -> Node {
        guard let share = shares.first, let step = path.first, case .split(let axis, let old, let a, let b) = node else { return node }
        guard showing(a, hidden: hidden) != nil else { return .split(axis, old, a, sharing(shares, in: b, path: path, hidden: hidden)) }
        guard showing(b, hidden: hidden) != nil else { return .split(axis, old, sharing(shares, in: a, path: path, hidden: hidden), b) }
        let rest = (shares.dropFirst(), path.dropFirst())
        return step.isFirst ? .split(axis, share, sharing(rest.0, in: a, path: rest.1, hidden: hidden), b)
            : .split(axis, share, a, sharing(rest.0, in: b, path: rest.1, hidden: hidden))
    }

    // MARK: Layout

    private static func layout(_ node: Node, in rect: CGRect, gap: CGFloat, minimums: [WindowID: CGSize],
                               into result: inout [WindowID: CGRect]) {
        switch node {
        case .leaf(let id):
            result[id] = rect.integral
        case .split(let axis, let share, let a, let b):
            let (axis, length) = split(rect, axis: axis, share: share, a, b, gap: gap, minimums: minimums)
            let (first, second) = sides(of: rect, axis: axis, length: length, gap: gap)
            layout(a, in: first, gap: gap, minimums: minimums, into: &result)
            layout(b, in: second, gap: gap, minimums: minimums, into: &result)
        }
    }

    /// The two sides of a split. The second child takes the remainder, so the gap stays exact.
    private static func sides(of rect: CGRect, axis: Axis, length: CGFloat, gap: CGFloat) -> (CGRect, CGRect) {
        switch axis {
        case .horizontal:
            (CGRect(x: rect.minX, y: rect.minY, width: length, height: rect.height),
             CGRect(x: rect.minX + length + gap, y: rect.minY, width: rect.width - length - gap, height: rect.height))
        case .vertical:
            (CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: length),
             CGRect(x: rect.minX, y: rect.minY + length + gap, width: rect.width, height: rect.height - length - gap))
        }
    }

    /// A split's direction and its first child's length: its share on a whole point, unless a side needs more for
    /// its windows' minimum sizes. The other direction is used only while the split's own doesn't fit.
    private static func split(_ rect: CGRect, axis: Axis, share: CGFloat, _ a: Node, _ b: Node, gap: CGFloat,
                              minimums: [WindowID: CGSize]) -> (Axis, CGFloat) {
        func wanted(_ candidate: Axis) -> CGFloat {
            // The small extra keeps a share that stands for whole points from rounding down to one less.
            ((rect.length(along: candidate) - gap) * (candidate == axis ? share : 0.5) + 0.001).rounded(.down)
        }
        guard !minimums.isEmpty else { return (axis, wanted(axis)) }
        let sizesA = minimumSizes(of: a, gap: gap, minimums: minimums)
        let sizesB = minimumSizes(of: b, gap: gap, minimums: minimums)
        for candidate in [axis, axis.flipped] {
            let length = rect.length(along: candidate)
            let across = rect.length(along: candidate.flipped)
            guard let needA = extent(of: sizesA, along: candidate, within: across),
                  let needB = extent(of: sizesB, along: candidate, within: across),
                  needA + gap + needB <= length else { continue }
            return (candidate, min(max(wanted(candidate), needA), length - gap - needB))
        }
        return (axis, wanted(axis))
    }

    /// The least length along `axis` that one of `sizes` needs while fitting in `across` the other way.
    private static func extent(of sizes: [CGSize], along axis: Axis, within across: CGFloat) -> CGFloat? {
        sizes.filter { (axis == .horizontal ? $0.height : $0.width) <= across }
            .map { axis == .horizontal ? $0.width : $0.height }
            .min()
    }

    /// The smallest sizes `node` can take with its splits in either direction: each one beats every other
    /// in width or in height.
    private static func minimumSizes(of node: Node, gap: CGFloat, minimums: [WindowID: CGSize]) -> [CGSize] {
        switch node {
        case .leaf(let id):
            let minimum = minimums[id] ?? .zero
            return [CGSize(width: max(minimum.width, smallestTile.width), height: max(minimum.height, smallestTile.height))]
        case .split(_, _, let a, let b):
            let sizesB = minimumSizes(of: b, gap: gap, minimums: minimums)
            var sizes: [CGSize] = []
            for x in minimumSizes(of: a, gap: gap, minimums: minimums) {
                for y in sizesB {
                    sizes.append(CGSize(width: x.width + gap + y.width, height: max(x.height, y.height)))
                    sizes.append(CGSize(width: max(x.width, y.width), height: x.height + gap + y.height))
                }
            }
            var smallest: [CGSize] = []
            for size in sizes where !smallest.contains(size)
                && !sizes.contains(where: { $0 != size && $0.width <= size.width && $0.height <= size.height }) {
                smallest.append(size)
            }
            return smallest
        }
    }
}

private extension BSPTree.Axis {
    var flipped: Self { self == .horizontal ? .vertical : .horizontal }
}

private extension CGRect {
    func start(along axis: BSPTree.Axis) -> CGFloat { axis == .horizontal ? minX : minY }
    func length(along axis: BSPTree.Axis) -> CGFloat { axis == .horizontal ? width : height }
}
