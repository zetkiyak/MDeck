import AppKit
import Foundation
import ServiceManagement
import WidgetKit
import os

let appLog = Logger(subsystem: "games.redzet.uyanik", category: "uygulama")

/// Kapak ayarını okur ve değiştirir, kapak kapanınca ekranı söndürür.
@MainActor
final class PowerModel: ObservableObject {
    @Published private(set) var sleepDisabled: Bool? {
        didSet {
            onChange?()
            if oldValue != sleepDisabled { reloadWidget() }
        }
    }
    @Published private(set) var battery: BatteryInfo?
    @Published private(set) var passwordless = false
    @Published private(set) var busy = false { didSet { onChange?() } }
    @Published var message: String?
    @Published var autoOffPercent: Int {
        didSet {
            guard oldValue != autoOffPercent, !readOnly else { return }
            UserDefaults.standard.set(autoOffPercent, forKey: Self.autoOffKey)
        }
    }
    /// Kapak kapanınca ekranı söndür. Varsayılan açık.
    @Published var screenOffOnLidClose: Bool {
        didSet {
            guard oldValue != screenOffOnLidClose, !readOnly else { return }
            UserDefaults.standard.set(screenOffOnLidClose, forKey: Shared.screenOffKey)
            appLog.notice("Ekranı söndürme ayarı: \(self.screenOffOnLidClose ? "açık" : "kapalı", privacy: .public)")
            reloadWidget()
            if screenOffOnLidClose { scheduleScreenOff(after: 0.5, reason: "ayar açıldı") }
        }
    }
    /// Kapalıysa uyanık kalma yalnız prizdeyken geçerli olur. Varsayılan açık.
    @Published var awakeOnBattery: Bool {
        didSet {
            guard oldValue != awakeOnBattery, !readOnly else { return }
            UserDefaults.standard.set(awakeOnBattery, forKey: Self.awakeOnBatteryKey)
            refresh()
        }
    }
    /// Uyanık kalma açık ama pile geçildiği için duraklatıldı; prize takınca sürer.
    @Published private(set) var pausedOnBattery: Bool {
        didSet {
            guard oldValue != pausedOnBattery, !readOnly else { return }
            UserDefaults.standard.set(pausedOnBattery, forKey: Self.pausedKey)
        }
    }
    @Published private(set) var lastScreenOff: Date?
    @Published private(set) var launchAtLogin = false
    @Published private(set) var launchNeedsApproval = false

    /// Menü çubuğu simgesi gibi SwiftUI dışındaki parçaları günceller.
    var onChange: (() -> Void)?
    /// Kendi kendini denerken hiçbir ayara dokunmamak için.
    var readOnly = false

    private static let autoOffKey = "otomatikKapatmaYuzdesi"
    private static let awakeOnBatteryKey = "pildeUyanikKal"
    private static let pausedKey = "pildeDuraklatildi"
    private static let loginWantedKey = "macAcilincaBaslat"
    private static let loginBuildKey = "girisOgesiSurumu"
    private let lidMonitor = LidMonitor()
    private var timer: Timer?
    private var autoOffHandled = false
    private var pauseFailed = false
    private var onBatterySince: Date?
    /// Pili sınıra boşaltırken adaptörü Uyanık keser; macOS t("on battery") dese de kablo takılıdır.
    var adapterCutByUs: () -> Bool = { false }
    private var pendingCompletion: ((Bool) -> Void)?
    private var screenTask: Task<Void, Never>?
    private var screenObservers: [NSObjectProtocol] = []

    init() {
        let defaults = UserDefaults.standard
        autoOffPercent = defaults.object(forKey: Self.autoOffKey) as? Int ?? 0
        screenOffOnLidClose = defaults.object(forKey: Shared.screenOffKey) as? Bool ?? true
        awakeOnBattery = defaults.object(forKey: Self.awakeOnBatteryKey) as? Bool ?? true
        pausedOnBattery = defaults.bool(forKey: Self.pausedKey)
    }

    func start() {
        loadNow()
        refreshLoginItem()
        _ = widgetToken
        reloadWidget()
        lidMonitor.onChange = { [weak self] closed in self?.lidChanged(closed) }
        lidMonitor.start()
        observeScreens()
        let timer = Timer(timeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// Durumu arka planda okur, sonucu ana iş parçacığında uygular.
    func refresh() {
        Task.detached(priority: .utility) { [weak self] in
            let disabled = SleepSetting.readDisabled()
            let battery = BatteryReader.read()
            let passwordless = SleepSetting.passwordlessInstalled
            await self?.apply(disabled: disabled, battery: battery, passwordless: passwordless)
        }
    }

    /// Aynı okumaları beklemeden yapar. Açılışta ve kendi kendini denerken kullanılır.
    func loadNow() {
        apply(disabled: SleepSetting.readDisabled(),
              battery: BatteryReader.read(),
              passwordless: SleepSetting.passwordlessInstalled)
    }

    private func apply(disabled: Bool?, battery: BatteryInfo?, passwordless: Bool) {
        if sleepDisabled != disabled { sleepDisabled = disabled }
        if self.battery != battery { self.battery = battery }
        if self.passwordless != passwordless { self.passwordless = passwordless }
        if disabled != true { autoOffHandled = false }
        trackPowerSource()
        applyBatteryRule()
        checkAutoOff()
        if !readOnly { lidMonitor.check() }
    }

    /// Yalnız `--selftest` görüntüleri için örnek durum.
    func loadSample(awake: Bool, battery: BatteryInfo, paused: Bool = false, autoOff: Int = 0) {
        guard readOnly else { return }
        sleepDisabled = awake
        pausedOnBattery = paused
        awakeOnBattery = !paused
        autoOffPercent = autoOff
        passwordless = true
        self.battery = battery
    }

    // MARK: Açma ve kapama

    /// Kullanıcının istediği durum; pilde duraklatılmış olsa da açık sayılır.
    var awakeWanted: Bool { sleepDisabled == true || pausedOnBattery }

    /// Panelin, pencerenin ve widget'ın anahtarı.
    func setAwake(_ on: Bool) {
        guard !readOnly, !busy else { return }
        if on, sleepDisabled == false, !awakeOnBattery, passwordless, onBattery {
            pausedOnBattery = true
            return
        }
        pausedOnBattery = false
        setSleepDisabled(on)
    }

    /// Ayarı açar ya da kapatır. Şifresiz kurulum varsa şifre sormaz.
    func setSleepDisabled(_ on: Bool, completion: ((Bool) -> Void)? = nil) {
        guard !readOnly, !busy else { completion?(false); return }
        guard sleepDisabled != on else { completion?(true); return }
        busy = true
        message = nil
        pendingCompletion = completion
        if passwordless {
            Task.detached(priority: .userInitiated) { [weak self] in
                let succeeded = SleepSetting.applyWithoutPassword(on)
                await self?.afterPasswordlessAttempt(on: on, succeeded: succeeded)
            }
        } else {
            runWithPassword(on: on)
        }
    }

    private func afterPasswordlessAttempt(on: Bool, succeeded: Bool) {
        if succeeded {
            finish(on: on, succeeded: true, message: nil)
        } else {
            // İzin dosyası çalışmadıysa şifre penceresine düş.
            runWithPassword(on: on)
        }
    }

    private func runWithPassword(on: Bool) {
        // Şifre penceresi ana iş parçacığını bekletir; önce arayüz "uygulanıyor" durumunu çizsin.
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 60_000_000)
            guard let self else { return }
            let prompt = on
                ? t("MDeck will keep your Mac awake with the lid closed.")
                : t("MDeck will let your Mac sleep again when the lid closes.")
            switch AdminRunner.run(SleepSetting.pmsetCommand(on), prompt: prompt) {
            case .ok:
                self.finish(on: on, succeeded: true, message: nil)
            case .cancelled:
                self.finish(on: on, succeeded: false, message: t("Cancelled."))
            case .failed(let text):
                self.finish(on: on, succeeded: false, message: t("Could not change: {0}", text))
            }
        }
    }

    private func finish(on: Bool, succeeded: Bool, message: String?) {
        if succeeded { sleepDisabled = on }
        busy = false
        self.message = message
        let completion = pendingCompletion
        pendingCompletion = nil
        refresh()
        completion?(succeeded)
    }

    // MARK: Kapak kapanınca ekranı söndürme

    private func lidChanged(_ closed: Bool) {
        appLog.notice("Kapak \(closed ? "kapandı" : "açıldı", privacy: .public)")
        if closed {
            scheduleScreenOff(after: 1, reason: "kapak kapandı")
            return
        }
        screenTask?.cancel()
        screenTask = Task { @MainActor [weak self] in
            // macOS kapak açılınca ekranı kendisi açar; açmadıysa kullanıcı etkinliği bildirip açtırır.
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled, let self, !self.readOnly else { return }
            if PowerState.lidClosed() == false, DisplayControl.mainDisplayAsleep {
                DisplayControl.wakeDisplays()
                appLog.notice("Kapak açık ama ekran uykudaydı; uyandırıldı")
            }
        }
    }

    private func scheduleScreenOff(after seconds: Double, reason: String) {
        screenTask?.cancel()
        screenTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await self?.turnScreenOffIfNeeded(reason: reason)
        }
    }

    private func turnScreenOffIfNeeded(reason: String) async {
        guard !readOnly, screenOffOnLidClose, PowerState.lidClosed() == true else { return }
        // Ayar kapalıyken Mac kapakla birlikte zaten uyur.
        guard (PowerState.sleepDisabled() ?? sleepDisabled) == true else { return }
        guard !DisplayControl.hasExternalDisplay() else {
            appLog.notice("Harici ekran bağlı; ekrana dokunulmadı")
            return
        }
        let result = await Task.detached(priority: .userInitiated) { DisplayControl.sleepDisplays() }.value
        if result.status == 0 {
            lastScreenOff = Date()
            appLog.notice("Ekran söndürüldü: \(reason, privacy: .public)")
        } else {
            let output = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
            message = t("Could not turn off the display: {0}", output)
            appLog.error("Ekran söndürülemedi: \(output, privacy: .public)")
        }
    }

    private func observeScreens() {
        let center = NSWorkspace.shared.notificationCenter
        screenObservers.append(center.addObserver(
            forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { _ in
                appLog.notice("Ekran uyudu")
            })
        screenObservers.append(center.addObserver(
            forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
                appLog.notice("Ekran uyandı")
                MainActor.assumeIsolated { self?.screensDidWake() }
            })
    }

    /// Kapak kapalıyken ekranı bir şey uyandırırsa (şarj takılması gibi) yeniden söndürür.
    private func screensDidWake() {
        guard PowerState.lidClosed() == true else { return }
        scheduleScreenOff(after: 3, reason: "kapak kapalıyken ekran uyandı")
    }

    // MARK: Mac açılınca başlatma

    func refreshLoginItem() {
        let status = SMAppService.mainApp.status
        launchAtLogin = status == .enabled
        launchNeedsApproval = status == .requiresApproval
    }

    func setLaunchAtLogin(_ on: Bool) {
        guard !readOnly else { return }
        UserDefaults.standard.set(on, forKey: Self.loginWantedKey)
        do {
            if on {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            appLog.notice("Mac açılınca başlatma: \(on ? "açıldı" : "kapatıldı", privacy: .public)")
        } catch {
            message = t("Could not change Open at login: {0}", error.localizedDescription)
            appLog.error("SMAppService: \(error.localizedDescription, privacy: .public)")
        }
        refreshLoginItem()
    }

    /// Kullanıcı istediği için ilk açılışta giriş öğesi olur. Uygulama yeniden derlenince kayıt
    /// tazelenir; arada Sistem Ayarları'ndan kaldırılırsa geri eklenmez.
    func applyLaunchAtLoginPreference() {
        guard !readOnly else { return }
        let defaults = UserDefaults.standard
        let wanted = defaults.object(forKey: Self.loginWantedKey) as? Bool ?? true
        let build = Self.buildMarker
        guard wanted, defaults.string(forKey: Self.loginBuildKey) != build else { return }
        defaults.set(build, forKey: Self.loginBuildKey)
        if SMAppService.mainApp.status != .enabled {
            setLaunchAtLogin(true)
        }
    }

    func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    private static var buildMarker: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        var stamp = 0
        if let url = Bundle.main.executableURL,
           let values = try? url.resourceValues(forKeys: [.contentModificationDateKey]),
           let date = values.contentModificationDate {
            stamp = Int(date.timeIntervalSince1970)
        }
        return "\(version)-\(stamp)"
    }

    // MARK: Widget

    /// Widget bağlantılarının bu Mac'teki widget'tan geldiğini doğrulayan anahtar. İlk istekte üretilir.
    var widgetToken: String {
        let defaults = UserDefaults.standard
        if let token = defaults.string(forKey: Shared.widgetTokenKey), !token.isEmpty { return token }
        let token = UUID().uuidString.lowercased()
        if !readOnly { defaults.set(token, forKey: Shared.widgetTokenKey) }
        return token
    }

    private func reloadWidget() {
        guard !readOnly else { return }
        WidgetCenter.shared.reloadTimelines(ofKind: Shared.widgetKind)
    }

    // MARK: Pilde duraklatma

    private var onBattery: Bool {
        guard let battery else { return false }
        return !battery.onAC && !adapterCutByUs()
    }

    /// Adaptör kesilip açılırken gelen anlık t("on battery") okuması sayılmasın.
    private var settledOnBattery: Bool {
        onBatterySince.map { Date().timeIntervalSince($0) >= 8 } ?? false
    }

    private func trackPowerSource() {
        if !onBattery {
            onBatterySince = nil
            pauseFailed = false
        } else if onBatterySince == nil {
            onBatterySince = Date()
        }
    }

    /// Kapak kapalıyken şifre sorulamayacağı için yalnız şifresiz kurulumla çalışır.
    private func applyBatteryRule() {
        guard !readOnly, !busy, passwordless, battery != nil, let sleepDisabled else { return }
        let step = BatteryRule.next(awake: sleepDisabled, paused: pausedOnBattery, keepOnBattery: awakeOnBattery,
                                    onBattery: onBattery, settled: settledOnBattery)
        switch step {
        case .none: return
        case .clear: pausedOnBattery = false
        case .pause, .resume:
            guard step == .resume || !pauseFailed else { return }
            let on = step == .resume
            busy = true
            Task.detached(priority: .userInitiated) { [weak self] in
                let succeeded = SleepSetting.applyWithoutPassword(on)
                await self?.finishBatteryRule(resumed: on, succeeded: succeeded)
            }
        }
    }

    private func finishBatteryRule(resumed: Bool, succeeded: Bool) {
        if succeeded {
            sleepDisabled = resumed
            pausedOnBattery = !resumed
        } else if resumed {
            pausedOnBattery = false
            message = t("Plugged in, but Stay awake could not resume.")
        } else {
            pauseFailed = true
            message = t("On battery, but Stay awake could not pause.")
        }
        busy = false
        appLog.notice("Pil kuralı: \(resumed ? "sürdürme" : "duraklatma", privacy: .public) \(succeeded ? "başarılı" : "başarısız", privacy: .public)")
        refresh()
    }

    // MARK: Pil azalınca kendiliğinden kapatma

    /// 0: kapalı. Önerilen %25.
    static let autoOffChoices = [0, 10, 15, 20, 25, 30, 40, 50]

    static func autoOffTitle(_ percent: Int) -> String {
        percent == 0 ? t("Off") : percent == 25 ? t("25% (recommended)") : pct(percent)
    }

    /// Kapak kapalıyken şifre penceresine yanıt verilemeyeceği için yalnız şifresiz kurulumla çalışır.
    private func checkAutoOff() {
        guard !readOnly, sleepDisabled == true, autoOffPercent > 0, !busy, !autoOffHandled,
              awakeOnBattery || !passwordless, settledOnBattery,
              let battery, battery.percent <= autoOffPercent else { return }
        autoOffHandled = true
        guard passwordless else {
            message = t("Battery at {0}. Turning off automatically needs password-free use.", Pct(battery.percent))
            return
        }
        let percent = battery.percent
        busy = true
        Task.detached(priority: .userInitiated) { [weak self] in
            let succeeded = SleepSetting.applyWithoutPassword(false)
            await self?.finishAutoOff(succeeded: succeeded, percent: percent)
        }
    }

    private func finishAutoOff(succeeded: Bool, percent: Int) {
        busy = false
        let time = Date().formatted(date: .omitted, time: .shortened)
        message = succeeded
            ? t("Stay awake turned off on low battery ({0}, {1}).", time, Pct(percent))
            : t("Low battery, but Stay awake could not be turned off.")
        appLog.notice("Otomatik kapatma: \(succeeded ? "başarılı" : "başarısız", privacy: .public)")
        if succeeded { sleepIfLidStaysClosed() }
        refresh()
    }

    /// Ayar kapanınca macOS kapalı kapağı kendiliğinden fark etmeyebilir; kapak hâlâ kapalıysa uyut.
    private func sleepIfLidStaysClosed() {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard PowerState.lidClosed() == true, PowerState.sleepDisabled() == false else { return }
            let result = await Task.detached { Shell.run("/usr/bin/pmset", ["sleepnow"]) }.value
            appLog.notice("Pil azaldı, kapak kapalı; uyutma sonucu \(result.status)")
        }
    }

    // MARK: Şifresiz kullanım

    func installPasswordless() {
        let user = NSUserName()
        guard SleepSetting.isSafeUserName(user) else {
            message = t("Password-free use can't be set up for this user name.")
            return
        }
        runAdminTask(script: SleepSetting.installScript(user: user),
                     prompt: t("MDeck will set up password-free use for this setting."),
                     success: t("Password-free use is set up."),
                     verify: true)
    }

    func removePasswordless() {
        runAdminTask(script: SleepSetting.uninstallScript,
                     prompt: t("MDeck will remove password-free use."),
                     success: t("Password-free use removed."),
                     verify: false)
    }

    private func runAdminTask(script: String, prompt: String, success: String, verify: Bool) {
        guard !readOnly, !busy else { return }
        busy = true
        message = nil
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 60_000_000)
            guard let self else { return }
            let outcome = AdminRunner.run(script, prompt: prompt)
            var text: String
            switch outcome {
            case .ok: text = success
            case .cancelled: text = t("Cancelled.")
            case .failed(let error): text = t("Failed: {0}", error)
            }
            if case .ok = outcome, verify {
                let works = await Task.detached { SleepSetting.passwordlessWorks() }.value
                if !works { text = t("The permission file was installed, but sudo isn't using it.") }
            }
            self.busy = false
            self.message = text
            self.refresh()
        }
    }
}

// MARK: - pmset ve sudo

/// t("Stay awake on battery") kapalıyken ne yapılacağı.
enum BatteryRule {
    enum Step { case none, pause, resume, clear }

    static func next(awake: Bool, paused: Bool, keepOnBattery: Bool, onBattery: Bool, settled: Bool) -> Step {
        if paused, keepOnBattery || !onBattery { return awake ? .clear : .resume }
        if awake, !keepOnBattery, onBattery, settled { return .pause }
        return .none
    }
}

enum SleepSetting {
    static let pmsetPath = "/usr/bin/pmset"
    static let sudoPath = "/usr/bin/sudo"
    static let sudoersFile = "/private/etc/sudoers.d/uyanik"

    /// Önce IORegistry'den okur; özellik yoksa `pmset -g` çıktısına bakar. Şifre gerektirmez.
    static func readDisabled() -> Bool? {
        PowerState.sleepDisabled() ?? readDisabledFromPmset()
    }

    static func readDisabledFromPmset() -> Bool? {
        let result = Shell.run(pmsetPath, ["-g"])
        guard result.status == 0 else { return nil }
        for line in result.output.split(separator: "\n") {
            let fields = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            if fields.count >= 2, fields[0] == "SleepDisabled" { return fields[1] == "1" }
        }
        return nil
    }

    static var passwordlessInstalled: Bool {
        FileManager.default.fileExists(atPath: sudoersFile)
    }

    /// İzin dosyası varsa `sudo -n` ile şifre sormadan uygular.
    static func applyWithoutPassword(_ on: Bool) -> Bool {
        guard passwordlessInstalled else { return false }
        let result = Shell.run(sudoPath, ["-n", pmsetPath, "-a", "disablesleep", on ? "1" : "0"])
        if result.status != 0 {
            appLog.error("sudo -n başarısız: \(result.output, privacy: .public)")
        }
        return result.status == 0
    }

    static func passwordlessWorks() -> Bool {
        Shell.run(sudoPath, ["-n", "-l", pmsetPath, "-a", "disablesleep", "0"]).status == 0
    }

    static func pmsetCommand(_ on: Bool) -> String {
        "\(pmsetPath) -a disablesleep \(on ? "1" : "0")"
    }

    static func isSafeUserName(_ name: String) -> Bool {
        guard let first = name.first, first.isASCII, first.isLetter || first == "_" else { return false }
        return name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "_.-".contains($0)) }
    }

    /// Kuralı geçici dosyaya yazar, visudo ile denetler, ancak geçerliyse yerine koyar.
    /// Kural yalnız `pmset -a disablesleep 0` ve `1` komutlarına şifresiz izin verir.
    static func installScript(user: String) -> String {
        let rule = "\(user) ALL=(root) NOPASSWD: \(pmsetCommand(false)), \(pmsetCommand(true))"
        return [
            "umask 077",
            "t=$(/usr/bin/mktemp /tmp/uyanik.XXXXXX) || exit 1",
            "printf '%s\\n' '\(rule)' > \"$t\" && /usr/sbin/visudo -cf \"$t\" >/dev/null && /usr/bin/install -m 0440 -o root -g wheel \"$t\" \(sudoersFile)",
            "r=$?",
            "/bin/rm -f \"$t\"",
            "exit $r",
        ].joined(separator: "; ")
    }

    static let uninstallScript = "/bin/rm -f /private/etc/sudoers.d/uyanik"
}

enum Shell {
    struct Result: Sendable {
        var status: Int32
        var output: String
    }

    /// Komutu çalıştırıp bitmesini bekler. Ana iş parçacığında uzun işler için çağırma.
    static func run(_ path: String, _ arguments: [String]) -> Result {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return Result(status: -1, output: error.localizedDescription)
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return Result(status: process.terminationStatus, output: String(decoding: data, as: UTF8.self))
    }
}

/// macOS'un kendi şifre penceresiyle kök yetkisinde komut çalıştırır.
@MainActor
enum AdminRunner {
    enum Outcome {
        case ok
        case cancelled
        case failed(String)
    }

    static func run(_ script: String, prompt: String) -> Outcome {
        let source = "do shell script \"\(escape(script))\" with prompt \"\(escape(prompt))\" with administrator privileges"
        guard let appleScript = NSAppleScript(source: source) else { return .failed(t("Could not prepare the script.")) }
        var error: NSDictionary?
        _ = appleScript.executeAndReturnError(&error)
        guard let error else { return .ok }
        if (error[NSAppleScript.errorNumber] as? Int) == -128 { return .cancelled }
        return .failed(error[NSAppleScript.errorMessage] as? String ?? t("unknown error"))
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }
}

// MARK: - Metinler ve simgeler

enum Formatters {
    static func battery(_ info: BatteryInfo) -> String {
        var parts = [t("Battery {0}", Pct(info.percent))]
        if info.charging {
            parts.append(t("charging"))
        } else if info.onAC {
            parts.append(t("plugged in"))
        } else {
            parts.append(t("on battery"))
            if let minutes = info.minutesToEmpty { parts.append(t("about {0}", duration(minutes: minutes))) }
        }
        return parts.joined(separator: " · ")
    }

    static func duration(minutes: Int) -> String {
        let hours = minutes / 60
        let rest = minutes % 60
        if hours == 0 { return t("{0} min", rest) }
        if rest == 0 { return t("{0} hr", hours) }
        return t("{0} hr {1} min", hours, rest)
    }

    static func batterySymbol(_ info: BatteryInfo?) -> String {
        info?.symbolName ?? "battery.0percent"
    }

    static func stateLine(_ value: Bool?) -> String {
        switch value {
        case true?: return t("Lid closed: stays awake")
        case false?: return t("Lid closed: sleeps")
        case nil: return t("Status unavailable")
        }
    }
}

enum Symbols {
    static let all = [
        "sun.max.fill", "moon.zzz.fill", "questionmark.circle",
        "battery.100percent.bolt", "battery.100percent", "battery.75percent", "battery.50percent",
        "battery.25percent", "battery.0percent", "key.fill", "menubar.arrow.up.rectangle",
        "display", "gearshape", "square.grid.2x2",
        "fanblades.fill", "slider.horizontal.3", "exclamationmark.triangle.fill", "info.circle", "info.circle.fill",
    ]
}
