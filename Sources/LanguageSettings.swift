import Foundation
import WidgetKit

/// Penceredeki dil seçimi. Değişince açık görünümler, menü çubuğu ve widget hemen yenilenir.
@MainActor
final class LanguageSettings: ObservableObject {
    static let shared = LanguageSettings()

    /// nil: Mac'in dili.
    @Published var choice: AppLanguage? {
        didSet {
            guard oldValue != choice else { return }
            if let choice {
                UserDefaults.standard.set(choice.rawValue, forKey: AppLanguage.key)
            } else {
                UserDefaults.standard.removeObject(forKey: AppLanguage.key)
            }
            AppLanguage.load(from: .standard)
            onChange?()
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    var onChange: (() -> Void)?

    private init() {
        choice = UserDefaults.standard.string(forKey: AppLanguage.key).flatMap(AppLanguage.init)
        AppLanguage.load(from: .standard)
    }
}
