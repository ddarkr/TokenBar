import Foundation
import ServiceManagement

/// The bare executable has no main-app service identity to register.
@MainActor
enum AutostartService {
    nonisolated static var isAvailable: Bool { Bundle.main.bundleURL.pathExtension == "app" }

    nonisolated static func readEnabled() async -> Bool {
        await Task.detached(priority: .utility) {
            SMAppService.mainApp.status == .enabled
        }.value
    }

    @discardableResult
    static func setEnabled(_ enabled: Bool) -> Bool {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            return true
        } catch {
            return false
        }
    }
}
