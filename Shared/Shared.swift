import Foundation
import IOKit
import IOKit.ps

/// Uygulama ile widget'ın ortak kullandığı adlar.
enum Shared {
    static let appBundleID = "games.redzet.uyanik"
    static let widgetKind = "UyanikDurum"
    static let urlScheme = "uyanik"
    /// Kapak kapanınca ekranı söndürme ayarı. Kayıt yoksa açık sayılır.
    static let screenOffKey = "kapakKapaninEkraniSondur"
    /// Widget bağlantılarının bu Mac'teki widget'tan geldiğini gösteren rastgele anahtar.
    static let widgetTokenKey = "widgetAnahtari"
}

// MARK: - Güç durumu

/// IOPMrootDomain özelliklerini okur. Şifre gerektirmez; widget'ın kum havuzunda da çalışır.
enum PowerState {
    /// `pmset -a disablesleep 1` ile açılan ayar. Özellik yoksa nil döner.
    static func sleepDisabled() -> Bool? { rootDomainBool("SleepDisabled") }

    /// Kapak kapalıysa true.
    static func lidClosed() -> Bool? { rootDomainBool("AppleClamshellState") }

    private static func rootDomainBool(_ key: String) -> Bool? {
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard root != 0 else { return nil }
        defer { IOObjectRelease(root) }
        guard let value = IORegistryEntryCreateCFProperty(root, key as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() else { return nil }
        return (value as? NSNumber)?.boolValue
    }
}

// MARK: - Pil

struct BatteryInfo: Equatable, Sendable {
    var percent: Int
    var onAC: Bool
    var charging: Bool
    var minutesToEmpty: Int?

    var symbolName: String {
        if onAC { return "battery.100percent.bolt" }
        switch percent {
        case 88...: return "battery.100percent"
        case 63..<88: return "battery.75percent"
        case 38..<63: return "battery.50percent"
        case 13..<38: return "battery.25percent"
        default: return "battery.0percent"
        }
    }
}

enum BatteryReader {
    static func read() -> BatteryInfo? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [AnyObject] else { return nil }
        for source in sources {
            guard let description = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any],
                  (description[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType else { continue }
            let current = description[kIOPSCurrentCapacityKey] as? Int ?? 0
            let maximum = max(description[kIOPSMaxCapacityKey] as? Int ?? 100, 1)
            let onAC = (description[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
            let charging = description[kIOPSIsChargingKey] as? Bool ?? false
            let timeToEmpty = description[kIOPSTimeToEmptyKey] as? Int ?? -1
            return BatteryInfo(
                percent: Int((Double(current) / Double(maximum) * 100).rounded()),
                onAC: onAC,
                charging: charging,
                minutesToEmpty: (!onAC && timeToEmpty > 0) ? timeToEmpty : nil
            )
        }
        return nil
    }
}

// MARK: - Widget bağlantıları

/// Widget'a tıklanınca açılan `uyanik://` bağlantıları.
/// Ayarı değiştiren bağlantı anahtar taşır; anahtarı tutmayan bağlantı yalnız pencereyi açar.
/// Böylece bir web sayfası bağlantıyı açtırsa bile ayar değişmez.
enum WidgetLink {
    enum Action: Equatable {
        case showWindow
        case setAwake(Bool)
        case setScreenOff(Bool)
    }

    static func url(for action: Action, token: String?) -> URL {
        switch action {
        case .showWindow:
            return URL(string: "\(Shared.urlScheme)://pencere")!
        case .setAwake(let on):
            return settingURL(host: "kapak", on: on, token: token)
        case .setScreenOff(let on):
            return settingURL(host: "ekran", on: on, token: token)
        }
    }

    static func action(from url: URL, token: String?) -> Action? {
        guard url.scheme?.lowercased() == Shared.urlScheme,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        var query: [String: String] = [:]
        for item in components.queryItems ?? [] where query[item.name] == nil {
            query[item.name] = item.value ?? ""
        }
        guard let token, !token.isEmpty, query["anahtar"] == token,
              let value = query["ac"], value == "0" || value == "1" else { return .showWindow }
        switch components.host {
        case "kapak": return .setAwake(value == "1")
        case "ekran": return .setScreenOff(value == "1")
        default: return .showWindow
        }
    }

    private static func settingURL(host: String, on: Bool, token: String?) -> URL {
        guard let token, !token.isEmpty else { return url(for: .showWindow, token: nil) }
        var components = URLComponents()
        components.scheme = Shared.urlScheme
        components.host = host
        components.queryItems = [URLQueryItem(name: "ac", value: on ? "1" : "0"),
                                 URLQueryItem(name: "anahtar", value: token)]
        return components.url ?? url(for: .showWindow, token: nil)
    }
}

// MARK: - Widget'ın gösterdiği durum

struct WidgetSnapshot: Equatable, Sendable {
    var awake: Bool
    var screenOff: Bool
    var battery: BatteryInfo?
    var token: String?

    static let placeholder = WidgetSnapshot(
        awake: true, screenOff: true,
        battery: BatteryInfo(percent: 80, onAC: false, charging: false, minutesToEmpty: nil),
        token: nil)

    /// Widget uygulamanın tercihlerini kum havuzu istisnasıyla okur.
    static func read(defaults: UserDefaults?) -> WidgetSnapshot {
        WidgetSnapshot(
            awake: PowerState.sleepDisabled() ?? false,
            screenOff: defaults?.object(forKey: Shared.screenOffKey) as? Bool ?? true,
            battery: BatteryReader.read(),
            token: defaults?.string(forKey: Shared.widgetTokenKey))
    }
}
