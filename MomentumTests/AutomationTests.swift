import CoreGraphics
import Foundation
import os
import Testing
@testable import Momentum

/// A server on its own socket, with real clients: `nc` as another app, which Momentum recognizes by its signature.
@MainActor
final class AutomationFixture {
    let tiling = TilingFixture()
    let flow = FlowFixture()
    var awake: KeepAwakeFixture { flow.awake }
    let manager: TilingManager
    let access: AutomationAccess
    let server: AutomationServer
    let location: URL
    private(set) var questions: [String] = []
    private let suite = "momentum-automation-tests-\(UUID())"
    private var clients: [Client] = []

    init(answers: [Bool] = [true], trusted: Bool = true) {
        manager = tiling.manager(trusted: trusted)
        var remaining = answers
        var asked: (String) -> Void = { _ in }
        access = AutomationAccess(defaults: UserDefaults(suiteName: suite)!) { app in
            asked(app.name)
            // Long enough for a second app to ask meanwhile.
            try? await Task.sleep(for: .milliseconds(50))
            return remaining.isEmpty ? false : remaining.removeFirst()
        }
        // Sockets allow about 100 characters, which the usual temporary folder can exceed.
        location = URL(filePath: "/tmp/momentum-\(UUID().uuidString.prefix(8))/automation.sock")
        server = AutomationServer(manager: manager, keepAwake: flow.keepAwake, flow: flow.flow, access: access, location: location)
        asked = { [weak self] in self?.questions.append($0) }
        server.start()
    }

    func reopenedAccess() -> AutomationAccess {
        AutomationAccess(defaults: UserDefaults(suiteName: suite)!) { _ in false }
    }

    func client() throws -> Client {
        let client = try Client(location)
        clients.append(client)
        return client
    }

    func greetedClient() async throws -> Client {
        let client = try client()
        #expect(try await client.isWelcome())
        return client
    }

    func cleanup() {
        clients.forEach { $0.crash() }
        server.stop()
        tiling.cleanup()
        flow.cleanup()
        UserDefaults.standard.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: location.deletingLastPathComponent())
    }

    @MainActor
    final class Client {
        private let process = Process()
        private let input = Pipe()
        private let output = Pipe()
        private var lines: AsyncStream<String>.Iterator
        private var nextID = 0

        init(_ location: URL) throws {
            process.executableURL = URL(filePath: "/usr/bin/nc")
            process.arguments = ["-U", location.path]
            process.standardInput = input
            process.standardOutput = output
            lines = Self.lines(from: output.fileHandleForReading).makeAsyncIterator()
            // Momentum may close the connection while a test still writes.
            _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
            try process.run()
        }

        /// Off the main thread, where the server reads: a line longer than the pipe holds would block both.
        func send(_ text: String) async throws {
            let pipe = input.fileHandleForWriting
            try await Task.detached { try pipe.write(contentsOf: Data((text + "\n").utf8)) }.value
        }

        /// `FileHandle.bytes` reads every pipe on one blocking queue, so tests running together would wait on each other.
        private nonisolated static func lines(from pipe: FileHandle) -> AsyncStream<String> {
            AsyncStream { lines in
                let received = OSAllocatedUnfairLock(initialState: Data())
                pipe.readabilityHandler = { pipe in
                    let data = pipe.availableData
                    guard !data.isEmpty else { pipe.readabilityHandler = nil; lines.finish(); return }
                    received.withLock { received in
                        received.append(data)
                        while let end = received.firstIndex(of: UInt8(ascii: "\n")) {
                            lines.yield(String(decoding: received[..<end], as: UTF8.self))
                            received = Data(received[(end + 1)...])
                        }
                    }
                }
            }
        }

        /// The next line from Momentum, or nil once it closed the connection. Fails after 5 seconds.
        func next() async throws -> [String: Any]? {
            let watchdog = Task {
                try await Task.sleep(for: .seconds(5))
                Issue.record("Momentum neither answered nor disconnected")
                crash()
            }
            defer { watchdog.cancel() }
            var iterator = lines
            let line = await iterator.next(isolation: #isolation)
            lines = iterator
            return try line.flatMap { try JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
        }

        func request(_ method: String, _ params: [String: Any] = [:]) async throws -> [String: Any] {
            nextID += 1
            let data = try JSONSerialization.data(withJSONObject: ["id": nextID, "method": method, "params": params])
            try await send(String(decoding: data, as: UTF8.self))
            let reply = try #require(try await next())
            #expect(reply["id"] as? Int == nextID)
            return reply
        }

        func isWelcome() async throws -> Bool { try await request("hello", ["version": 1])["result"] != nil }

        func crash() { if process.isRunning { kill(process.processIdentifier, SIGKILL) } }
    }
}

private func code(_ reply: [String: Any]?) -> String? { (reply?["error"] as? [String: Any])?["code"] as? String }

/// Longer than the server waits before it sends a change.
private func pendingEvents() async throws { try await Task.sleep(for: .milliseconds(150)) }

/// Waits for something the server does on its own, such as noticing that a client is gone.
@MainActor
private func eventually(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<200 {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}

/// One at a time: all at once, they keep the main thread busy enough to delay other tests' short timers.
@MainActor
@Suite(.serialized, .timeLimit(.minutes(1)))
struct AutomationTests {
    @Test func helloReportsTheVersionAndMethods() async throws {
        let f = AutomationFixture(); defer { f.cleanup() }
        let reply = try await f.client().request("hello", ["version": 1])
        let result = try #require(reply["result"] as? [String: Any])
        #expect(result["version"] as? Int == 1)
        #expect(result["methods"] as? [String] == ["hello", "state", "subscribe", "switch-desktop", "previous-desktop", "next-desktop",
                                                        "send-to-desktop", "toggle-float", "move-divider", "rotate-split",
                                                        "toggle-scratchpad", "send-to-scratchpad", "retile", "toggle-tiling",
                                                        "toggle-keep-awake", "toggle-flow", "end-flow", "reserve", "outline"])
        #expect(f.questions == ["nc"])
    }

    @Test func nothingWorksBeforeHello() async throws {
        let f = AutomationFixture(); defer { f.cleanup() }
        let client = try f.client()
        #expect(code(try await client.request("state")) == "denied")
        #expect(code(try await client.request("hello", ["version": 2])) == "unsupported-version")
        #expect(code(try await client.request("hello")) == "unsupported-version")
        #expect(f.questions.isEmpty)
    }

    @Test func aDeniedAppIsDisconnectedAndNotAskedAboutAgain() async throws {
        let f = AutomationFixture(answers: [false]); defer { f.cleanup() }
        for _ in 0..<2 {
            let client = try f.client()
            #expect(code(try await client.request("hello", ["version": 1])) == "denied")
            #expect(try await client.next() == nil)
        }
        #expect(f.questions.count == 1)
        #expect(f.reopenedAccess().apps.map(\.isAllowed) == [false])
    }

    @Test func twoConnectionsFromOneAppShareOneQuestion() async throws {
        let f = AutomationFixture(); defer { f.cleanup() }
        let first = try f.client(), second = try f.client()
        async let a = first.isWelcome()
        async let b = second.isWelcome()
        #expect(try await a)
        #expect(try await b)
        #expect(f.questions.count == 1)
        #expect(f.reopenedAccess().apps == f.access.apps)
    }

    @Test func takingAccessAwayDisconnectsTheApp() async throws {
        let f = AutomationFixture(); defer { f.cleanup() }
        let client = try await f.greetedClient()
        f.access.setAllowed(false, for: f.access.apps[0])
        #expect(try await client.next() == nil)
        f.access.setAllowed(true, for: f.access.apps[0])
        let again = try await f.greetedClient()
        f.access.forget(f.access.apps[0])
        #expect(try await again.next() == nil)
        #expect(f.questions.count == 1)
    }

    @Test func malformedAndUnknownRequestsKeepTheConnection() async throws {
        let f = AutomationFixture(); defer { f.cleanup() }
        let client = try await f.greetedClient()
        try await client.send("not json")
        let reply = try #require(try await client.next())
        #expect(code(reply) == "invalid-request")
        #expect(code(try await client.request("scratchpad")) == "unsupported-method")
        #expect(code(try await client.request("switch-desktop", ["number": 10])) == "invalid-request")
        #expect(try await client.request("state")["result"] != nil)
    }

    @Test func anEndlessLineDisconnects() async throws {
        let f = AutomationFixture(); defer { f.cleanup() }
        let client = try await f.greetedClient()
        try? await client.send(String(repeating: "x", count: 100_000))
        #expect(try await client.next() == nil)
    }

    @Test func subscribersGetASnapshotThenOnlyChanges() async throws {
        let f = AutomationFixture(); defer { f.cleanup() }
        let client = try await f.greetedClient()
        let snapshot = try #require(try await client.request("subscribe")["result"] as? [String: Any])
        #expect(snapshot["tiling"] as? String == "active")
        let displays = try #require(snapshot["displays"] as? [[String: Any]])
        #expect(displays.map { $0["activeDesktop"] as? Int } == [1, 1])
        #expect(displays.map { $0["desktopCount"] as? Int } == [2, 2])

        f.manager.retile() // Changes nothing a client sees, so it sends no event.
        try await pendingEvents()
        f.tiling.display(1, space: 11)
        f.manager.retile()
        var event = try #require(try await client.next())
        #expect(event["event"] as? String == "state")
        var changed = try #require((event["data"] as? [String: Any])?["displays"] as? [[String: Any]])
        #expect(changed.map { $0["activeDesktop"] as? Int } == [2, 1])

        f.manager.isEnabled = false
        event = try #require(try await client.next())
        #expect((event["data"] as? [String: Any])?["tiling"] as? String == "paused")
        changed = try #require((event["data"] as? [String: Any])?["displays"] as? [[String: Any]])
        #expect(changed.count == 2)
    }

    @Test func theStateSaysWhichDesktopsHaveWindows() async throws {
        let f = AutomationFixture(); defer { f.cleanup() }
        func occupied(_ message: [String: Any]?) -> [Any]? {
            (message?["displays"] as? [[String: Any]])?.compactMap { $0["occupiedDesktops"] }
        }
        f.tiling.occupied = [11]
        let client = try await f.greetedClient()
        #expect(occupied(try await client.request("state")["result"] as? [String: Any]) as? [[Int]] == [[2], []])
        _ = try await client.request("subscribe")
        f.tiling.windows = [FakeTilingWindow(1, CGRect(x: 0, y: 30, width: 400, height: 300), space: 10)]
        f.manager.retile()
        #expect(occupied(try await client.next()?["data"] as? [String: Any]) as? [[Int]] == [[1, 2], []])
        f.tiling.occupied = nil
        #expect(occupied(try await client.request("state")["result"] as? [String: Any])?.allSatisfy { $0 is NSNull } == true)
    }

    @Test func theNearestDesktopsAndSendingAreCommandsToo() async throws {
        let f = AutomationFixture(); defer { f.cleanup() }
        f.tiling.oneDisplay(desktops: [10, 11, 12, 13], showing: 11)
        f.tiling.occupied = [10, 13]
        f.tiling.windows = [FakeTilingWindow(1, CGRect(x: 0, y: 30, width: 400, height: 300), space: 11)]
        f.tiling.focusedID = 1
        let client = try await f.greetedClient()
        #expect(try await client.request("next-desktop")["result"] != nil)
        #expect(try await client.request("previous-desktop")["result"] != nil)
        #expect(f.tiling.switchNumbers == [4, 1])
        #expect(try await client.request("send-to-desktop", ["number": 3])["result"] != nil)
        #expect(f.tiling.moves.last?.1 == 12 && f.tiling.switchNumbers == [4, 1])
        f.tiling.windows[0].space = 11
        // Sending works while tiling is paused, as its shortcut does.
        f.manager.isEnabled = false
        #expect(try await client.request("send-to-desktop", ["number": 1, "follow": true])["result"] != nil)
        #expect(f.tiling.moves.last?.1 == 10 && f.tiling.switchNumbers == [4, 1, 1])
        #expect(code(try await client.request("send-to-desktop", ["number": 0])) == "invalid-request")
        #expect(code(try await client.request("send-to-desktop")) == "invalid-request")
        f.tiling.windows[0].space = 11
        #expect(code(try await client.request("send-to-desktop", ["number": 5])) == "unavailable")
        f.tiling.switchResults = [.shortcutUnavailable]
        #expect(code(try await client.request("send-to-desktop", ["number": 4, "follow": true])) == "unavailable")
    }

    @Test func unknownStateIsAnExplicitNull() throws {
        let f = TilingFixture(); defer { f.cleanup() }
        f.display(1, space: 40, kind: .fullscreen)
        f.display(2)
        f.displayInventory = .init(topology: f.displayInventory.topology, desktops: [1: f.displayInventory.desktops[1]!])
        let data = try JSONEncoder().encode(f.manager(trusted: false).automationState)
        let state = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let displays = try #require(state["displays"] as? [[String: Any]])
        #expect(state["tiling"] as? String == "needs-permission")
        #expect(displays.map { $0["showing"] as? String } == ["fullscreen", "unknown"])
        #expect(displays[0]["activeDesktop"] is NSNull)
        #expect(displays[0]["desktopCount"] as? Int == 2)
        #expect(displays[1]["desktopCount"] is NSNull)
        #expect(displays[1]["firstDesktopNumber"] is NSNull)
    }

    @Test func desktopNumbersAreKnownOnlyForOneListOfDesktops() {
        let separate = TilingFixture(), shared = TilingFixture(shared: true)
        defer { separate.cleanup(); shared.cleanup() }
        #expect(separate.manager().automationState.displays.map(\.firstDesktopNumber) == [nil, nil])
        #expect(shared.manager().automationState.displays.map(\.firstDesktopNumber) == [1, 1])
    }

    @Test func switchingWaitsForTheResultAndIsNeverTakenForAKeyPress() async throws {
        let f = AutomationFixture(); defer { f.cleanup() }
        let client = try await f.greetedClient()
        #expect(try await client.request("switch-desktop", ["number": 2])["result"] != nil)
        #expect(f.tiling.switchPresses == [nil])
        f.tiling.switchResults = [.shortcutUnavailable]
        let reply = try await client.request("switch-desktop", ["number": 2])
        #expect(code(reply) == "unavailable")
        #expect(((reply["error"] as? [String: Any])?["message"] as? String)?.contains("Mission Control") == true)
        f.manager.perform(.switchToDesktop(2))
        await f.manager.desktopSwitchTask?.value
        #expect(f.tiling.switchPresses.last == KeyCombo(key: "2", modifiers: [.alt]))
    }

    /// With the same keys bound in Momentum and macOS, sending macOS's shortcut also fires Momentum's own,
    /// which takes over the switch.
    @Test func aSwitchTakenOverByMomentumsOwnShortcutIsStillWaitedFor() async throws {
        let f = TilingFixture(); defer { f.cleanup() }
        var environment = f.environment
        var manager: TilingManager!
        environment.switchDesktop = { number, pressed in
            if pressed == nil {
                manager.perform(.switchToDesktop(number))
                return .cancelled
            }
            try? await Task.sleep(for: .milliseconds(50))
            return .shortcutUnavailable
        }
        manager = TilingManager(configStore: f.config.store, environment: environment, initiallyTrusted: true)
        #expect(await manager.performForApp(.switchToDesktop(2))?.contains("Mission Control") == true)
    }

    @Test func aDesktopThatIsKnownNotToExistIsRefused() async throws {
        let f = AutomationFixture(); defer { f.cleanup() }
        f.tiling.displayInventory = TilingFixture(shared: true).displayInventory
        let client = try await f.greetedClient()
        #expect(code(try await client.request("switch-desktop", ["number": 3])) == "unavailable")
        #expect(f.tiling.switches == 0)
    }

    @Test func floatAndRetileUseTheTilingActions() async throws {
        let f = AutomationFixture(); defer { f.cleanup() }
        let window = FakeTilingWindow(1, CGRect(x: 0, y: 30, width: 400, height: 300), space: 10)
        f.tiling.windows = [window]
        f.tiling.focusedID = 1
        let client = try await f.greetedClient()
        let key = LayoutKey(displayID: 1, spaceID: 10)
        #expect(try await client.request("retile")["result"] != nil)
        #expect(f.manager.layoutState.trees[key]?.windows == [1])
        #expect(try await client.request("toggle-float")["result"] != nil)
        #expect(f.manager.layoutState.trees[key]?.windows ?? [] == [])
        #expect(try await client.request("toggle-float")["result"] != nil)
        f.tiling.windows.append(FakeTilingWindow(2, CGRect(x: 0, y: 30, width: 400, height: 300), space: 10))
        #expect(try await client.request("retile")["result"] != nil)
        let width = window.frame.width
        #expect(try await client.request("move-divider", ["direction": "right"])["result"] != nil)
        #expect(window.frame.width == width + 100)
        #expect(try await client.request("rotate-split")["result"] != nil)
        #expect(window.frame.width > width + 100)
        #expect(code(try await client.request("move-divider")) == "invalid-request")
        #expect(code(try await client.request("move-divider", ["direction": "north"])) == "invalid-request")
        f.manager.isEnabled = false
        #expect(code(try await client.request("toggle-float")) == "unavailable")
    }

    @Test func commandsNeedTilingPermissionsButStateDoesNot() async throws {
        let f = AutomationFixture(trusted: false); defer { f.cleanup() }
        let client = try await f.greetedClient()
        #expect(try await client.request("state")["result"] != nil)
        #expect(code(try await client.request("retile")) == "unavailable")
        #expect(code(try await client.request("switch-desktop", ["number": 1])) == "unavailable")
    }

    @Test func keepAwakeIsToggledAndEveryChangeIsReported() async throws {
        let f = AutomationFixture(trusted: false); defer { f.cleanup() }
        func isOn(_ message: [String: Any]?, _ key: String) -> Bool? { (message?[key] as? [String: Any])?["keepAwake"] as? Bool }
        let client = try await f.greetedClient(), watcher = try await f.greetedClient()
        #expect(isOn(try await watcher.request("subscribe"), "result") == false)
        #expect(try await client.request("toggle-keep-awake")["result"] != nil)
        #expect(f.awake.service.isActive && f.awake.service.remainingMinutes == 30)
        #expect(isOn(try await watcher.next(), "data") == true)
        #expect(isOn(try await client.request("state"), "result") == true)
        // The user stops it in the menu, and a timed one ends by itself.
        f.awake.service.stop()
        #expect(isOn(try await watcher.next(), "data") == false)
        #expect(try await client.request("toggle-keep-awake")["result"] != nil)
        #expect(isOn(try await watcher.next(), "data") == true)
        f.awake.time += 1800
        f.awake.scheduler.fireLatest()
        #expect(isOn(try await watcher.next(), "data") == false)
    }

    @Test func flowIsControlledAndEveryChangeIsReported() async throws {
        let f = AutomationFixture(trusted: false); defer { f.cleanup() }
        func flow(_ message: [String: Any]?, _ key: String = "data") throws -> [String: Any]? {
            let value = try #require((message?[key] as? [String: Any])?["flow"])
            return value as? [String: Any] // Explicitly null while Flow is inactive.
        }
        /// Seconds until the end the state names.
        func left(_ flow: [String: Any]?) -> Double? { (flow?["endsAt"] as? Double).map { ($0 - Date.now.timeIntervalSince1970).rounded() } }
        let client = try await f.greetedClient(), watcher = try await f.greetedClient()
        #expect(try flow(try await watcher.request("subscribe"), "result") == nil)

        #expect(try await client.request("toggle-flow")["result"] != nil)
        var event = try flow(try await watcher.next())
        #expect(event?["phase"] as? String == "session" && left(event) == 1500 && event?["pausedRemaining"] is NSNull)
        f.flow.time += 60
        #expect(try await client.request("toggle-flow")["result"] != nil)
        event = try flow(try await watcher.next())
        #expect(event?["phase"] as? String == "session" && event?["endsAt"] is NSNull && event?["pausedRemaining"] as? Int == 1440)
        #expect(try await client.request("toggle-flow")["result"] != nil)
        #expect(left(try flow(try await watcher.next())) == 1440)
        // The session ends by itself, and its break follows.
        f.flow.time += 1440
        f.flow.scheduler.fireLatest()
        event = try flow(try await watcher.next())
        #expect(event?["phase"] as? String == "break" && left(event) == 300)
        #expect(try await client.request("end-flow")["result"] != nil)
        #expect(try flow(try await watcher.next()) == nil)
        #expect(try await client.request("end-flow")["result"] != nil) // Nothing to end.
        #expect(!f.flow.flow.isActive)
    }

    @Test func aRunningFlowIsNoChangeByItself() async throws {
        let f = AutomationFixture(); defer { f.cleanup() }
        let watcher = try await f.greetedClient()
        f.flow.flow.start()
        _ = try await watcher.request("subscribe")
        f.flow.time += 60
        f.flow.scheduler.fireLatest() // The menu-bar label's next minute.
        f.awake.service.start()
        let event = try await watcher.next()
        #expect((event?["data"] as? [String: Any])?["keepAwake"] as? Bool == true)
    }

    @Test func tilingIsSwitchedOffAndOn() async throws {
        let f = AutomationFixture(); defer { f.cleanup() }
        func tiling(_ message: [String: Any]?) -> String? { (message?["data"] as? [String: Any])?["tiling"] as? String }
        let client = try await f.greetedClient(), watcher = try await f.greetedClient()
        _ = try await watcher.request("subscribe")
        #expect(try await client.request("toggle-tiling")["result"] != nil)
        #expect(!f.manager.isEnabled)
        #expect(tiling(try await watcher.next()) == "paused")
        #expect(code(try await client.request("retile")) == "unavailable")
        #expect(try await client.request("toggle-tiling")["result"] != nil)
        #expect(f.manager.isEnabled)
        #expect(tiling(try await watcher.next()) == "active")
    }

    @Test func tilingCannotBeSwitchedWithoutItsPermissions() async throws {
        let f = AutomationFixture(trusted: false); defer { f.cleanup() }
        let client = try await f.greetedClient()
        #expect(code(try await client.request("toggle-tiling")) == "unavailable")
        #expect(f.manager.isEnabled)
    }

    @Test func keepAwakeThatMacOSRefusesIsReported() async throws {
        let f = AutomationFixture(); defer { f.cleanup() }
        f.awake.client.failCreateAt = 1
        let client = try await f.greetedClient()
        let reply = try await client.request("toggle-keep-awake")
        #expect(code(reply) == "unavailable")
        #expect((reply["error"] as? [String: Any])?["message"] as? String == f.awake.service.error)
        #expect(!f.awake.service.isActive)
    }

    @Test func reservedSpaceKeepsPaddingAndIsFreedWhenTheAppCrashes() async throws {
        let f = AutomationFixture(); defer { f.cleanup() }
        let window = FakeTilingWindow(1, CGRect(x: 0, y: 30, width: 400, height: 300), space: 10)
        f.tiling.windows = [window]
        f.manager.retile()
        let unreserved = CGRect(x: 8, y: 28, width: 984, height: 764)
        #expect(window.frame == unreserved)
        let client = try await f.greetedClient()

        // The menu bar already takes 20 of these points, so only 6 more are kept free.
        #expect(try await client.request("reserve", ["display": 1, "edge": "top", "size": 26])["result"] != nil)
        #expect(window.frame == CGRect(x: 8, y: 34, width: 984, height: 758))
        #expect(try await client.request("reserve", ["display": 1, "edge": "top", "size": 0])["result"] != nil)
        #expect(window.frame == unreserved)

        #expect(try await client.request("reserve", ["display": 1, "edge": "bottom", "size": 40])["result"] != nil)
        #expect(window.frame == CGRect(x: 8, y: 28, width: 984, height: 724))
        try await pendingEvents() // One still on its way would free the space too.
        client.crash()
        #expect(await eventually { window.frame == unreserved })
    }

    @Test func animationsFinishInsideReservedSpace() async throws {
        let f = AutomationFixture(); defer { f.cleanup() }
        f.tiling.config.store.config.animationsEnabled = true
        f.tiling.provideLinks = true
        let window = FakeTilingWindow(1, CGRect(x: 0, y: 30, width: 400, height: 300), space: 10)
        f.tiling.windows = [window]
        let client = try await f.greetedClient()
        _ = try await client.request("reserve", ["display": 1, "edge": "top", "size": 60])
        var frames = 0
        while let tick = f.tiling.ticks[1], frames < 100 {
            frames += 1
            f.tiling.time += 0.02
            _ = tick()
        }
        // The 200 ms animation runs once. Comparing it with the unreserved space would restart it on every frame.
        #expect(frames <= 15)
        #expect(window.frame == CGRect(x: 8, y: 68, width: 984, height: 724))
    }

    @Test func appsShareAnEdgeAndADisconnectedDisplayForgetsItsReservation() async throws {
        let f = AutomationFixture(); defer { f.cleanup() }
        let window = FakeTilingWindow(1, CGRect(x: 1100, y: 30, width: 400, height: 300), space: 20)
        f.tiling.windows = [window]
        let first = try await f.greetedClient(), second = try await f.greetedClient()
        _ = try await first.request("reserve", ["display": 2, "edge": "left", "size": 30])
        _ = try await second.request("reserve", ["display": 2, "edge": "left", "size": 50])
        #expect(window.frame.minX == 1058)
        second.crash()
        #expect(await eventually { window.frame.minX == 1038 })

        let both = f.tiling.displayInventory
        f.tiling.displayInventory = .init(topology: .init(displays: [both.topology.displays[0]]), desktops: [1: both.desktops[1]!])
        f.manager.retile()
        try await pendingEvents()
        f.tiling.displayInventory = both
        f.manager.retile()
        #expect(window.frame.minX == 1008)
    }

    @Test func reservationsAreValidated() async throws {
        let f = AutomationFixture(); defer { f.cleanup() }
        let client = try await f.greetedClient()
        for params in [["display": 9, "edge": "top", "size": 26], ["display": 1, "edge": "middle", "size": 26],
                       ["display": 1, "edge": "top", "size": 201], ["display": 1, "edge": "top", "size": -1],
                       ["display": 1, "edge": "top"]] as [[String: Any]] {
            let line = try JSONSerialization.data(withJSONObject: ["id": 50, "method": "reserve", "params": params])
            try await client.send(String(decoding: line, as: UTF8.self))
            #expect(code(try await client.next()) == "invalid-request")
        }
    }

    @Test func anAppOutlinesTheFocusedWindowUntilItDisconnects() async throws {
        let f = AutomationFixture(); defer { f.cleanup() }
        f.tiling.windows = [FakeTilingWindow(1, CGRect(x: 0, y: 30, width: 400, height: 300), space: 10)]
        f.tiling.focusedID = 1
        f.manager.retile()
        let first = try await f.greetedClient(), second = try await f.greetedClient()
        #expect(try await first.request("outline", ["color": "#7aa2f7", "width": 2])["result"] != nil)
        #expect(f.manager.outline == OutlineStyle(color: 0x7aa2f7, width: 2))
        // The last app that asked has it, so the first one can't remove it.
        #expect(try await second.request("outline", ["color": "#FF0000", "width": 3])["result"] != nil)
        #expect(try await first.request("outline")["result"] != nil)
        #expect(f.manager.outline == OutlineStyle(color: 0xFF0000, width: 3))
        for bad: [String: Any] in [["color": "#7aa2f7"], ["width": 2], ["color": "red", "width": 2], ["color": "#7aa2f7", "width": 0],
                                   ["color": "#7aa2f7", "width": 9], ["color": "#+aa2f7", "width": 2]] {
            #expect(code(try await second.request("outline", bad)) == "invalid-request")
        }
        #expect(f.tiling.outlines.last??.style.width == 3)
        second.crash()
        #expect(await eventually { f.manager.outline == nil })
        #expect(f.tiling.outlines.last == .some(nil))
    }

    @Test func onlyThisUserCanReachTheSocketAndStoppingRemovesIt() throws {
        let f = AutomationFixture(); defer { f.cleanup() }
        let folder = f.location.deletingLastPathComponent().path
        #expect(try FileManager.default.attributesOfItem(atPath: folder)[.posixPermissions] as? Int == 0o700)
        #expect(FileManager.default.fileExists(atPath: f.location.path))
        f.server.stop()
        #expect(!FileManager.default.fileExists(atPath: f.location.path))
        f.server.start() // A socket left behind by a crash doesn't stop the next start.
        #expect(FileManager.default.fileExists(atPath: f.location.path))
    }
}
