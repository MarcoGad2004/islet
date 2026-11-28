import AppKit
import SwiftUI

@MainActor
final class SettingsWindowController {
    private var window: NSWindow?
    private var closeObserver: NSObjectProtocol?
    var runSetup: (() -> Void)?
    private let face: FaceUnlockCoordinator
    private let levels: LevelsController
    private let media: MediaMonitor
    private let focus: FocusMonitor
    private let wifi: WiFiController
    private let earbuds: EarbudsList

    init(face: FaceUnlockCoordinator, levels: LevelsController, media: MediaMonitor, focus: FocusMonitor, wifi: WiFiController,
         earbuds: EarbudsList) {
        self.face = face; self.levels = levels; self.media = media; self.focus = focus; self.wifi = wifi
        self.earbuds = earbuds
    }

    /// Opens Settings, on `page` when given (else the page it was left on).
    func show(page: SettingsPage? = nil) {
        if let page { UserDefaults.standard.set(page.rawValue, forKey: SettingsPage.storageKey) }
        if window == nil {
            let host = NSHostingController(rootView: SettingsView(face: face, levels: levels, media: media, focus: focus, wifi: wifi, earbuds: earbuds,
                                                                  runSetup: { [weak self] in self?.runSetup?() },
                                                                  setTitle: { [weak self] t in DispatchQueue.main.async { self?.window?.title = t } }))
            let w = NSWindow(contentViewController: host)
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            w.toolbarStyle = .unified
            w.setContentSize(NSSize(width: 720, height: 520))
            w.isReleasedWhenClosed = false
            if !w.setFrameUsingName("IsletSettings") { w.center() }
            w.setFrameAutosaveName("IsletSettings")
            window = w
            // Closing the window must not leave Test recognition or an enrolment holding the camera.
            closeObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.face.stopTest()
                    self?.earbuds.cancelAdding()
                    if self?.face.isEnrolling == true { self?.face.cancelEnrolment() }
                    // Let go of the window and its SwiftUI tree: a closed Settings must not keep refreshing permissions
                    // on every app activation. The page and frame are remembered, so it opens as it was.
                    DispatchQueue.main.async {
                        guard let self, let w = self.window, !w.isVisible else { return }
                        w.contentViewController = nil
                        self.window = nil
                        if let o = self.closeObserver { NotificationCenter.default.removeObserver(o); self.closeObserver = nil }
                    }
                }
            }
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}
