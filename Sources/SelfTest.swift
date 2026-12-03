import AppKit
import ServiceManagement
import SwiftUI

/// `MDeck --selftest <klasör>`: hiçbir ayara dokunmadan durumu okur,
/// widget bağlantılarını dener, panelin, pencerenin ve widget'ın açık ve koyu görünümünü PNG olarak kaydeder.
@MainActor
enum SelfTest {
    static func run(outputDirectory: String) {
        let model = PowerModel()
        model.readOnly = true
        model.loadNow()
        model.refreshLoginItem()
        let control = ControlModel()
        control.readOnly = true
        control.refresh()

        print("SleepDisabled (IORegistry): \(describe(PowerState.sleepDisabled()))")
        print("SleepDisabled (pmset): \(describe(SleepSetting.readDisabledFromPmset()))")
        print("Kapak kapalı: \(describe(PowerState.lidClosed()))")
        print("Harici ekran: \(DisplayControl.hasExternalDisplay() ? "var" : "yok")")
        print("Ekran uykuda: \(DisplayControl.mainDisplayAsleep ? "evet" : "hayır")")
        print("Pil: \(model.battery.map(Formatters.battery) ?? "yok")")
        print("Şifresiz kurulum: \(model.passwordless ? "var" : "yok")")
        print("Ekranı söndürme ayarı: \(model.screenOffOnLidClose ? "açık" : "kapalı")")
        print("Mac açılınca başlat: \(loginStatus())")
        let handler = NSWorkspace.shared.urlForApplication(toOpen: URL(string: "uyanik://pencere")!)
        print("uyanik:// bağlantısını açan: \(handler?.path ?? "yok")")
        let snapshot = WidgetSnapshot.read(defaults: UserDefaults.standard)
        print("Widget'ın göreceği: uyanık \(describe(snapshot.awake)), ekranı söndür \(describe(snapshot.screenOff)), "
              + "pil \(snapshot.battery.map { "%\($0.percent)" } ?? "yok"), anahtar \(snapshot.token == nil ? "yok" : "var")")
        linkTests()
        print("Yardımcı: \(control.helper)")
        print("\(control.fanSummary), aralık \(control.fanRange), en sıcak \(control.temperature?.hottest ?? -1)°C")
        print("Açık eski uygulamalar: \(control.rivals.isEmpty ? "yok" : control.rivals.joined(separator: ", "))")
        controlTests()

        let missing = Symbols.all.filter { NSImage(systemSymbolName: $0, accessibilityDescription: nil) == nil }
        print("Eksik simge: \(missing.isEmpty ? "yok" : missing.joined(separator: ", "))")

        control.loadSample()

        try? FileManager.default.createDirectory(atPath: outputDirectory, withIntermediateDirectories: true)
        let window = ContentView(model: model, control: control).background(Color(nsColor: .windowBackgroundColor))
        let fresh = ControlModel()
        fresh.readOnly = true
        fresh.readSensors()
        render(ContentView(model: model, control: fresh).background(Color(nsColor: .windowBackgroundColor)),
               appearance: .darkAqua, to: "\(outputDirectory)/pencere-kurulumsuz.png")
        let unlimited = ControlModel()
        unlimited.readOnly = true
        unlimited.loadSample(limit: 100)
        render(ContentView(model: model, control: unlimited).background(Color(nsColor: .windowBackgroundColor)),
               appearance: .darkAqua, to: "\(outputDirectory)/pencere-sinirsiz.png")
        let sliders = HStack(spacing: 20) {
            Image(nsImage: StatusIcon.make(on: true, lines: ["75°C", "4548rpm"]))
            Image(nsImage: StatusIcon.make(on: false, lines: []))
        }
        render(sliders.padding(10), appearance: .aqua, to: "\(outputDirectory)/menu-cubugu.png")
        for language in AppLanguage.allCases {
            AppLanguage.current = language
            let directory = "\(outputDirectory)/\(language.rawValue)"
            try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
            renderPanels(to: directory)
            render(ContentView(model: model, control: control).background(Color(nsColor: .windowBackgroundColor)),
                   appearance: .darkAqua, to: "\(directory)/pencere.png")
            render(widgetSheet().localizedLayout(), appearance: .darkAqua, to: "\(directory)/widget.png")
        }
        AppLanguage.load(from: .standard)
        render(window, appearance: .aqua, to: "\(outputDirectory)/pencere-acik.png")
        render(window, appearance: .darkAqua, to: "\(outputDirectory)/pencere-koyu.png")
        render(widgetSheet(), appearance: .darkAqua, to: "\(outputDirectory)/widget-koyu.png")
        render(widgetSheet(), appearance: .aqua, to: "\(outputDirectory)/widget-acik.png")
    }

    /// Menü çubuğu paneli: normal hali, her şey açıkken, boşaltırken ve kurulumdan önce.
    private static func renderPanels(to directory: String) {
        func panel(awake: Bool, _ percent: Int, onAC: Bool = true, paused: Bool = false, info: PanelInfo? = nil,
                   extras: Bool = false, autoOff: Int = 0, setup: (ControlModel) -> Void) -> some View {
            let power = PowerModel()
            power.readOnly = true
            power.loadSample(awake: awake, battery: BatteryInfo(percent: percent, onAC: onAC, charging: false,
                                                                minutesToEmpty: onAC ? nil : 310), paused: paused, autoOff: autoOff)
            let control = ControlModel()
            control.readOnly = true
            control.readSensors()
            setup(control)
            return PanelView(model: power, control: control, openInfo: info, showExtras: extras)
                .background(Color(nsColor: .windowBackgroundColor))
        }
        let sheet = HStack(alignment: .top, spacing: 16) {
            panel(awake: false, 100) { $0.loadSample(fan: .automatic, limit: 100) }
            panel(awake: true, 82) { $0.loadSample(fan: .manual) }
            panel(awake: true, 88, onAC: false) { $0.loadSample(fan: .full, action: .discharge) }
            panel(awake: false, 60, onAC: false) { _ in }
        }
        .padding(16)
        .background(Color(nsColor: .underPageBackgroundColor))
        let infos = HStack(alignment: .top, spacing: 16) {
            panel(awake: true, 99, info: .awake) { $0.loadSample(fan: .automatic) }
            panel(awake: true, 99, info: .screen, extras: true) { $0.loadSample(fan: .automatic, limit: 40) }
            panel(awake: false, 99, onAC: false, paused: true, info: .battery, extras: true) { $0.loadSample(fan: .automatic) }
            panel(awake: true, 99, info: .fan) { $0.loadSample(fan: .automatic) }
            panel(awake: true, 99, info: .charge) { $0.loadSample(fan: .automatic, limit: 60) }
        }
        .padding(16)
        .background(Color(nsColor: .underPageBackgroundColor))
        render(infos, appearance: .darkAqua, to: "\(directory)/panel-aciklamalar.png")
        let fold = HStack(alignment: .top, spacing: 16) {
            panel(awake: true, 94, onAC: false, autoOff: 25) { $0.loadSample(fan: .automatic) }
            panel(awake: true, 94, onAC: false, extras: true, autoOff: 25) { $0.loadSample(fan: .automatic) }
            panel(awake: true, 94, onAC: false, info: .lowBattery, extras: true) { $0.loadSample(fan: .automatic) }
        }
        .padding(16)
        .background(Color(nsColor: .underPageBackgroundColor))
        render(fold, appearance: .darkAqua, to: "\(directory)/panel-ek-ayarlar.png")
        render(sheet, appearance: .darkAqua, to: "\(directory)/panel-koyu.png")
        render(sheet, appearance: .aqua, to: "\(directory)/panel-acik.png")
    }

    private static func controlTests() {
        var failures: [String] = []
        func check(_ name: String, _ limit: Int, _ action: ChargeAction, _ percent: Int, plugged: Bool = true,
                   wasStopped: Bool = false, _ stop: Bool, _ cut: Bool, _ next: ChargeAction) {
            let settings = ControlSettings(chargeLimit: limit, chargeAction: action)
            let result = ChargeDecision.make(settings: settings, percent: percent, plugged: plugged, wasStopped: wasStopped)
            if result != ChargeDecision(stopCharging: stop, cutAdapter: cut, action: next) { failures.append(name) }
        }
        check("sınırın altında dolar", 75, .none, 60, false, false, .none)
        check("sınırda durur", 75, .none, 75, true, false, .none)
        check("sınırın üstünde durur", 75, .none, 100, true, false, .none)
        check("bir puan düşünce başlamaz", 75, .none, 74, wasStopped: true, true, false, .none)
        check("iki puan düşünce başlar", 75, .none, 73, wasStopped: true, false, false, .none)
        check("sınır yoksa hiç durmaz", 100, .none, 100, wasStopped: true, false, false, .none)
        check("boşaltırken adaptör kesilir", 75, .discharge, 80, true, true, .discharge)
        check("boşaltma sınırda biter", 75, .discharge, 75, true, false, .none)
        check("çıkarınca boşaltma biter", 75, .discharge, 80, plugged: false, true, false, .none)
        check("doldururken sınır yok sayılır", 75, .topUp, 90, wasStopped: true, false, false, .topUp)
        check("doldurma %100'de biter", 75, .topUp, 100, true, false, .none)
        check("çıkarınca doldurma biter", 75, .topUp, 90, plugged: false, true, false, .none)
        func rule(_ name: String, awake: Bool, paused: Bool, keep: Bool, battery: Bool, settled: Bool = true,
                  _ expected: BatteryRule.Step) {
            if BatteryRule.next(awake: awake, paused: paused, keepOnBattery: keep, onBattery: battery,
                                settled: settled) != expected { failures.append(name) }
        }
        rule("ayar açıkken pilde sürer", awake: true, paused: false, keep: true, battery: true, .none)
        rule("ayar kapalıyken pilde durur", awake: true, paused: false, keep: false, battery: true, .pause)
        rule("anlık pil okuması durdurmaz", awake: true, paused: false, keep: false, battery: true, settled: false, .none)
        rule("prizde durmaz", awake: true, paused: false, keep: false, battery: false, .none)
        rule("durunca pilde bekler", awake: false, paused: true, keep: false, battery: true, .none)
        rule("takınca sürer", awake: false, paused: true, keep: false, battery: false, .resume)
        rule("ayar açılınca sürer", awake: false, paused: true, keep: true, battery: true, .resume)
        rule("zaten açıksa işaret silinir", awake: true, paused: true, keep: false, battery: false, .clear)
        rule("kapalıyken kendiliğinden açılmaz", awake: false, paused: false, keep: false, battery: false, .none)
        let matches: [([String], AppLanguage)] = [
            (["tr-TR"], .turkish), (["en-TR", "tr"], .english), (["pt-PT"], .portuguese), (["zh-Hans-CN"], .chinese),
            (["zh-Hant-TW", "ja-JP"], .japanese), (["zh-Hant-TW"], .english), (["nl-NL", "de-DE"], .german), (["nl"], .english),
        ]
        for (preferred, expected) in matches where AppLanguage.match(preferred) != expected {
            failures.append("dil eşleşmesi: \(preferred)")
        }
        let to = [20: "%20'ye", 50: "%50'ye", 60: "%60'a", 75: "%75'e", 76: "%76'ya", 80: "%80'e", 90: "%90'a", 100: "%100'e"]
        for (value, text) in to where TurkishPercent.to(value) != text { failures.append("ek: \(text)") }
        let at = [10: "%10'da", 15: "%15'te", 20: "%20'de", 25: "%25'te", 30: "%30'da", 40: "%40'ta", 50: "%50'de"]
        for (value, text) in at where TurkishPercent.at(value) != text { failures.append("ek: \(text)") }
        if !ChargeAdvice.needsWarning(49) || ChargeAdvice.needsWarning(50) { failures.append("sınır uyarısı") }
        if ControlSettings(chargeLimit: 5).sanitized.chargeLimit != 20 { failures.append("sınır alt değeri") }
        if OverheatGuard.boost(active: false, hottest: 94) || !OverheatGuard.boost(active: false, hottest: 95)
            || !OverheatGuard.boost(active: true, hottest: 90) || OverheatGuard.boost(active: true, hottest: 84) {
            failures.append("ısınma koruması")
        }
        print("Şarj ve fan kararları: \(failures.isEmpty ? "hepsi geçti" : failures.joined(separator: "; "))")
    }

    private static func describe(_ value: Bool?) -> String {
        value.map { $0 ? "evet" : "hayır" } ?? "okunamadı"
    }

    private static func loginStatus() -> String {
        switch SMAppService.mainApp.status {
        case .enabled: return "açık"
        case .notRegistered: return "kayıtlı değil"
        case .requiresApproval: return "onay bekliyor"
        case .notFound: return "bulunamadı"
        @unknown default: return "bilinmiyor"
        }
    }

    /// Bağlantılar doğru anahtarla çözülmeli, yanlış ya da eksik anahtarla yalnız pencereyi açmalı.
    private static func linkTests() {
        let token = "deneme-anahtari"
        let actions: [WidgetLink.Action] = [.setAwake(true), .setAwake(false), .setScreenOff(true),
                                            .setScreenOff(false), .showWindow]
        var failures: [String] = []
        for action in actions {
            let url = WidgetLink.url(for: action, token: token)
            if WidgetLink.action(from: url, token: token) != action {
                failures.append("çözülmedi: \(url)")
            }
            guard action != .showWindow else { continue }
            if WidgetLink.action(from: url, token: "yanlis") != .showWindow {
                failures.append("yanlış anahtar kabul edildi: \(url)")
            }
            if WidgetLink.url(for: action, token: nil) != WidgetLink.url(for: .showWindow, token: nil) {
                failures.append("anahtarsız bağlantı ayar taşıyor: \(action)")
            }
        }
        if WidgetLink.action(from: URL(string: "https://ornek.com/kapak?ac=1")!, token: token) != nil {
            failures.append("başka şema kabul edildi")
        }
        if WidgetLink.action(from: URL(string: "uyanik://kapak?ac=1")!, token: token) != .showWindow {
            failures.append("anahtarsız ayar bağlantısı kabul edildi")
        }
        if WidgetLink.action(from: URL(string: "uyanik://kapak?ac=2&anahtar=\(token)")!, token: token) != .showWindow {
            failures.append("geçersiz değer kabul edildi")
        }
        print("Bağlantı denemeleri: \(failures.isEmpty ? "hepsi geçti" : failures.joined(separator: "; "))")
        print("  Örnek: \(WidgetLink.url(for: .setAwake(true), token: "…"))")
    }

    /// Masaüstündeki widget boyutlarına yakın bir sayfa: 162 ve 342 nokta genişlik, 16 nokta kenar boşluğu.
    private static func widgetSheet() -> some View {
        let battery = BatteryInfo(percent: 73, onAC: false, charging: false, minutesToEmpty: 310)
        let charger = BatteryInfo(percent: 100, onAC: true, charging: false, minutesToEmpty: nil)
        let on = WidgetSnapshot(awake: true, screenOff: true, battery: battery, token: "deneme")
        let onScreenStays = WidgetSnapshot(awake: true, screenOff: false, battery: battery, token: "deneme")
        let off = WidgetSnapshot(awake: false, screenOff: true, battery: charger, token: "deneme")
        return VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 18) {
                WidgetFrame(width: 162, awake: true) { UyanikSmallView(snapshot: on) }
                WidgetFrame(width: 162, awake: false) { UyanikSmallView(snapshot: off) }
            }
            WidgetFrame(width: 342, awake: true) { UyanikMediumView(snapshot: on) }
            WidgetFrame(width: 342, awake: true) { UyanikMediumView(snapshot: onScreenStays) }
            WidgetFrame(width: 342, awake: false) { UyanikMediumView(snapshot: off) }
        }
        .padding(20)
        .background(Color(nsColor: .underPageBackgroundColor))
    }

    private static func render<V: View>(_ root: V, appearance name: NSAppearance.Name, to path: String) {
        guard let appearance = NSAppearance(named: name) else { return }
        let view = NSHostingView(rootView: root)
        view.appearance = appearance
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 600),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = appearance
        window.contentView = view
        let size = view.fittingSize
        window.setContentSize(size)
        view.frame = NSRect(origin: .zero, size: size)
        view.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let data = rep.representation(using: .png, properties: [:]) else { return }
        do {
            try data.write(to: URL(fileURLWithPath: path))
            print("Görüntü: \(path) (\(Int(size.width))x\(Int(size.height)))")
        } catch {
            print("Görüntü yazılamadı: \(error.localizedDescription)")
        }
    }
}

/// Widget çerçevesinin benzeri: kenar boşluğu, arka plan ve yuvarlak köşe.
private struct WidgetFrame<Content: View>: View {
    let width: CGFloat
    let awake: Bool
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(16)
            .frame(width: width, height: 162)
            .background(UyanikWidgetBackground(awake: awake))
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}
