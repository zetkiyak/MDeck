import AppKit
import SwiftUI

extension View {
    /// Arapçada yerleşim sağdan sola döner.
    func localizedLayout() -> some View {
        environment(\.layoutDirection, AppLanguage.current.isRightToLeft ? .rightToLeft : .leftToRight)
    }
}

/// Widget'ın küçük boyu. Uygulama kendi denemesinde de bu görünümü çizer.
struct UyanikSmallView: View {
    let snapshot: WidgetSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                StatusBadge(awake: snapshot.awake)
                Spacer(minLength: 4)
                if let battery = snapshot.battery {
                    BatteryBadge(battery: battery)
                }
            }
            Spacer(minLength: 4)
            Text(t("With lid closed"))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            Text(snapshot.awake ? t("Awake") : t("Sleeps"))
                .font(.system(size: 28, weight: .bold, design: .rounded))
                .foregroundStyle(snapshot.awake ? Color.orange : Color.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Label(screenLine, systemImage: "display")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var screenLine: String {
        guard snapshot.awake else { return t("Normal sleep") }
        return snapshot.screenOff ? t("Display off") : t("Display stays on")
    }
}

/// Widget'ın orta boyu: solda durum, sağda iki ayar.
struct UyanikMediumView: View {
    let snapshot: WidgetSnapshot

    var body: some View {
        HStack(spacing: 14) {
            UyanikSmallView(snapshot: snapshot)
            VStack(spacing: 8) {
                SwitchLink(title: t("Stay awake"), detail: t("With lid closed"),
                           isOn: snapshot.awake,
                           url: WidgetLink.url(for: .setAwake(!snapshot.awake), token: snapshot.token))
                SwitchLink(title: t("Display off##switch"), detail: t("When lid closes"),
                           isOn: snapshot.screenOff,
                           url: WidgetLink.url(for: .setScreenOff(!snapshot.screenOff), token: snapshot.token))
            }
            .frame(width: 156)
        }
    }
}

struct StatusBadge: View {
    let awake: Bool

    var body: some View {
        Image(systemName: awake ? "sun.max.fill" : "moon.zzz.fill")
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(awake ? Color.white : Color.secondary)
            .frame(width: 34, height: 34)
            .background(
                Circle().fill(awake ? AnyShapeStyle(Color.orange.gradient) : AnyShapeStyle(Color.primary.opacity(0.1)))
            )
    }
}

struct BatteryBadge: View {
    let battery: BatteryInfo

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: battery.symbolName)
            Text(pct(battery.percent))
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(.secondary)
    }
}

/// Tıklanınca ayarı değiştiren satır. Widget'ta gerçek anahtar olmadığı için bağlantıdır.
struct SwitchLink: View {
    let title: String
    let detail: String
    let isOn: Bool
    let url: URL

    var body: some View {
        Link(destination: url) {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.primary)
                    Text(detail)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                Spacer(minLength: 2)
                PillSwitch(isOn: isOn)
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.primary.opacity(0.07))
            )
        }
        .buttonStyle(.plain)
    }
}

struct PillSwitch: View {
    let isOn: Bool

    var body: some View {
        Capsule()
            .fill(isOn ? AnyShapeStyle(Color.orange) : AnyShapeStyle(Color.primary.opacity(0.2)))
            .frame(width: 30, height: 18)
            .overlay(alignment: isOn ? .trailing : .leading) {
                Circle()
                    .fill(Color.white)
                    .padding(2)
                    .shadow(color: .black.opacity(0.25), radius: 0.5, y: 0.5)
            }
    }
}

/// Açıkken hafif turuncu, kapalıyken düz arka plan.
struct UyanikWidgetBackground: View {
    let awake: Bool

    var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
            if awake {
                LinearGradient(colors: [Color.orange.opacity(0.2), Color.orange.opacity(0.03)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        }
    }
}
