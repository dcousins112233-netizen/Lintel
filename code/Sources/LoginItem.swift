import Combine
import os
import ServiceManagement

/// Opens Lintel at login, using macOS's own list, so it can also be turned off in
/// System Settings > General > Login Items.
@MainActor
final class LoginItem: ObservableObject {
    @Published private(set) var isOn = false
    @Published private(set) var needsApproval = false
    @Published private(set) var problem: String?
    private static let log = Logger(subsystem: "local.lintel.island", category: "login")

    init() { refresh() }

    func refresh() {
        let status = SMAppService.mainApp.status
        isOn = status == .enabled || status == .requiresApproval
        needsApproval = status == .requiresApproval
    }

    func set(_ on: Bool) {
        problem = nil
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            problem = error.localizedDescription
        }
        refresh()
        Self.log.notice("asked for \(on, privacy: .public), on: \(self.isOn, privacy: .public), needs approval: \(self.needsApproval, privacy: .public), problem: \(self.problem ?? "none", privacy: .public)")
    }
}
