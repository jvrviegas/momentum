import AppKit
import os

/// Lets apps the user allowed read Momentum's state and send it commands over a local socket.
/// It works without tiling permissions and knows nothing about any particular app.
final class AutomationServer {
    static let location = URL.applicationSupportDirectory.appending(path: "Momentum/automation.sock")

    private final class Connection {
        let socket: Int32
        let source: DispatchSourceRead
        var received = Data()
        var app: AutomationAccess.App?
        var isGreeting = false
        var isSubscribed = false
        var lastState: AutomationState?
        var reservations: [DisplayID: EdgeReservation] = [:]
        var outline: OutlineStyle?

        init(socket: Int32) {
            self.socket = socket
            source = DispatchSource.makeReadSource(fileDescriptor: socket, queue: .main)
            source.setCancelHandler { close(socket) }
        }
    }

    private typealias Failure = AutomationProtocol.Failure

    private let manager: TilingManager
    private let keepAwake: KeepAwakeService
    private let flow: FlowService
    private let access: AutomationAccess
    private let location: URL
    private var listener: DispatchSourceRead?
    private var connections: [ObjectIdentifier: Connection] = [:]
    private var publishTask: Task<Void, Never>?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private static let log = Logger(subsystem: "com.joaoviegas.Momentum", category: "automation")
    /// A longer line than this can't be a request.
    private static let longestLine = 65_536

    init(manager: TilingManager, keepAwake: KeepAwakeService, flow: FlowService, access: AutomationAccess,
         location: URL = AutomationServer.location) {
        self.manager = manager
        self.keepAwake = keepAwake
        self.flow = flow
        self.access = access
        self.location = location
    }

    func start() {
        guard listener == nil, let socket = listen() else { return }
        let source = DispatchSource.makeReadSource(fileDescriptor: socket, queue: .main)
        source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.accept(from: socket) } }
        source.setCancelHandler { close(socket) }
        source.resume()
        listener = source
        manager.onStateChange = { [weak self] in self?.stateChanged() }
        keepAwake.onStateChange = { [weak self] in self?.stateChanged() }
        flow.onStateChange = { [weak self] in self?.stateChanged() }
        access.onChange = { [weak self] in self?.dropDisallowed() }
        // Desktops and displays change without tiling too, for example while it's paused.
        observe(NSWorkspace.shared.notificationCenter, NSWorkspace.activeSpaceDidChangeNotification)
        observe(NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification)
        observe(.default, NSApplication.didChangeScreenParametersNotification)
    }

    func stop() {
        for (center, token) in observers { center.removeObserver(token) }
        observers.removeAll()
        publishTask?.cancel()
        connections.values.forEach(disconnect)
        listener?.cancel()
        listener = nil
        unlink(location.path)
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name) {
        observers.append((center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.stateChanged() }
        }))
    }

    // MARK: Socket

    private func listen() -> Int32? {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let path = Array(location.path.utf8CString)
        guard path.count <= MemoryLayout.size(ofValue: address.sun_path) else {
            Self.log.error("The automation socket's path is too long")
            return nil
        }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.map { UInt8(bitPattern: $0) }) }
        // Only this user can open the folder, so nobody else can reach the socket.
        try? FileManager.default.createDirectory(at: location.deletingLastPathComponent(), withIntermediateDirectories: true)
        chmod(location.deletingLastPathComponent().path, 0o700)
        // One left by an earlier run would make bind fail.
        unlink(location.path)
        let socket = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(socket, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard socket >= 0, bound == 0, Darwin.listen(socket, 8) == 0 else {
            Self.log.error("Couldn't open the automation socket: \(String(cString: strerror(errno)), privacy: .public)")
            if socket >= 0 { close(socket) }
            return nil
        }
        return socket
    }

    private func accept(from listener: Int32) {
        let socket = Darwin.accept(listener, nil, nil)
        guard socket >= 0 else { return }
        var on: Int32 = 1, buffer: Int32 = 65_536
        setsockopt(socket, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(socket, SOL_SOCKET, SO_SNDBUF, &buffer, socklen_t(MemoryLayout<Int32>.size))
        _ = fcntl(socket, F_SETFL, O_NONBLOCK)
        let connection = Connection(socket: socket)
        connection.source.setEventHandler { [weak self, weak connection] in
            MainActor.assumeIsolated {
                guard let self, let connection else { return }
                self.read(from: connection)
            }
        }
        connections[ObjectIdentifier(connection)] = connection
        connection.source.resume()
    }

    private func read(from connection: Connection) {
        var bytes = [UInt8](repeating: 0, count: 4096)
        let count = Darwin.read(connection.socket, &bytes, bytes.count)
        if count < 0, errno == EAGAIN || errno == EINTR { return }
        // The other end closed, which a crash does too.
        guard count > 0 else { disconnect(connection); return }
        connection.received.append(contentsOf: bytes[..<count])
        while isConnected(connection), let end = connection.received.firstIndex(of: UInt8(ascii: "\n")) {
            let line = Data(connection.received[..<end])
            connection.received = Data(connection.received[(end + 1)...])
            if !line.isEmpty { receive(line, from: connection) }
        }
        if connection.received.count > Self.longestLine { disconnect(connection) }
    }

    private func send(_ message: some Encodable, to connection: Connection) {
        guard isConnected(connection), var data = try? JSONEncoder().encode(message) else { return }
        data.append(UInt8(ascii: "\n"))
        let sent = data.withUnsafeBytes { Darwin.write(connection.socket, $0.baseAddress, $0.count) }
        // An app that stopped reading would otherwise get half a message, or make Momentum wait.
        if sent != data.count { disconnect(connection) }
    }

    private func isConnected(_ connection: Connection) -> Bool { connections[ObjectIdentifier(connection)] != nil }

    private func disconnect(_ connection: Connection) {
        guard connections.removeValue(forKey: ObjectIdentifier(connection)) != nil else { return }
        connection.source.cancel()
        if !connection.reservations.isEmpty { applyReservations() }
        if connection.outline != nil { manager.outline = nil }
    }

    private func dropDisallowed() {
        for connection in connections.values {
            if let app = connection.app, !access.isAllowed(app) { disconnect(connection) }
        }
    }

    // MARK: Requests

    private func receive(_ line: Data, from connection: Connection) {
        guard let request = try? JSONDecoder().decode(AutomationProtocol.Request.self, from: line) else {
            fail(nil, .init(code: .invalidRequest, message: "Send one JSON object per line with an id and a method."), to: connection)
            return
        }
        guard let method = AutomationProtocol.Method(rawValue: request.method) else {
            fail(request.id, .init(code: .unsupportedMethod, message: "This Momentum has no method “\(request.method)”."), to: connection)
            return
        }
        guard method == .hello || connection.app != nil else {
            fail(request.id, .init(code: .denied, message: "Send hello first and wait for its reply."), to: connection)
            return
        }
        let params = request.params ?? .init()
        switch method {
        case .hello:
            greet(connection, id: request.id, version: params.version)
        case .state:
            Task { [weak self] in
                guard let self else { return }
                succeed(request.id, await state(), to: connection)
            }
        case .subscribe:
            Task { [weak self] in
                guard let self else { return }
                let state = await state()
                connection.isSubscribed = true
                connection.lastState = state
                succeed(request.id, state, to: connection)
                // Something may have changed while reading, before this app counted as subscribed.
                stateChanged()
            }
        case .switchDesktop:
            let state = manager.automationState
            guard let number = params.number, (1...9).contains(number) else {
                fail(request.id, .init(code: .invalidRequest, message: "number must be from 1 to 9."), to: connection)
                return
            }
            if let display = state.displays.first, let count = display.desktopCount, display.firstDesktopNumber == 1, number > count {
                fail(request.id, .init(code: .unavailable, message: "There is no Desktop \(number)."), to: connection)
                return
            }
            run(.switchToDesktop(number), id: request.id, for: connection)
        case .previousDesktop:
            run(.previousDesktop, id: request.id, for: connection)
        case .nextDesktop:
            run(.nextDesktop, id: request.id, for: connection)
        case .sendToDesktop:
            guard let number = params.number, (1...9).contains(number) else {
                fail(request.id, .init(code: .invalidRequest, message: "number must be from 1 to 9."), to: connection)
                return
            }
            run(params.follow == true ? .sendAndFollowToDesktop(number) : .sendToDesktop(number), id: request.id, for: connection)
        case .toggleFloat:
            run(.toggleFloat, id: request.id, for: connection)
        case .moveDivider:
            guard let direction = params.direction.flatMap(Direction.init) else {
                fail(request.id, .init(code: .invalidRequest, message: "direction must be left, right, up or down."), to: connection)
                return
            }
            run(.moveDivider(direction), id: request.id, for: connection)
        case .rotateSplit:
            run(.rotateSplit, id: request.id, for: connection)
        case .toggleScratchpad:
            run(.toggleScratchpad, id: request.id, for: connection)
        case .sendToScratchpad:
            run(.sendToScratchpad, id: request.id, for: connection)
        case .retile:
            run(.retile, id: request.id, for: connection)
        case .toggleTiling:
            // The state says needs-permission then, so the app couldn't show what it switched.
            guard manager.isTrusted else {
                fail(request.id, .init(code: .unavailable, message: "Momentum needs its tiling permissions."), to: connection)
                return
            }
            manager.isEnabled.toggle()
            succeed(request.id, AutomationProtocol.Done(), to: connection)
        case .toggleFlow:
            flow.toggle()
            succeed(request.id, AutomationProtocol.Done(), to: connection)
        case .endFlow:
            flow.end()
            succeed(request.id, AutomationProtocol.Done(), to: connection)
        case .toggleKeepAwake:
            keepAwake.toggle()
            if let problem = keepAwake.error {
                fail(request.id, .init(code: .unavailable, message: problem), to: connection)
            } else {
                succeed(request.id, AutomationProtocol.Done(), to: connection)
            }
        case .reserve:
            guard let display = params.display, let edge = params.edge, let size = params.size,
                  AutomationProtocol.reservationRange.contains(size),
                  manager.automationState.displays.contains(where: { $0.id == display }) else {
                fail(request.id, .init(code: .invalidRequest, message: """
                    reserve needs a connected display, an edge (top, bottom, left or right) and a size from 0 to \
                    \(Int(AutomationProtocol.reservationRange.upperBound)) points.
                    """), to: connection)
                return
            }
            connection.reservations[display, default: .init()][keyPath: edge.reservation] = size
            applyReservations()
            succeed(request.id, AutomationProtocol.Done(), to: connection)
        case .outline:
            guard params.color != nil || params.width != nil else {
                if connection.outline != nil { connection.outline = nil; manager.outline = nil }
                succeed(request.id, AutomationProtocol.Done(), to: connection)
                return
            }
            guard let color = params.color.flatMap(Self.color), let width = params.width,
                  AutomationProtocol.outlineRange.contains(width) else {
                fail(request.id, .init(code: .invalidRequest, message: """
                    outline needs a color like #7aa2f7 and a width from \(Int(AutomationProtocol.outlineRange.lowerBound)) to \
                    \(Int(AutomationProtocol.outlineRange.upperBound)) points, or neither to remove it.
                    """), to: connection)
                return
            }
            // There is one focused window, so the last app that asks outlines it.
            for other in connections.values { other.outline = nil }
            connection.outline = OutlineStyle(color: color, width: width)
            manager.outline = connection.outline
            succeed(request.id, AutomationProtocol.Done(), to: connection)
        }
    }

    private static func color(_ text: String) -> UInt32? {
        guard text.wholeMatch(of: /#[0-9A-Fa-f]{6}/) != nil else { return nil }
        return UInt32(text.dropFirst(), radix: 16)
    }

    private func greet(_ connection: Connection, id: Int, version: Int?) {
        guard version == AutomationProtocol.version else {
            fail(id, .init(code: .unsupportedVersion, message: "This Momentum speaks version \(AutomationProtocol.version)."), to: connection)
            return
        }
        guard connection.app == nil else { succeed(id, AutomationProtocol.Hello(), to: connection); return }
        guard !connection.isGreeting else {
            fail(id, .init(code: .invalidRequest, message: "Wait for the reply to the first hello."), to: connection)
            return
        }
        var token = audit_token_t(), size = socklen_t(MemoryLayout<audit_token_t>.size)
        guard getsockopt(connection.socket, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &size) == 0 else { disconnect(connection); return }
        connection.isGreeting = true
        Task { [weak self] in
            guard let self else { return }
            let app = await access.app(for: token)
            connection.isGreeting = false
            guard let app, access.isAllowed(app) else {
                fail(id, .init(code: .denied, message: "Momentum doesn't allow this app. Change it in Momentum's Settings."), to: connection)
                disconnect(connection)
                return
            }
            connection.app = app
            succeed(id, AutomationProtocol.Hello(), to: connection)
        }
    }

    private func run(_ action: Action, id: Int, for connection: Connection) {
        Task { [weak self] in
            guard let self else { return }
            if let problem = await manager.performForApp(action) {
                fail(id, .init(code: .unavailable, message: problem), to: connection)
            } else {
                succeed(id, AutomationProtocol.Done(), to: connection)
            }
        }
    }

    private func succeed(_ id: Int, _ result: some Encodable, to connection: Connection) {
        send(AutomationProtocol.Reply(id: id, result: result), to: connection)
    }

    private func fail(_ id: Int?, _ error: Failure, to connection: Connection) {
        send(AutomationProtocol.Reply<AutomationProtocol.Done>(id: id, error: error), to: connection)
    }

    // MARK: State

    private func state() async -> AutomationState {
        var state = await manager.automationStateWithWindows()
        state.keepAwake = keepAwake.isActive
        state.flow = flowState()
        return state
    }

    private func flowState() -> AutomationState.Flow? {
        guard let phase = flow.phase else { return nil }
        let remaining = flow.liveRemaining() ?? 0
        return .init(phase: phase == .session ? .session : .break,
                     endsAt: flow.isPaused ? nil : Int((Date.now.timeIntervalSince1970 + remaining).rounded()),
                     pausedRemaining: flow.isPaused ? Int(remaining.rounded(.up)) : nil)
    }

    /// Several changes arrive together when a Desktop or display changes, so they go out as one event.
    private func stateChanged() {
        guard publishTask == nil, connections.values.contains(where: { $0.isSubscribed || !$0.reservations.isEmpty }) else { return }
        publishTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(50))
            guard let self, !Task.isCancelled else { return }
            publishTask = nil
            publish(await state())
        }
    }

    private func publish(_ state: AutomationState) {
        let displays = Set(state.displays.map(\.id))
        for connection in connections.values {
            // A display that comes back starts without a reservation, as its bar does.
            connection.reservations = connection.reservations.filter { displays.contains($0.key) }
            if connection.isSubscribed, connection.lastState != state {
                connection.lastState = state
                send(AutomationProtocol.Event(data: state), to: connection)
            }
        }
        applyReservations()
    }

    /// Two apps at the same edge share the larger space.
    private func applyReservations() {
        var merged: [DisplayID: EdgeReservation] = [:]
        for (display, edges) in connections.values.flatMap(\.reservations) {
            let other = merged[display] ?? .init()
            merged[display] = .init(top: max(edges.top, other.top), bottom: max(edges.bottom, other.bottom),
                                    left: max(edges.left, other.left), right: max(edges.right, other.right))
        }
        manager.reserve(merged)
    }
}
