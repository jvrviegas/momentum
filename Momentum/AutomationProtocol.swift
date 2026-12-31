import CoreGraphics
import Foundation

/// The automation interface's messages, one JSON object per line. `docs/spec/automation.md` describes them.
enum AutomationProtocol {
    static let version = 1
    /// The largest space a connected app can reserve at one edge, in points.
    static let reservationRange: ClosedRange<Double> = 0...200
    /// How wide an outline a connected app can ask for, in points.
    static let outlineRange: ClosedRange<Double> = 1...8

    enum Method: String, CaseIterable {
        case hello, state, subscribe
        case switchDesktop = "switch-desktop"
        case previousDesktop = "previous-desktop"
        case nextDesktop = "next-desktop"
        case sendToDesktop = "send-to-desktop"
        case toggleFloat = "toggle-float"
        case moveDivider = "move-divider"
        case rotateSplit = "rotate-split"
        case toggleScratchpad = "toggle-scratchpad"
        case sendToScratchpad = "send-to-scratchpad"
        case retile
        case toggleTiling = "toggle-tiling"
        case toggleKeepAwake = "toggle-keep-awake"
        case toggleFlow = "toggle-flow"
        case endFlow = "end-flow"
        case reserve, outline
    }

    enum Edge: String, Decodable {
        case top, bottom, left, right

        var reservation: WritableKeyPath<EdgeReservation, CGFloat> {
            switch self {
            case .top: \.top
            case .bottom: \.bottom
            case .left: \.left
            case .right: \.right
            }
        }
    }

    struct Request: Decodable {
        let id: Int
        let method: String
        let params: Params?
    }

    struct Params: Decodable {
        var version: Int?
        var number: Int?
        var follow: Bool?
        var direction: String?
        var display: DisplayID?
        var edge: Edge?
        var size: Double?
        var color: String?
        var width: Double?
    }

    struct Failure: Error, Encodable {
        enum Code: String, Encodable {
            case invalidRequest = "invalid-request"
            case unsupportedMethod = "unsupported-method"
            case unsupportedVersion = "unsupported-version"
            case denied, unavailable
        }
        let code: Code
        let message: String
    }

    struct Reply<Result: Encodable>: Encodable {
        let id: Int?
        var result: Result?
        var error: Failure?
    }

    struct Event: Encodable {
        let event = "state"
        let data: AutomationState
    }

    struct Hello: Encodable {
        let version = AutomationProtocol.version
        let momentum = AppVersion().version
        let methods = Method.allCases.map(\.rawValue)
    }

    struct Done: Encodable {}
}

/// What connected apps see. Everything Momentum can't tell is an explicit null or "unknown", never a guess.
struct AutomationState: Encodable, Equatable {
    enum Tiling: String, Encodable {
        case active, paused
        case needsPermission = "needs-permission"
    }

    enum Showing: String, Encodable {
        case desktop, fullscreen, unknown
    }

    struct Display: Encodable, Equatable {
        let id: DisplayID
        /// Global top-left coordinates in points.
        let frame: CGRect
        let showing: Showing
        let desktopCount: Int?
        /// Position in this display's Mission Control order, from 1.
        let activeDesktop: Int?
        /// The number macOS gives this display's first Desktop, which `switch-desktop` counts from.
        let firstDesktopNumber: Int?
        /// Which of this display's Desktops have windows, counted like `activeDesktop`.
        let occupiedDesktops: [Int]?

        private enum CodingKeys: CodingKey {
            case id, x, y, width, height, showing, desktopCount, activeDesktop, firstDesktopNumber, occupiedDesktops
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(id, forKey: .id)
            try container.encode(frame.minX, forKey: .x)
            try container.encode(frame.minY, forKey: .y)
            try container.encode(frame.width, forKey: .width)
            try container.encode(frame.height, forKey: .height)
            try container.encode(showing, forKey: .showing)
            // `encode` writes nil as null; the synthesized version would leave the key out.
            try container.encode(desktopCount, forKey: .desktopCount)
            try container.encode(activeDesktop, forKey: .activeDesktop)
            try container.encode(firstDesktopNumber, forKey: .firstDesktopNumber)
            try container.encode(occupiedDesktops, forKey: .occupiedDesktops)
        }
    }

    struct Flow: Encodable, Equatable {
        enum Phase: String, Encodable {
            case session, `break`
        }

        let phase: Phase
        /// In whole seconds since 1970, or nil while the session is paused.
        let endsAt: Int?
        /// Whole seconds, or nil while it runs.
        let pausedRemaining: Int?

        private enum CodingKeys: CodingKey {
            case phase, endsAt, pausedRemaining
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(phase, forKey: .phase)
            try container.encode(endsAt, forKey: .endsAt)
            try container.encode(pausedRemaining, forKey: .pausedRemaining)
        }
    }

    let tiling: Tiling
    /// Whether a Keep Awake session is active. The server fills it and Flow in, because tiling doesn't know.
    var keepAwake = false
    /// The running or paused Flow session or its break, or nil while Flow is inactive.
    var flow: Flow?
    let displays: [Display]

    private enum CodingKeys: CodingKey {
        case tiling, keepAwake, flow, displays
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(tiling, forKey: .tiling)
        try container.encode(keepAwake, forKey: .keepAwake)
        try container.encode(flow, forKey: .flow)
        try container.encode(displays, forKey: .displays)
    }

    init(inventory: Spaces.DisplayInventory, tiling: Tiling, occupied: Set<SpaceID>?) {
        self.tiling = tiling
        let firstNumber = inventory.sharedDesktops == nil ? nil : 1
        displays = inventory.topology.displays.map { display in
            let desktops = inventory.desktops[display.id]?.desktopSpaces
            let showing: Showing = switch display.activeSpace?.kind {
            case .normal: .desktop
            case .fullscreen: .fullscreen
            case .unknown, nil: .unknown
            }
            let withWindows = occupied.flatMap { occupied in
                desktops?.enumerated().filter { occupied.contains($0.element) }.map { $0.offset + 1 }
            }
            return Display(id: display.id, frame: display.frame, showing: showing, desktopCount: desktops?.count,
                           activeDesktop: display.activeSpace.flatMap { desktops?.firstIndex(of: $0.id) }.map { $0 + 1 },
                           firstDesktopNumber: firstNumber, occupiedDesktops: withWindows)
        }
    }
}
