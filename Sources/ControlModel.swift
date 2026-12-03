import AppKit
import Foundation

/// Şarj sınırı önerisi. Pil %60'ın üstünde beklerken daha hızlı yaşlanır (Keil 2016 ve sonraki ölçümler);
/// %50'nin altı belirgin bir fayda getirmeden kullanım süresini kısaltır.
enum ChargeAdvice {
    static let healthy = 50...80
    static let best = 60
    /// Yeni kurulumda ve saklanmış sınır yokken kullanılan değer.
    static let initial = 80
    static var warning: String {
        t("50% to 80% is better for battery health. We recommend 60%.")
    }

    static func needsWarning(_ limit: Int) -> Bool { limit < healthy.lowerBound }
}

/// Fan ve şarj: ölçümleri kendisi okur, değişiklikleri kök yetkili yardımcıya yaptırır.
@MainActor
final class ControlModel: ObservableObject {
    enum HelperState: Equatable {
        case missing, outdated, unreachable, ready
    }

    @Published private(set) var fans: [FanReading] = []
    @Published private(set) var temperature: TemperatureReading?
    @Published private(set) var status: HelperStatus?
    @Published private(set) var helper = HelperState.missing
    @Published private(set) var settings = ControlSettings()
    @Published private(set) var rivals: [String] = []
    @Published private(set) var busy = false
    @Published var message: String? { didSet { onChange?() } }
    @Published var showInMenuBar: Bool {
        didSet {
            guard !readOnly else { return }
            UserDefaults.standard.set(showInMenuBar, forKey: Self.menuBarKey)
            onChange?()
        }
    }

    var onChange: (() -> Void)?
    var readOnly = false

    /// Kaydırıcının aralığı; %100 "sınır yok" demek, onu anahtar yapar.
    static let sliderRange = Double(ControlSettings.limitRange.lowerBound)...99

    private static let menuBarKey = "menuCubugundaSicaklik"
    private static let savedLimitKey = "saklananSarjSiniri"
    private let smc = SMC()
    private var connection: NSXPCConnection?
    private var timer: Timer?
    /// Gönderilen son değişikliğin numarası; eski bir yanıt yeni ayarın üstüne yazmasın.
    private var generation = 0
    private var pending = 0

    init() {
        showInMenuBar = UserDefaults.standard.object(forKey: Self.menuBarKey) as? Bool ?? true
    }

    func start() {
        refresh()
        let timer = Timer(timeInterval: 4, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    var ready: Bool { helper == .ready && !busy }

    /// Pil sınıra boşaltılırken kablo takılıdır ama macOS pilde olduğunu söyler.
    var cuttingAdapter: Bool { settings.chargeAction == .discharge || status?.adapterCut == true }

    var fanRange: ClosedRange<Int> {
        guard let minimum = fans.map(\.minimum).min(), let maximum = fans.map(\.maximum).max(),
              minimum < maximum else { return 2300...6800 }
        return minimum...maximum
    }

    var averageRPM: Int? {
        fans.isEmpty ? nil : fans.map(\.rpm).reduce(0, +) / fans.count
    }

    func refresh() {
        readSensors()
        rivals = OldApps.running()
        guard FileManager.default.fileExists(atPath: HelperInfo.plistPath) else {
            status = nil
            helper = .missing
            onChange?()
            return
        }
        guard !readOnly, !busy else { return }
        let sent = generation
        proxy { [weak self] in self?.received(nil, generation: sent) }?.status { data in
            Task { @MainActor [weak self] in self?.received(data, generation: sent) }
        }
    }

    func readSensors() {
        let fans = (try? smc?.fans()) ?? []
        let temperature = smc?.temperature()
        if self.fans != fans { self.fans = fans }
        if self.temperature != temperature { self.temperature = temperature }
        onChange?()
    }

    // MARK: Ayar değiştirme

    func setFan(_ mode: FanMode, rpm: Int? = nil) {
        var new = settings
        new.fanMode = mode
        if let rpm { new.fanRPM = rpm }
        send(new)
    }

    /// Elle ayara geçince fan o anki hızından devam eder; duruyorsa en düşük hızından başlar.
    func selectFan(_ mode: FanMode) {
        guard mode != settings.fanMode else { return }
        guard mode == .manual, settings.fanMode == .automatic else { return setFan(mode) }
        let next = ((averageRPM ?? settings.fanRPM) / 100 + 1) * 100
        setFan(.manual, rpm: min(max(next, fanRange.lowerBound), fanRange.upperBound))
    }

    func setLimit(_ percent: Int) {
        var new = settings
        new.chargeLimit = percent
        send(new)
    }

    var limitOn: Bool { settings.chargeLimit < 100 }

    /// Kapatınca sınır kalkar ve süren işlem biter; seçili yüzde saklanır, açınca geri gelir.
    func setLimitOn(_ on: Bool) {
        guard !readOnly, helper == .ready, on != limitOn else { return }
        var new = settings
        if on {
            let saved = UserDefaults.standard.integer(forKey: Self.savedLimitKey)
            new.chargeLimit = Self.sliderRange.contains(Double(saved)) ? saved : ChargeAdvice.initial
        } else {
            UserDefaults.standard.set(settings.chargeLimit, forKey: Self.savedLimitKey)
            new.chargeLimit = 100
        }
        new.chargeAction = .none
        send(new)
    }

    func toggle(_ action: ChargeAction) {
        var new = settings
        new.chargeAction = new.chargeAction == action ? .none : action
        send(new)
    }

    private func send(_ new: ControlSettings) {
        guard !readOnly, helper == .ready, let data = try? JSONEncoder().encode(new.sanitized) else { return }
        settings = new.sanitized
        message = nil
        generation += 1
        pending += 1
        let sent = generation
        proxy { [weak self] in
            self?.pending -= 1
            self?.received(nil, generation: sent)
        }?.apply(data) { data in
            Task { @MainActor [weak self] in
                self?.pending -= 1
                self?.received(data, generation: sent)
            }
        }
    }

    private func received(_ data: Data?, generation: Int) {
        guard generation == self.generation, pending == 0 else { return }
        if let data, let status = try? JSONDecoder().decode(HelperStatus.self, from: data) {
            if self.status != status { self.status = status }
            if settings != status.settings { settings = status.settings }
            helper = status.version == HelperInfo.version ? .ready : .outdated
        } else {
            status = nil
            helper = .unreachable
        }
        onChange?()
    }

    private func proxy(onError: @escaping @MainActor () -> Void) -> HelperProtocol? {
        if connection == nil {
            let new = NSXPCConnection(machServiceName: HelperInfo.label, options: .privileged)
            new.remoteObjectInterface = NSXPCInterface(with: HelperProtocol.self)
            new.invalidationHandler = { [weak self, weak new] in
                Task { @MainActor in
                    guard let self, self.connection === new else { return }
                    self.connection = nil
                }
            }
            new.resume()
            connection = new
        }
        return connection?.remoteObjectProxyWithErrorHandler { error in
            appLog.error("Yardımcı: \(error.localizedDescription, privacy: .public)")
            Task { @MainActor in onError() }
        } as? HelperProtocol
    }

    // MARK: Yardımcıyı kurma ve kaldırma

    func installHelper() {
        guard let source = Bundle.main.url(forAuxiliaryExecutable: "MDeckHelper")?.path,
              !source.contains("'") else {
            message = t("The helper is missing from the app.")
            return
        }
        let firstTime = !FileManager.default.fileExists(atPath: HelperInfo.supportDirectory)
        runAdmin(HelperInstaller.installScript(source: source, uid: getuid()),
                 prompt: t("MDeck will install its helper for fan and charge control."),
                 success: t("Fan and charge control installed.")) { [weak self] in
            // Şarj sınırı ilk kurulumda açık gelir; AlDente'de sınır varsa o devralınır.
            if firstTime { self?.startLimit(alDente: OldApps.alDenteLimit()) }
        }
    }

    func removeHelper() {
        runAdmin(HelperInstaller.uninstallScript,
                 prompt: t("MDeck will remove its helper and return fan and charging to macOS."),
                 success: t("Helper removed. macOS controls the fan and charging.")) {}
    }

    private func startLimit(alDente: Int?) {
        Task { @MainActor in
            for _ in 0..<20 where helper != .ready {
                refresh()
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
            guard helper == .ready, settings.chargeLimit == 100 else { return }
            let alDente = alDente.flatMap { $0 < 100 ? $0 : nil }
            let limit = alDente ?? ChargeAdvice.initial
            setLimit(limit)
            message = alDente == nil ? t("Installed. Charge limit is on: {0}.", Pct(limit))
                : t("Installed. Charge limit set to {0}, as in AlDente.", Pct(limit))
        }
    }

    private func runAdmin(_ script: String, prompt: String, success: String, then: @escaping () -> Void) {
        guard !readOnly, !busy else { return }
        busy = true
        message = nil
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 60_000_000)
            guard let self else { return }
            let outcome = AdminRunner.run(script, prompt: prompt)
            self.connection?.invalidate()
            self.connection = nil
            self.busy = false
            switch outcome {
            case .ok:
                self.message = success
                then()
            case .cancelled: self.message = t("Cancelled.")
            case .failed(let text): self.message = t("Failed: {0}", text)
            }
            self.refresh()
        }
    }

    // MARK: Metinler

    /// Yardımcı dili bilmez, hatalarını Türkçe yollar; diğer dillerde cümle çevrilir, teknik ayrıntı İngilizce kalır.
    var helperError: String? {
        guard let text = status?.error, AppLanguage.current != .turkish else { return status?.error }
        let detail = [("Ayar kaydedilemedi", "Could not save the setting"), ("sıcaklık algılayıcısı yok", "no temperature sensor"),
                ("pil bilgisi yok", "no battery information"), ("beklenmeyen boyut", "unexpected size"), (" yok", " not found")]
            .reduce(text) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
        return t("Fan and charge control reported a problem: {0}", detail)
    }

    var fanSummary: String {
        guard !fans.isEmpty else { return t("Fan unavailable") }
        let speeds = fans.map { "\($0.rpm)" }.joined(separator: " / ")
        let heat = temperature.map { " · \($0.average)°C" } ?? ""
        return t("Fan") + " " + t("{0} rpm", speeds) + heat
    }

    func chargeSummary(_ battery: BatteryInfo?) -> String {
        guard helper == .ready, let status else { return t("Charge limit is off") }
        let limit = settings.chargeLimit
        switch settings.chargeAction {
        case .topUp: return t("Charging to 100% once")
        case .discharge: return t("On battery until it reaches {0}", Pct(limit))
        case .none: break
        }
        if limit >= 100 { return t("No limit, charges to 100%") }
        guard let battery, battery.onAC else { return t("Charges to {0} when plugged in", Pct(limit)) }
        guard status.chargingStopped else { return t("Charging to {0}", Pct(limit)) }
        return battery.percent > limit + 1
            ? t("Battery at {0}, above the limit. Not charging, running on the adapter", Pct(battery.percent))
            : t("At the limit, running on the adapter")
    }

    /// Paneldeki tek satırlık pil durumu.
    func panelCharge(_ battery: BatteryInfo?) -> String {
        let limit = settings.chargeLimit
        switch settings.chargeAction {
        case .topUp: return t("Charging to 100%")
        case .discharge: return t("Draining to {0} on battery", Pct(limit))
        case .none: break
        }
        guard let battery else { return t("Battery unavailable") }
        guard battery.onAC else {
            return t("On battery") + (battery.minutesToEmpty.map { " · \(Formatters.duration(minutes: $0))" } ?? "")
        }
        if limit < 100, status?.chargingStopped == true { return t("Plugged in, not charging") }
        if battery.percent >= 100 { return t("Full, plugged in") }
        return t("Charging to {0}", Pct(limit))
    }

    /// Yalnız `--selftest` görüntüleri için örnek durum.
    func loadSample(fan: FanMode = .manual, action: ChargeAction = .none, limit: Int = 75) {
        readSensors()
        helper = .ready
        settings = ControlSettings(fanMode: fan, fanRPM: 4500, chargeLimit: limit, chargeAction: action)
        status = HelperStatus(version: HelperInfo.version, settings: settings, chargingStopped: true,
                              adapterCut: false, overheatBoost: false, error: nil)
    }
}

// MARK: - Kurulum betikleri

enum HelperInstaller {
    static func plist(uid: uid_t) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict>
        <key>Label</key><string>\(HelperInfo.label)</string>
        <key>ProgramArguments</key><array><string>\(HelperInfo.binaryPath)</string><string>--kullanici</string><string>\(uid)</string></array>
        <key>MachServices</key><dict><key>\(HelperInfo.label)</key><true/></dict>
        <key>RunAtLoad</key><true/>
        <key>KeepAlive</key><true/>
        <key>ProcessType</key><string>Interactive</string>
        </dict></plist>
        """
    }

    private static let stop = "/bin/launchctl bootout system/\(HelperInfo.label) 2>/dev/null || true"

    static func installScript(source: String, uid: uid_t) -> String {
        """
        set -e
        \(stop)
        /bin/mkdir -p /Library/PrivilegedHelperTools '\(HelperInfo.supportDirectory)'
        /usr/bin/install -m 0755 -o root -g wheel '\(source)' '\(HelperInfo.binaryPath)'
        printf '%s\\n' '\(plist(uid: uid))' > '\(HelperInfo.plistPath)'
        /usr/sbin/chown root:wheel '\(HelperInfo.plistPath)'
        /bin/chmod 0644 '\(HelperInfo.plistPath)'
        /usr/bin/plutil -lint -s '\(HelperInfo.plistPath)'
        /bin/launchctl enable system/\(HelperInfo.label)
        n=0
        until /bin/launchctl bootstrap system '\(HelperInfo.plistPath)'; do
        n=$((n+1)); [ $n -lt 10 ] || exit 1; /bin/sleep 0.5
        done
        """
    }

    /// Önce durdurur, sonra fanı ve şarjı macOS'a bırakır, en son dosyaları siler.
    static let uninstallScript = """
        \(stop)
        /bin/sleep 1
        '\(HelperInfo.binaryPath)' --sifirla || { /bin/launchctl bootstrap system '\(HelperInfo.plistPath)'; echo 'Fan ve şarj sıfırlanamadı' >&2; exit 1; }
        /bin/rm -f '\(HelperInfo.binaryPath)' '\(HelperInfo.plistPath)'
        /bin/rm -rf '\(HelperInfo.supportDirectory)'
        """
}

/// Yerini Uyanık'ın aldığı uygulamalar. Aynı anda çalışırlarsa aynı ayarları çekiştirirler.
enum OldApps {
    static let bundles = ["com.crystalidea.macsfancontrol": "Macs Fan Control",
                          "com.apphousekitchen.aldente-pro": "AlDente"]

    static func running() -> [String] {
        bundles.filter { !NSRunningApplication.runningApplications(withBundleIdentifier: $0.key).isEmpty }
            .map(\.value).sorted()
    }

    static func alDenteLimit() -> Int? {
        let value = CFPreferencesCopyAppValue("chargeVal" as CFString, "com.apphousekitchen.aldente-pro" as CFString)
        guard let limit = (value as? NSNumber)?.intValue, ControlSettings.limitRange.contains(limit) else { return nil }
        return limit
    }
}
