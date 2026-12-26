import AppKit

/// Hands files to Apple's own AirDrop window. Nothing is sent until a person is picked there.
@MainActor
final class AirDrop: NSObject, NSSharingServiceDelegate {
    static let shared = AirDrop()
    /// Kept until sending ends, because the system doesn't hold on to it.
    private var service: NSSharingService?

    /// Returns false if AirDrop can't take these files, for example when it's turned off by a profile.
    @discardableResult
    func send(_ urls: [URL]) -> Bool {
        guard !urls.isEmpty, let service = NSSharingService(named: .sendViaAirDrop), service.canPerform(withItems: urls) else {
            NSSound.beep()
            return false
        }
        service.delegate = self
        self.service = service
        // Lintel is never the front app, so without this the window could open behind others.
        NSApp.activate()
        service.perform(withItems: urls)
        return true
    }

    func sharingService(_ sharingService: NSSharingService, didShareItems items: [Any]) { service = nil }
    func sharingService(_ sharingService: NSSharingService, didFailToShareItems items: [Any], error: Error) { service = nil }
}
