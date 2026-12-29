import AppKit
import Foundation

struct ActiveAppInfo: Equatable {
    let bundleIdentifier: String?
    let name: String
}

/// Tracks the currently frontmost macOS application and remembers the most recent non-kb1 application.
@MainActor
final class ActiveAppMonitor {
    var onChange: ((ActiveAppInfo) -> Void)?

    private(set) var current: ActiveAppInfo
    private(set) var lastExternal: ActiveAppInfo?

    private var observer: NSObjectProtocol?
    private let selfBundleID: String?

    init() {
        self.selfBundleID = Bundle.main.bundleIdentifier
        let initialApp = NSWorkspace.shared.frontmostApplication
        let initial = ActiveAppInfo(
            bundleIdentifier: initialApp?.bundleIdentifier,
            name: initialApp?.localizedName ?? "未知应用"
        )
        self.current = initial
        if initial.bundleIdentifier != self.selfBundleID, initial.bundleIdentifier != nil {
            self.lastExternal = initial
        }

        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let bundleID = app?.bundleIdentifier
            let name = app?.localizedName ?? "未知应用"
            MainActor.assumeIsolated {
                self?.update(ActiveAppInfo(bundleIdentifier: bundleID, name: name))
            }
        }
    }

    private func update(_ info: ActiveAppInfo) {
        current = info
        if let bid = info.bundleIdentifier, bid != selfBundleID {
            lastExternal = info
        }
        onChange?(info)
    }

    func stop() {
        if let observer {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            self.observer = nil
        }
    }
}
