import Foundation

/// Uygulama ile kök yetkili yardımcının ortak dili.
enum HelperInfo {
    static let label = "games.redzet.uyanik.yardimci"
    /// Yardımcının davranışı değişince artır; uygulama eski yardımcıyı görünce güncelleme ister.
    static let version = 3
    static let binaryPath = "/Library/PrivilegedHelperTools/\(label)"
    static let plistPath = "/Library/LaunchDaemons/\(label).plist"
    static let supportDirectory = "/Library/Application Support/\(label)"
}

@objc protocol HelperProtocol {
    func status(reply: @escaping (Data?) -> Void)
    func apply(_ settings: Data, reply: @escaping (Data?) -> Void)
}

enum FanMode: String, Codable, Sendable {
    case automatic, manual, full
}

enum ChargeAction: String, Codable, Sendable {
    case none
    /// Bir kez %100'e kadar doldur.
    case topUp
    /// Prizdeyken sınıra kadar pilden çalış.
    case discharge
}

struct ControlSettings: Codable, Equatable, Sendable {
    static let limitRange = 20...100

    var fanMode = FanMode.automatic
    var fanRPM = 4000
    /// 100: sınır yok.
    var chargeLimit = 100
    var chargeAction = ChargeAction.none

    var sanitized: ControlSettings {
        var copy = self
        copy.chargeLimit = min(max(chargeLimit, Self.limitRange.lowerBound), Self.limitRange.upperBound)
        copy.fanRPM = min(max(fanRPM, 0), 20_000)
        return copy
    }
}

struct HelperStatus: Codable, Equatable, Sendable {
    var version: Int
    var settings: ControlSettings
    var chargingStopped: Bool
    var adapterCut: Bool
    var overheatBoost: Bool
    var error: String?
}

/// Şarj kararı. Donanıma dokunmaz, bu yüzden `--selftest` ile denenebilir.
struct ChargeDecision: Equatable {
    var stopCharging: Bool
    var cutAdapter: Bool
    var action: ChargeAction

    /// Sınıra ulaşınca durur, pil bu kadar düşünce yeniden başlar; sürekli aç kapa olmasın.
    static let resumeGap = 2

    static func make(settings: ControlSettings, percent: Int, plugged: Bool, wasStopped: Bool) -> ChargeDecision {
        let limit = settings.chargeLimit
        var action = plugged ? settings.chargeAction : .none
        if action == .topUp, percent >= 100 { action = .none }
        if action == .discharge, percent <= limit { action = .none }
        switch action {
        case .topUp:
            return ChargeDecision(stopCharging: false, cutAdapter: false, action: action)
        case .discharge:
            return ChargeDecision(stopCharging: true, cutAdapter: true, action: action)
        case .none:
            let stop = limit < 100 && (percent >= limit || (wasStopped && percent > limit - resumeGap))
            return ChargeDecision(stopCharging: stop, cutAdapter: false, action: action)
        }
    }
}

/// Elle ayarda Mac çok ısınırsa fan tam güce çıkar, serinleyince elle ayara döner.
enum OverheatGuard {
    static func boost(active: Bool, hottest: Int) -> Bool {
        hottest >= (active ? 85 : 95)
    }
}
