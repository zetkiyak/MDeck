import Foundation
import IOKit
import IOKit.ps
import IOKit.pwr_mgt
import os

// Uyanık'ın kök yetkisiyle çalışan yardımcısı: fan hızını ve şarj sınırını SMC'ye yazar.
// launchd açılışta başlatır. `--sifirla`: fanı otomatiğe, şarjı normale döndürüp çıkar (kaldırırken).

let log = Logger(subsystem: "games.redzet.uyanik", category: "yardimci")

/// Bütün üyeler yalnız `queue` üstünde kullanılır.
final class Controller {
    let queue = DispatchQueue(label: HelperInfo.label)
    private let smc: SMC
    private let settingsURL = URL(fileURLWithPath: HelperInfo.supportDirectory + "/ayarlar.json")
    private var settings = ControlSettings()
    private var timer: DispatchSourceTimer?
    private var stopped = false
    private var adapterCut = false
    private var boost = false
    private var fansTaken = true // Önceki çalışmadan kalmış olabilir; ilk turda bırakılsın.
    private var unpluggedCount = 0
    private var asleep = false
    private var errors: [String: String] = [:]
    private var assertion: IOPMAssertionID = 0
    private var powerConnection: io_connect_t = 0
    private var powerPort: IONotificationPortRef?
    private var powerNotifier: io_object_t = 0

    init(smc: SMC) {
        self.smc = smc
        if let data = try? Data(contentsOf: settingsURL),
           let saved = try? JSONDecoder().decode(ControlSettings.self, from: data) {
            settings = saved.sanitized
        }
        stopped = (try? smc.read("CHTE"))?.first == 1
    }

    func start() {
        watchSleep()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: 5, leeway: .milliseconds(500))
        timer.setEventHandler { [weak self] in self?.tick() }
        timer.resume()
        self.timer = timer
    }

    var status: HelperStatus {
        HelperStatus(version: HelperInfo.version, settings: settings, chargingStopped: stopped,
                     adapterCut: adapterCut, overheatBoost: boost,
                     error: errors.isEmpty ? nil : errors.sorted { $0.key < $1.key }.map(\.value).joined(separator: "; "))
    }

    func apply(_ new: ControlSettings) {
        let new = new.sanitized
        if new.chargeLimit != settings.chargeLimit || new.chargeAction != settings.chargeAction {
            // Yeni sınır hemen geçerli olsun, eski "durduruldu" bilgisi onu geciktirmesin.
            stopped = false
            unpluggedCount = 0
        }
        settings = new
        save()
        log.notice("Ayar: fan \(new.fanMode.rawValue, privacy: .public) \(new.fanRPM), şarj %\(new.chargeLimit) \(new.chargeAction.rawValue, privacy: .public)")
        tick()
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(atPath: HelperInfo.supportDirectory, withIntermediateDirectories: true)
            try JSONEncoder().encode(settings).write(to: settingsURL, options: .atomic)
            errors["kayit"] = nil
        } catch {
            errors["kayit"] = "Ayar kaydedilemedi"
        }
    }

    private func tick() {
        guard !asleep else { return }
        attempt("fan", updateFans)
        attempt("sarj", updateCharging)
    }

    private func attempt(_ name: String, _ work: () throws -> Void) {
        do {
            try work()
            errors[name] = nil
        } catch {
            let text = "\(error)"
            if errors[name] != text { log.error("\(name, privacy: .public): \(text, privacy: .public)") }
            errors[name] = text
        }
    }

    // MARK: Fan

    private func updateFans() throws {
        guard settings.fanMode != .automatic else {
            boost = false
            if fansTaken { try releaseFans() }
            return
        }
        // Sıcaklık okunamıyorsa fanı elde tutmak güvenli değil; macOS'a bırak.
        guard let temperature = smc.temperature() else {
            try releaseFans()
            throw SMC.Failure.notFound("sıcaklık algılayıcısı")
        }
        boost = settings.fanMode == .manual && OverheatGuard.boost(active: boost, hottest: temperature.hottest)
        fansTaken = true
        do {
            for (index, fan) in try smc.fans().enumerated() {
                let wanted = settings.fanMode == .full || boost
                    ? fan.maximum : min(max(settings.fanRPM, fan.minimum), fan.maximum)
                // Uykudan sonra ya da başka bir uygulama yüzünden otomatiğe dönmüş olabilir.
                if !fan.manual { try smc.write("F\(index)Md", [1]) }
                if abs(try smc.readFloat("F\(index)Tg") - Double(wanted)) > 1 {
                    try smc.writeFloat("F\(index)Tg", Double(wanted))
                }
            }
        } catch {
            try? releaseFans()
            throw error
        }
    }

    private func releaseFans() throws {
        let count = Int(try smc.read("FNum").first ?? 0)
        var failure: Error?
        for index in 0..<count {
            do { try smc.write("F\(index)Md", [0]) } catch { failure = error }
        }
        if let failure { throw failure }
        fansTaken = false
    }

    // MARK: Şarj

    private func updateCharging() throws {
        guard let battery = Self.readBattery() else {
            if adapterCut { try setAdapterCut(false) }
            throw SMC.Failure.notFound("pil bilgisi")
        }
        // Adaptörü biz kesince macOS "prizde değil" der; kablonun takılı olduğu giriş voltajından anlaşılır.
        let plugged = battery.plugged || (adapterCut && ((try? smc.readFloat("VD0R")) ?? 0) > 4)
        unpluggedCount = plugged ? 0 : unpluggedCount + 1
        // Tek bir anlık okuma tek seferlik işlemi iptal etmesin.
        let decision = ChargeDecision.make(settings: settings, percent: battery.percent,
                                           plugged: unpluggedCount < 2, wasStopped: stopped)
        if decision.action != settings.chargeAction {
            log.notice("Tek seferlik işlem bitti: \(self.settings.chargeAction.rawValue, privacy: .public), pil %\(battery.percent)")
            settings.chargeAction = decision.action
            save()
        }
        try setAdapterCut(decision.cutAdapter)
        try setStopped(decision.stopCharging)
        // Sınıra kadar şarj sürerken Mac kendiliğinden uyursa sınırı tutacak kimse kalmaz.
        keepAwake(battery.plugged && !decision.stopCharging && settings.chargeLimit < 100
                  && decision.action == .none)
    }

    private func setStopped(_ on: Bool) throws {
        let wanted: [UInt8] = [on ? 1 : 0, 0, 0, 0]
        if try smc.read("CHTE") != wanted {
            try smc.write("CHTE", wanted)
            log.notice("Şarj \(on ? "durduruldu" : "açıldı", privacy: .public)")
        }
        stopped = on
    }

    private func setAdapterCut(_ on: Bool) throws {
        let wanted: [UInt8] = [on ? 8 : 0]
        if try smc.read("CHIE") != wanted {
            try smc.write("CHIE", wanted)
            log.notice("Adaptör \(on ? "kesildi" : "açıldı", privacy: .public)")
        }
        adapterCut = on
    }

    private func keepAwake(_ on: Bool) {
        if on, assertion == 0 {
            IOPMAssertionCreateWithName(kIOPMAssertPreventUserIdleSystemSleep as CFString,
                                        IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                        "MDeck: charging to limit" as CFString, &assertion)
        } else if !on, assertion != 0 {
            IOPMAssertionRelease(assertion)
            assertion = 0
        }
    }

    private static func readBattery() -> (percent: Int, plugged: Bool)? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        func property(_ name: String) -> Any? {
            IORegistryEntryCreateCFProperty(service, name as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
        }
        guard let current = property("CurrentCapacity") as? Int,
              let maximum = property("MaxCapacity") as? Int, maximum > 0 else { return nil }
        let connected = property("ExternalConnected") as? Bool ?? false
        let raw = property("AppleRawExternalConnected") as? Bool ?? false
        return (Int((Double(current) * 100 / Double(maximum)).rounded()), connected || raw)
    }

    // MARK: Uyku ve kapanış

    private func watchSleep() {
        let context = Unmanaged.passUnretained(self).toOpaque()
        powerConnection = IORegisterForSystemPower(context, &powerPort, { context, _, type, argument in
            guard let context else { return }
            Unmanaged<Controller>.fromOpaque(context).takeUnretainedValue()
                .powerEvent(type, Int(bitPattern: argument))
        }, &powerNotifier)
        if let powerPort { IONotificationPortSetDispatchQueue(powerPort, queue) }
    }

    private func powerEvent(_ type: UInt32, _ argument: Int) {
        // kIOMessage* sabitleri makro olduğu için Swift'e gelmiyor.
        switch type {
        case 0xE000_0270: // kIOMessageCanSystemSleep
            IOAllowPowerChange(powerConnection, argument)
        case 0xE000_0280: // kIOMessageSystemWillSleep
            asleep = true
            prepareForSleep()
            IOAllowPowerChange(powerConnection, argument)
        case 0xE000_0300: // kIOMessageSystemHasPoweredOn
            asleep = false
            tick()
        default:
            break
        }
    }

    /// Uykuda kimse yüzdeyi izleyemez: şarj sınırı varsa şarj durur, adaptör geri açılır, fan macOS'a kalır.
    private func prepareForSleep() {
        attempt("fan") { if fansTaken { try releaseFans() } }
        attempt("sarj") {
            try setAdapterCut(false)
            if settings.chargeLimit < 100, settings.chargeAction != .topUp { try setStopped(true) }
            // Uyanınca karar yeniden verilsin.
            stopped = false
        }
        keepAwake(false)
    }

    /// Durdurulurken: fan otomatiğe, adaptör açığa. Şarj sınırı (bilgisayar kapanıyorsa) olduğu gibi kalır.
    func shutDown() {
        try? releaseFans()
        try? setAdapterCut(false)
        keepAwake(false)
    }

    func reset() -> Bool {
        var ok = true
        do { try releaseFans() } catch { ok = false }
        do { try setAdapterCut(false) } catch { ok = false }
        do { try setStopped(false) } catch { ok = false }
        return ok
    }
}

final class Service: NSObject, HelperProtocol, NSXPCListenerDelegate {
    private let controller: Controller
    private let allowedUser: uid_t

    init(controller: Controller, allowedUser: uid_t) {
        self.controller = controller
        self.allowedUser = allowedUser
    }

    /// Yalnız kurulumu yapan kullanıcının süreçleri bağlanabilir.
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        guard connection.effectiveUserIdentifier == allowedUser else { return false }
        connection.exportedInterface = NSXPCInterface(with: HelperProtocol.self)
        connection.exportedObject = self
        connection.resume()
        return true
    }

    func status(reply: @escaping (Data?) -> Void) {
        controller.queue.async { [controller] in reply(try? JSONEncoder().encode(controller.status)) }
    }

    func apply(_ settings: Data, reply: @escaping (Data?) -> Void) {
        controller.queue.async { [controller] in
            guard let new = try? JSONDecoder().decode(ControlSettings.self, from: settings) else {
                reply(nil)
                return
            }
            controller.apply(new)
            reply(try? JSONEncoder().encode(controller.status))
        }
    }
}

setvbuf(stdout, nil, _IOLBF, 0)
guard geteuid() == 0 else {
    print("Bu yardımcıyı launchd kök yetkisiyle çalıştırır.")
    exit(1)
}
guard let smc = SMC() else {
    log.error("AppleSMC açılamadı")
    exit(1)
}
let controller = Controller(smc: smc)
let arguments = CommandLine.arguments
if arguments.contains("--sifirla") {
    exit(controller.reset() ? 0 : 1)
}
guard let index = arguments.firstIndex(of: "--kullanici"), index + 1 < arguments.count,
      let user = uid_t(arguments[index + 1]) else {
    print("Eksik: --kullanici <uid>")
    exit(1)
}

signal(SIGTERM, SIG_IGN)
let termination = DispatchSource.makeSignalSource(signal: SIGTERM, queue: controller.queue)
termination.setEventHandler {
    controller.shutDown()
    exit(0)
}
termination.resume()

let service = Service(controller: controller, allowedUser: user)
let listener = NSXPCListener(machServiceName: HelperInfo.label)
listener.delegate = service
listener.resume()
controller.start()
log.notice("Yardımcı başladı, sürüm \(HelperInfo.version)")
dispatchMain()
