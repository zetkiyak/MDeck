import Foundation

/// Arayüz dili. Seçim yoksa Mac'in dil listesindeki ilk desteklenen dil, hiçbiri yoksa İngilizce.
enum AppLanguage: String, CaseIterable {
    case english = "en", turkish = "tr", arabic = "ar", german = "de", spanish = "es", french = "fr", hindi = "hi"
    case italian = "it", japanese = "ja", korean = "ko", portuguese = "pt-BR", russian = "ru", chinese = "zh-Hans"

    /// Uygulamanın tercihi; widget da aynı kaydı okur. Değer yoksa sistem dili.
    static let key = "dil"
    static var current = AppLanguage.system

    static var system: AppLanguage { match(Locale.preferredLanguages) }

    static func match(_ preferred: [String]) -> AppLanguage {
        for tag in preferred {
            // Geleneksel Çince okuyana Basitleştirilmiş Çince verilmez.
            if tag.hasPrefix("zh") {
                if tag.contains("Hant") || tag.hasSuffix("TW") || tag.hasSuffix("HK") || tag.hasSuffix("MO") { continue }
                return .chinese
            }
            let code = tag.prefix { $0 != "-" && $0 != "_" }
            if let found = allCases.first(where: { $0.rawValue.prefix { $0 != "-" } == code }) { return found }
        }
        return .english
    }

    static func load(from defaults: UserDefaults?) {
        current = defaults?.string(forKey: key).flatMap(AppLanguage.init) ?? system
    }

    var isRightToLeft: Bool { self == .arabic }

    /// Dilin kendi dilindeki adı.
    var name: String {
        switch self {
        case .english: return "English"
        case .turkish: return "Türkçe"
        case .arabic: return "العربية"
        case .german: return "Deutsch"
        case .spanish: return "Español"
        case .french: return "Français"
        case .hindi: return "हिन्दी"
        case .italian: return "Italiano"
        case .japanese: return "日本語"
        case .korean: return "한국어"
        case .portuguese: return "Português (Brasil)"
        case .russian: return "Русский"
        case .chinese: return "简体中文"
        }
    }
}

/// Metnin içine yüzde olarak yazılacak sayı.
struct Pct {
    let value: Int
    init(_ value: Int) { self.value = value }
}

/// İngilizce metin anahtardır, çeviriler Localization/*.json içinde. {0}, {1} sırayla değişkenler.
/// "##" sonrası yalnız aynı İngilizce metnin iki anlamını ayırır, gösterilmez.
func t(_ key: String, _ arguments: Any...) -> String {
    var text = Translations.tables[AppLanguage.current.rawValue]?[key] ?? String(key.components(separatedBy: "##")[0])
    for (index, argument) in arguments.enumerated() {
        if let percent = argument as? Pct {
            text = text.replacingOccurrences(of: "{\(index):e}", with: TurkishPercent.to(percent.value))
                .replacingOccurrences(of: "{\(index):de}", with: TurkishPercent.at(percent.value))
                .replacingOccurrences(of: "{\(index)}", with: pct(percent.value))
        } else {
            text = text.replacingOccurrences(of: "{\(index)}", with: "\(argument)")
        }
    }
    return text
}

/// Dilin yazımına göre yüzde: 75%, %75, 75 %.
func pct(_ value: Int) -> String {
    switch AppLanguage.current {
    case .turkish: return "%\(value)"
    case .german, .spanish, .french, .russian: return "\(value)\u{00A0}%"
    case .arabic: return "\(value)٪"
    default: return "\(value)%"
    }
}

/// Türkçe yüzde ekleri: {0:e} %60'a, %75'e; {0:de} %10'da, %25'te.
enum TurkishPercent {
    static func to(_ value: Int) -> String { "%\(value)'\(suffix(value, ["e", "ye", "e", "e", "e", "ya", "ye", "e", "a"], ["a", "ye", "a", "a", "ye", "a", "e", "e", "a", "e"]))" }
    static func at(_ value: Int) -> String { "%\(value)'\(suffix(value, ["de", "de", "te", "te", "te", "da", "de", "de", "da"], ["da", "de", "da", "ta", "de", "ta", "te", "de", "da", "de"]))" }

    /// Birler 1–9; onlar 10–100.
    private static func suffix(_ value: Int, _ ones: [String], _ tens: [String]) -> String {
        let digit = value % 10
        if digit > 0 { return ones[digit - 1] }
        return (1...10).contains(value / 10) ? tens[value / 10 - 1] : "e"
    }
}
