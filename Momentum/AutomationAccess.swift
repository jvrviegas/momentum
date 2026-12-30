import AppKit
import Observation
import Security

/// Which apps may control Momentum. An app is recognized by its code signature, never by the name it gives.
@Observable final class AutomationAccess {
    struct App: Codable, Identifiable, Equatable, Sendable {
        let name: String
        let path: String
        /// The code requirement that only this app meets. An unsigned app's changes with every build.
        let requirement: String
        var isAllowed = false

        var id: String { requirement }
    }

    private(set) var apps: [App] {
        didSet {
            defaults.set(try? JSONEncoder().encode(apps), forKey: Self.key)
            onChange?()
        }
    }

    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let ask: (App) async -> Bool
    @ObservationIgnored private var question: Task<App, Never>?
    private static let key = "automation.apps"

    init(defaults: UserDefaults = .standard, ask: @escaping (App) async -> Bool = AutomationAccess.askInAlert) {
        self.defaults = defaults
        self.ask = ask
        apps = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([App].self, from: $0) } ?? []
    }

    /// The app behind a connection, asking about one that isn't known yet. Nil when its signature isn't valid.
    func app(for token: audit_token_t) async -> App? {
        guard let app = await Self.identify(token) else { return nil }
        // One question at a time. The answer to an earlier one may be about this app too.
        while let question { _ = await question.value }
        if let known = known(app) { return known }
        let task = Task {
            var answered = app
            answered.isAllowed = await ask(app)
            apps.append(answered)
            // Cleared before the task ends, so nobody who waited for it finds it still open.
            question = nil
            return answered
        }
        question = task
        return await task.value
    }

    func isAllowed(_ app: App) -> Bool { known(app)?.isAllowed == true }

    func setAllowed(_ isAllowed: Bool, for app: App) {
        guard let index = apps.firstIndex(where: { $0.id == app.id }) else { return }
        apps[index].isAllowed = isAllowed
    }

    /// Momentum asks again the next time this app connects.
    func forget(_ app: App) {
        apps.removeAll { $0.id == app.id }
    }

    private func known(_ app: App) -> App? { apps.first { $0.id == app.id } }

    /// Checking a signature reads the app from disk, so it runs off the main thread.
    @concurrent private nonisolated static func identify(_ token: audit_token_t) async -> App? {
        let data = withUnsafeBytes(of: token) { Data($0) }
        var code: SecCode?, onDisk: SecStaticCode?, requirement: SecRequirement?, text: CFString?, path: CFURL?
        // An app writes its own designated requirement, so it only counts if the app meets it.
        guard SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributeAudit: data] as CFDictionary, [], &code) == errSecSuccess,
              let code, SecCodeCopyStaticCode(code, [], &onDisk) == errSecSuccess, let onDisk,
              SecCodeCopyDesignatedRequirement(onDisk, [], &requirement) == errSecSuccess, let requirement,
              SecCodeCheckValidity(code, [], requirement) == errSecSuccess,
              SecRequirementCopyString(requirement, [], &text) == errSecSuccess, let text,
              SecCodeCopyPath(onDisk, [], &path) == errSecSuccess, let url = path as URL? else { return nil }
        return App(name: InstalledApp.displayName(at: url), path: url.path, requirement: text as String)
    }

    static func askInAlert(_ app: App) async -> Bool {
        await withCheckedContinuation { continuation in
            // Started from the run loop, not from the main queue, so tiling keeps running while the alert is open.
            RunLoop.main.perform {
                MainActor.assumeIsolated {
                    let alert = NSAlert()
                    alert.messageText = "Allow “\(app.name)” to control Momentum?"
                    alert.informativeText = """
                        It could see your displays and Desktops, switch Desktops, float and retile windows, turn Keep \
                        Awake on and off, and keep space free at the edge of a display. You can change this in Settings.

                        \(app.path)
                        """
                    // Return does nothing, so typing when the alert appears can't allow an app.
                    alert.addButton(withTitle: "Allow").keyEquivalent = ""
                    alert.addButton(withTitle: "Don’t Allow").keyEquivalent = "\u{1b}"
                    NSApp.activate()
                    continuation.resume(returning: alert.runModal() == .alertFirstButtonReturn)
                }
            }
        }
    }
}
