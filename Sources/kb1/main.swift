import AppKit

@main
@MainActor
enum KB1Main {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        // Accessory policy keeps kb1 strictly in the menu bar with no Dock icon.
        app.setActivationPolicy(.accessory)
        app.run()
    }
}
