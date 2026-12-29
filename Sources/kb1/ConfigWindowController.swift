import AppKit
import SwiftUI

@MainActor
final class ConfigWindowController: NSWindowController, NSWindowDelegate {
    private let controller: AppController

    init(controller: AppController) {
        self.controller = controller

        let hosting = NSHostingController(rootView: ConfigView(controller: controller))
        let window = NSWindow(contentViewController: hosting)
        window.title = "kb1"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.toolbarStyle = .unified
        window.isMovableByWindowBackground = true
        window.setContentSize(NSSize(width: 960, height: 700))
        window.minSize = NSSize(width: 820, height: 580)
        window.isReleasedWhenClosed = false
        window.center()

        super.init(window: window)
        window.delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func showAndFocus() {
        controller.refreshPermissions()
        controller.isConfigWindowVisible = true
        controller.startPermissionPollingIfNeeded()
        showWindow(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        controller.isRecordingShortcut = false
        controller.isConfigWindowVisible = false
        controller.stopPermissionPolling()
    }
}
