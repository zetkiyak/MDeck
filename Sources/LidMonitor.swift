import AppKit
import CoreGraphics
import IOKit
import IOKit.pwr_mgt

/// Kapağın açılıp kapanmasını izler. IOPMrootDomain bildirimi anında haber verir;
/// modelin beş saniyelik zamanlayıcısı da `check()` çağırıp kaçan olayı yakalar.
@MainActor
final class LidMonitor {
    var onChange: ((Bool) -> Void)?
    private(set) var closed: Bool?
    private var port: IONotificationPortRef?
    private var notification: io_object_t = 0

    func start() {
        closed = PowerState.lidClosed()
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard root != 0 else {
            appLog.error("IOPMrootDomain bulunamadı; kapak yalnız zamanlayıcıyla izlenecek")
            return
        }
        defer { IOObjectRelease(root) }
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        IONotificationPortSetDispatchQueue(port, DispatchQueue.main)
        let context = Unmanaged.passUnretained(self).toOpaque()
        let result = IOServiceAddInterestNotification(port, root, kIOGeneralInterest, { context, _, _, _ in
            guard let context else { return }
            let monitor = Unmanaged<LidMonitor>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { monitor.check() }
        }, context, &notification)
        if result == KERN_SUCCESS {
            self.port = port
        } else {
            IONotificationPortDestroy(port)
            appLog.error("Kapak bildirimi kurulamadı: \(result)")
        }
    }

    /// Kapak durumunu okur; değiştiyse haber verir.
    func check() {
        guard let now = PowerState.lidClosed(), now != closed else { return }
        closed = now
        onChange?(now)
    }
}

/// Ekranı söndürme ve uyandırma.
enum DisplayControl {
    /// Monitör, AirPlay ya da Sidecar gibi dahili olmayan bir ekran bağlı mı.
    static func hasExternalDisplay() -> Bool {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return false }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &displays, &count) == .success else { return false }
        return displays.prefix(Int(count)).contains { CGDisplayIsBuiltin($0) == 0 }
    }

    static var mainDisplayAsleep: Bool {
        CGDisplayIsAsleep(CGMainDisplayID()) != 0
    }

    /// Ekranları hemen uyutur. Mac uyanık kalır, şifre gerekmez.
    static func sleepDisplays() -> Shell.Result {
        Shell.run("/usr/bin/pmset", ["displaysleepnow"])
    }

    /// Kullanıcı etkinliği bildirerek uyuyan ekranı açar. Bildirim kendi süresi dolunca biter.
    static func wakeDisplays() {
        var assertion = IOPMAssertionID(0)
        let result = IOPMAssertionDeclareUserActivity("MDeck: lid opened" as CFString,
                                                      kIOPMUserActiveLocal, &assertion)
        if result != kIOReturnSuccess {
            appLog.error("Ekran uyandırılamadı: \(result)")
        }
    }
}
