import AppKit
import SwiftUI

/// Menü çubuğundaki MDeck simgesi ve tıklayınca açılan panel.
@MainActor
final class StatusBarController: NSObject, NSPopoverDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let popover = NSPopover()
    private let model: PowerModel
    private let control: ControlModel
    private var drawnIcon: [String] = []
    private var monitors: [Any] = []
    private var spaceObserver: NSObjectProtocol?

    init(model: PowerModel, control: ControlModel, showWindow: @escaping () -> Void, quit: @escaping () -> Void) {
        self.model = model
        self.control = control
        super.init()
        let panel = PanelView(model: model, control: control,
                              showWindow: { [weak self] in self?.close(); showWindow() },
                              quit: { [weak self] in self?.close(); quit() })
        let host = NSHostingController(rootView: panel)
        host.sizingOptions = [.preferredContentSize]
        popover.contentViewController = host
        // Kapanmayı kendimiz yönetiyoruz: "transient" iken simgeye ikinci tıklama paneli kapatıp yeniden açar.
        popover.behavior = .applicationDefined
        popover.delegate = self
        statusItem.button?.target = self
        statusItem.button?.action = #selector(togglePanel)
        statusItem.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
        updateIcon()
    }

    func updateIcon() {
        guard let button = statusItem.button else { return }
        let on = model.sleepDisabled == true
        var lines: [String] = []
        if control.showInMenuBar, let temperature = control.temperature, let rpm = control.averageRPM {
            lines = ["\(temperature.average)°C", "\(rpm)rpm"]
        }
        // Sayılar birkaç saniyede bir gelir; değişmediyse yeniden çizme.
        if drawnIcon != [AppLanguage.current.rawValue, String(on)] + lines {
            drawnIcon = [AppLanguage.current.rawValue, String(on)] + lines
            button.image = StatusIcon.make(on: on, lines: lines)
        }
        button.appearsDisabled = model.sleepDisabled == nil || model.busy
        button.toolTip = Formatters.stateLine(model.sleepDisabled) + "\n" + control.fanSummary
    }

    @objc private func togglePanel() {
        if popover.isShown { close() } else { open() }
    }

    private func open() {
        guard let button = statusItem.button else { return }
        model.refresh()
        control.refresh()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
        watchForClose()
    }

    private func close() {
        popover.performClose(nil)
    }

    /// Dışarı tıklama, Esc ve masaüstü değişimi paneli kapatır.
    private func watchForClose() {
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown]
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: clicks, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }) { monitors.append(monitor) }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown], handler: { [weak self] event in
            let handled = MainActor.assumeIsolated { () -> Bool in
                guard let self else { return false }
                let panel = self.popover.contentViewController?.view.window
                if event.type == .keyDown {
                    guard event.keyCode == 53, event.window === panel else { return false }
                    self.close()
                    return true
                }
                if event.window !== panel, event.window !== self.statusItem.button?.window { self.close() }
                return false
            }
            return handled ? nil : event
        }) { monitors.append(monitor) }
        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }
    }

    func popoverWillClose(_ notification: Notification) {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        if let spaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(spaceObserver) }
        spaceObserver = nil
    }
}

enum StatusIcon {
    /// MDeck logosu ve istenirse yanında iki satır: sıcaklık ve fan hızı.
    static func make(on: Bool, lines: [String]) -> NSImage {
        let description = (on ? t("Stay awake on") : t("Stay awake off")) + lines.map { ", \($0)" }.joined()
        let logo = logo(on: on)
        guard !lines.isEmpty else {
            logo.accessibilityDescription = description
            return logo
        }
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .medium),
            .foregroundColor: NSColor.black,
        ]
        let texts = lines.map { NSAttributedString(string: $0, attributes: attributes) }
        // Genişlik sayıyla oynamasın diye en geniş değere göre ayrılır.
        let width = ceil(NSAttributedString(string: "8888rpm", attributes: attributes).size().width)
        let height: CGFloat = 22
        let image = NSImage(size: NSSize(width: logo.size.width + 4 + width, height: height), flipped: false) { _ in
            logo.draw(in: NSRect(x: 0, y: (height - logo.size.height) / 2, width: logo.size.width, height: logo.size.height))
            for (index, text) in texts.enumerated() {
                let x = logo.size.width + 4 + (width - text.size().width) / 2
                text.draw(at: NSPoint(x: x, y: index == 0 ? 10.5 : 0.5))
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = description
        return image
    }

    /// Uygulama simgesindeki gösterge yayı ve M (ölçüler Scripts/make_icon.swift'ten), tek renk.
    /// Açıkken yayın dolu kısmı parlar, kapalıyken yalnız soluk iz kalır.
    private static func logo(on: Bool) -> NSImage {
        let scale: CGFloat = 0.029
        let image = NSImage(size: NSSize(width: 20, height: 16), flipped: false) { _ in
            let center = NSPoint(x: 10, y: 6.2)
            func arc(to end: CGFloat, alpha: CGFloat) {
                let path = NSBezierPath()
                path.appendArc(withCenter: center, radius: 290 * scale, startAngle: 215, endAngle: end, clockwise: true)
                path.lineWidth = 2
                path.lineCapStyle = .round
                NSColor.black.withAlphaComponent(alpha).setStroke()
                path.stroke()
            }
            arc(to: -35, alpha: 0.35)
            if on { arc(to: 30, alpha: 1) }

            let letter = NSBezierPath()
            let points: [(CGFloat, CGFloat)] = [(-110, -100), (-110, 104), (0, -14), (110, 104), (110, -100)]
            for (index, point) in points.enumerated() {
                let target = NSPoint(x: center.x + point.0 * scale * 1.15, y: center.y + point.1 * scale * 1.15)
                if index == 0 { letter.move(to: target) } else { letter.line(to: target) }
            }
            letter.lineWidth = 1.9
            letter.lineCapStyle = .round
            letter.lineJoinStyle = .round
            NSColor.black.setStroke()
            letter.stroke()
            return true
        }
        image.isTemplate = true
        return image
    }
}
