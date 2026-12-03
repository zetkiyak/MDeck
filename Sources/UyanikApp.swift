import AppKit
import SwiftUI

@main
struct UyanikMain {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        _ = LanguageSettings.shared
        let arguments = CommandLine.arguments
        if let index = arguments.firstIndex(of: "--selftest"), index + 1 < arguments.count {
            app.setActivationPolicy(.prohibited)
            SelfTest.run(outputDirectory: arguments[index + 1])
            return
        }
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let model = PowerModel()
    private let control = ControlModel()
    private var statusBar: StatusBarController?
    private var window: NSWindow?
    private var launched = false
    private var pendingURLs: [URL] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        let atLogin = Self.launchedAsLoginItem()
        statusBar = StatusBarController(
            model: model,
            control: control,
            showWindow: { [weak self] in self?.showWindow() },
            quit: { [weak self] in self?.quitFromMenu() }
        )
        model.onChange = { [weak self] in self?.statusBar?.updateIcon() }
        control.onChange = { [weak self] in self?.statusBar?.updateIcon() }
        LanguageSettings.shared.onChange = { [weak self] in
            // Eski dilde kalmış mesajlar silinsin.
            self?.model.message = nil
            self?.control.message = nil
            self?.statusBar?.updateIcon()
        }
        model.adapterCutByUs = { [weak control] in control?.cuttingAdapter ?? false }
        model.start()
        control.start()
        model.applyLaunchAtLoginPreference()
        launched = true
        appLog.notice("Uyanık açıldı\(atLogin ? " (oturum açılışında)" : "", privacy: .public)")
        if !pendingURLs.isEmpty {
            // Widget'a tıklanınca açıldıysa yalnız istenen iş yapılır.
            let urls = pendingURLs
            pendingURLs = []
            urls.forEach(handle)
        } else if !atLogin {
            showWindow()
        }
    }

    /// Masaüstündeki simgeye uygulama açıkken tıklanınca da pencere gelsin.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow()
        return false
    }

    /// Widget'tan gelen `uyanik://` bağlantıları.
    func application(_ application: NSApplication, open urls: [URL]) {
        guard launched else {
            pendingURLs.append(contentsOf: urls)
            return
        }
        urls.forEach(handle)
    }

    private func handle(_ url: URL) {
        guard let action = WidgetLink.action(from: url, token: model.widgetToken) else { return }
        appLog.notice("Widget bağlantısı: \(url.host ?? "?", privacy: .public)")
        switch action {
        case .showWindow:
            showWindow()
        case .setAwake(let on):
            model.setAwake(on)
        case .setScreenOff(let on):
            model.screenOffOnLidClose = on
        }
    }

    /// Oturum açılışında giriş öğesi olarak başladıysa pencere açılmaz, yalnız menü çubuğunda durur.
    private static func launchedAsLoginItem() -> Bool {
        let openApplication: AEEventID = 0x6F61_7070 // 'oapp'
        let propData: AEKeyword = 0x7072_6474 // 'prdt'
        let launchedAsLogInItem: OSType = 0x6C67_6974 // 'lgit'
        guard let event = NSAppleEventManager.shared().currentAppleEvent else { return false }
        return event.eventID == openApplication
            && event.paramDescriptor(forKeyword: propData)?.enumCodeValue == launchedAsLogInItem
    }

    func showWindow() {
        if window == nil {
            let controller = NSHostingController(rootView: ContentView(model: model, control: control))
            controller.sizingOptions = [.preferredContentSize]
            let newWindow = NSWindow(contentViewController: controller)
            newWindow.title = "MDeck"
            newWindow.styleMask = [.titled, .closable, .miniaturizable]
            newWindow.isReleasedWhenClosed = false
            newWindow.center()
            window = newWindow
        }
        model.refresh()
        model.refreshLoginItem()
        control.refresh()
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
        appLog.notice("Pencere gösterildi")
    }

    /// Menüden çıkarken ayar açıksa ne yapılacağını sorar.
    func quitFromMenu() {
        guard model.sleepDisabled == true else {
            NSApp.terminate(nil)
            return
        }
        let alert = NSAlert()
        alert.messageText = t("Stay awake is still on")
        alert.informativeText = t("Your Mac will keep staying awake with the lid closed after you quit, but the display won't be turned off. Turn it off before quitting?")
        alert.addButton(withTitle: t("Turn Off and Quit"))
        alert.addButton(withTitle: t("Leave On and Quit"))
        alert.addButton(withTitle: t("Cancel"))
        NSApp.activate()
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            model.setSleepDisabled(false) { succeeded in
                if succeeded { NSApp.terminate(nil) }
            }
        case .alertSecondButtonReturn:
            NSApp.terminate(nil)
        default:
            break
        }
    }
}
