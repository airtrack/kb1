import AppKit
import Foundation
import KB1Core

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem?
    private var lastRenderedActiveState: Bool?
    private let statusMenu = NSMenu()
    private var controller: AppController!
    private var configWindowController: ConfigWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        controller = AppController()
        controller.onStatusChanged = { [weak self] in
            self?.updateStatusItemAppearance()
        }

        setupStatusItem()
        updateStatusItemAppearance()
        // Intentionally do NOT open any window on launch.
    }

    func applicationWillTerminate(_ notification: Notification) {
        controller.shutdown()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    // MARK: - Menu Bar Item

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusMenu.delegate = self
        statusMenu.autoenablesItems = false
        item.menu = statusMenu
        self.statusItem = item
    }

    private func updateStatusItemAppearance() {
        guard let button = statusItem?.button else { return }
        let isActive = controller.config.interceptionEnabled && controller.connectionState.isConnected
        if lastRenderedActiveState != isActive {
            lastRenderedActiveState = isActive
            button.image = makeMenuBarIcon(active: isActive)
            button.image?.isTemplate = true
            button.alphaValue = isActive ? 1.0 : 0.55
        }
        button.toolTip = nil
    }

    /// Draws a crisp template icon depicting the FiiO KB1 silhouette (3 small keys + 1 rotary knob).
    private func makeMenuBarIcon(active: Bool) -> NSImage {
        let size = NSSize(width: 22, height: 18)
        let image = NSImage(size: size, flipped: false) { _ in
            NSColor.labelColor.setStroke()
            NSColor.labelColor.setFill()

            let body = NSBezierPath(roundedRect: NSRect(x: 1, y: 3, width: 20, height: 12), xRadius: 2.5, yRadius: 2.5)
            body.lineWidth = 1.3
            body.stroke()

            for i in 0..<3 {
                let keyRect = NSRect(x: 3.2 + CGFloat(i) * 3.4, y: 7.2, width: 2.4, height: 3.6)
                let key = NSBezierPath(roundedRect: keyRect, xRadius: 0.6, yRadius: 0.6)
                if active {
                    key.fill()
                } else {
                    key.lineWidth = 0.9
                    key.stroke()
                }
            }

            let knobRect = NSRect(x: 14.0, y: 6.0, width: 5.2, height: 6.0)
            let knob = NSBezierPath(ovalIn: knobRect)
            knob.lineWidth = 1.25
            knob.stroke()

            let dot = NSBezierPath(ovalIn: NSRect(x: 16.0, y: 8.4, width: 1.2, height: 1.2))
            dot.fill()

            return true
        }
        image.isTemplate = true
        return image
    }

    // MARK: - NSMenuDelegate

    func menuNeedsUpdate(_ menu: NSMenu) {
        controller.refreshPermissions()
        menu.removeAllItems()

        let statusTitle: String
        switch controller.connectionState {
        case .connected:
            statusTitle = "● FiiO KB1：\(controller.connectionState.statusText)"
        case .paused:
            statusTitle = "⏸ \(controller.connectionState.statusText)"
        case .permissionDenied, .exclusiveConflict, .error:
            statusTitle = "⚠ \(controller.connectionState.statusText)"
        case .disconnected:
            statusTitle = "○ \(controller.connectionState.statusText)"
        }
        let statusItem = NSMenuItem(title: statusTitle, action: nil, keyEquivalent: "")
        statusItem.isEnabled = false
        menu.addItem(statusItem)

        let targetApp = controller.effectiveTargetApp.name
        let profileItem = NSMenuItem(
            title: "当前配置：\(controller.activeProfileDisplayName)（\(targetApp)）",
            action: nil,
            keyEquivalent: ""
        )
        profileItem.isEnabled = false
        menu.addItem(profileItem)

        menu.addItem(.separator())

        let openConfig = NSMenuItem(
            title: "打开配置窗口…",
            action: #selector(openConfigWindow),
            keyEquivalent: ","
        )
        openConfig.target = self
        menu.addItem(openConfig)

        // Quick lighting submenu right from the menu bar
        let lightingMenuItem = NSMenuItem(title: "灯光快捷切换", action: nil, keyEquivalent: "")
        let lightingSubmenu = NSMenu()
        lightingSubmenu.autoenablesItems = false

        let lightOff = NSMenuItem(title: "关闭灯光", action: #selector(setLightOff), keyEquivalent: "")
        lightOff.target = self
        lightOff.isEnabled = controller.connectionState.isConnected
        lightingSubmenu.addItem(lightOff)

        let lightWhite = NSMenuItem(title: "冰川白 · 常亮", action: #selector(setLightGlacierWhite), keyEquivalent: "")
        lightWhite.target = self
        lightWhite.isEnabled = controller.connectionState.isConnected
        lightingSubmenu.addItem(lightWhite)

        let lightCyan = NSMenuItem(title: "天青蓝 · 呼吸", action: #selector(setLightCyanBreathing), keyEquivalent: "")
        lightCyan.target = self
        lightCyan.isEnabled = controller.connectionState.isConnected
        lightingSubmenu.addItem(lightCyan)

        let lightRainbow = NSMenuItem(title: "彩虹流光", action: #selector(setLightRainbow), keyEquivalent: "")
        lightRainbow.target = self
        lightRainbow.isEnabled = controller.connectionState.isConnected
        lightingSubmenu.addItem(lightRainbow)

        lightingMenuItem.submenu = lightingSubmenu
        menu.addItem(lightingMenuItem)

        menu.addItem(.separator())

        let toggleTitle = controller.config.interceptionEnabled ? "暂停接管（恢复键盘默认行为）" : "恢复接管"
        let toggleItem = NSMenuItem(title: toggleTitle, action: #selector(toggleInterception), keyEquivalent: "")
        toggleItem.target = self
        menu.addItem(toggleItem)

        let reconnectItem = NSMenuItem(title: "重新连接设备", action: #selector(reconnectDevice), keyEquivalent: "")
        reconnectItem.target = self
        menu.addItem(reconnectItem)

        if !controller.hasInputMonitoring || !controller.hasAccessibility {
            menu.addItem(.separator())
            if !controller.hasInputMonitoring {
                let item = NSMenuItem(
                    title: "⚠ 打开「输入监控」权限设置…",
                    action: #selector(openInputMonitoring),
                    keyEquivalent: ""
                )
                item.target = self
                menu.addItem(item)
            }
            if !controller.hasAccessibility {
                let item = NSMenuItem(
                    title: "⚠ 打开「辅助功能」权限设置…",
                    action: #selector(openAccessibility),
                    keyEquivalent: ""
                )
                item.target = self
                menu.addItem(item)
            }
        }

        menu.addItem(.separator())

        let revealConfig = NSMenuItem(
            title: "在 Finder 中显示配置文件",
            action: #selector(revealConfigInFinder),
            keyEquivalent: ""
        )
        revealConfig.target = self
        menu.addItem(revealConfig)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出 kb1", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    // MARK: - Actions

    @objc private func openConfigWindow() {
        if configWindowController == nil {
            configWindowController = ConfigWindowController(controller: controller)
        }
        configWindowController?.showAndFocus()
    }

    @objc private func setLightOff() {
        controller.applyQuickLighting(.off)
    }

    @objc private func setLightGlacierWhite() {
        controller.applyQuickLighting(LightingPreset(mode: .staticColor, color: .glacierWhite, brightness: 0.75))
    }

    @objc private func setLightCyanBreathing() {
        controller.applyQuickLighting(LightingPreset(mode: .breathing, color: .skyCyan, brightness: 0.85, speed: .medium))
    }

    @objc private func setLightRainbow() {
        controller.applyQuickLighting(LightingPreset(mode: .rainbowGradient, color: .skyCyan, brightness: 0.9, speed: .medium))
    }

    @objc private func toggleInterception() {
        controller.toggleInterception()
    }

    @objc private func reconnectDevice() {
        controller.reconnectDevice()
    }

    @objc private func openInputMonitoring() {
        PermissionService.requestInputMonitoring()
        PermissionService.openInputMonitoringSettings()
    }

    @objc private func openAccessibility() {
        PermissionService.requestAccessibilityPrompt()
        PermissionService.openAccessibilitySettings()
    }

    @objc private func revealConfigInFinder() {
        let url = KB1ConfigStore.defaultConfigURL()
        if !FileManager.default.fileExists(atPath: url.path) {
            controller.persistConfig()
        }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    @objc private func quitApp() {
        NSApplication.shared.terminate(nil)
    }
}
