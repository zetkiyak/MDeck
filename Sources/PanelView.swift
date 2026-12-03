import SwiftUI

/// Menü çubuğundan açılan küçük panel: kapak, fan, pil. Her satırda o anki durum ve tek ana kontrol var;
/// yalnız o an işe yarayan kaydırıcı ve düğmeler görünür. Kurulum ve seyrek ayarlar pencerede kalır.
struct PanelView: View {
    @ObservedObject var model: PowerModel
    @ObservedObject var control: ControlModel
    @ObservedObject private var language = LanguageSettings.shared
    var showWindow: () -> Void = {}
    var quit: () -> Void = {}
    /// Aynı anda tek açıklama açık durur.
    @State var openInfo: PanelInfo?
    @State var showExtras = false
    @State private var draftRPM: Double?
    @State private var draftLimit: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            lidCard
            if control.helper == .ready {
                fanCard
                batteryCard
            } else {
                setupCard
            }
            if let text = model.message ?? control.helperError {
                Label(text, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 6)
            }
            footer
        }
        .padding(10)
        .frame(width: 300)
        .tint(.orange)
        .localizedLayout()
        .onDisappear {
            openInfo = nil
            showExtras = false
        }
    }

    // MARK: Kapak

    private var awake: Bool { model.awakeWanted }

    private var lidCard: some View {
        PanelCard {
            PanelRow(symbol: awake ? "sun.max.fill" : "moon.zzz.fill", active: awake,
                     title: t("Stay awake"), detail: lidDetail, info: .awake, openInfo: $openInfo) {
                Toggle(t("Awake with lid closed"), isOn: Binding(get: { awake }, set: { model.setAwake($0) }))
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .disabled(model.busy || model.sleepDisabled == nil)
            }
            InfoText(info: .awake, open: openInfo)
            if awake {
                Divider()
                extrasButton
                if showExtras { extras }
            }
        }
    }

    /// Kapalıyken seçili olanları özetler; değiştirmek isteyen açar.
    private var extrasButton: some View {
        Button {
            showExtras.toggle()
            openInfo = nil
        } label: {
            HStack(spacing: 6) {
                Image(systemName: showExtras ? "chevron.down" : "chevron.forward")
                    .font(.system(size: 9, weight: .bold))
                    .frame(width: 10)
                // Özet yana sığmayan dillerde alta iner.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        Text(t("More options")).font(.callout)
                        Spacer(minLength: 0)
                        if !showExtras { Text(extrasSummary).font(.caption) }
                    }
                    .lineLimit(1)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(t("More options")).font(.callout)
                        if !showExtras { Text(extrasSummary).font(.caption).wraps() }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .foregroundStyle(.secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(t("More options, {0}", extrasSummary))
        .accessibilityValue(showExtras ? t("on") : t("off"))
    }

    private var extrasSummary: String {
        var parts = [model.screenOffOnLidClose ? t("Display off") : t("Display stays on")]
        if !model.awakeOnBattery {
            parts.append(t("only plugged in"))
        } else if model.autoOffPercent > 0 {
            let percent = model.autoOffPercent
            parts.append(t("sleeps at {0}", Pct(percent)))
        } else {
            parts.append(t("also on battery"))
        }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder private var extras: some View {
        option(t("Turn off display"), .screen) { miniToggle(t("Turn off display"), $model.screenOffOnLidClose) }
        option(t("Stay awake on battery"), .battery) {
            miniToggle(t("Stay awake on battery"), $model.awakeOnBattery).disabled(!model.passwordless)
        }
        if model.awakeOnBattery {
            option(t("Sleep on low battery"), .lowBattery) {
                Picker(t("Sleep on low battery"), selection: $model.autoOffPercent) {
                    ForEach(PowerModel.autoOffChoices, id: \.self) { Text($0 == 0 ? t("Off") : pct($0)).tag($0) }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
                .disabled(!model.passwordless)
            }
        }
        if !model.passwordless {
            Text(t("Set up password-free use in Settings for battery options.")).font(.caption).foregroundStyle(.orange).wraps()
        }
    }

    private func miniToggle(_ title: String, _ value: Binding<Bool>) -> some View {
        Toggle(title, isOn: value).toggleStyle(.switch).labelsHidden().controlSize(.mini)
    }

    @ViewBuilder private func option(_ title: String, _ info: PanelInfo,
                                                        @ViewBuilder control: () -> some View) -> some View {
        HStack(spacing: 4) {
            Text(title).font(.callout).wraps()
            InfoButton(info: info, title: title, open: $openInfo)
            Spacer(minLength: 4)
            control()
        }
        .padding(.leading, 16)
        InfoText(info: info, open: openInfo)
    }

    private var lidDetail: String {
        if model.pausedOnBattery { return t("Paused until plugged in") }
        switch model.sleepDisabled {
        case true?: return t("Runs with the lid closed")
        case false?: return t("Sleeps when the lid closes")
        case nil: return t("Status unavailable")
        }
    }

    // MARK: Fan

    private var fanCard: some View {
        let mode = control.settings.fanMode
        return PanelCard {
            PanelRow(symbol: "fanblades.fill", active: mode != .automatic, title: t("Fan"), detail: fanDetail,
                     info: .fan, openInfo: $openInfo) {
                if let temperature = control.temperature {
                    Text("\(temperature.average)°C").font(.title3.weight(.medium)).monospacedDigit()
                }
            }
            InfoText(info: .fan, open: openInfo)
            HStack(spacing: 2) {
                modeButton(t("Auto"), .automatic)
                modeButton(t("Manual"), .manual)
                modeButton(t("Full"), .full)
            }
            .padding(2)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.07)))
            .disabled(!control.ready)
            if mode == .manual {
                PanelSlider(name: t("Fan speed"), text: t("{0} rpm", Int(rpm.wrappedValue)), value: rpm,
                            range: Double(control.fanRange.lowerBound)...Double(control.fanRange.upperBound)) {
                    guard let value = draftRPM else { return }
                    control.setFan(.manual, rpm: Int(value))
                    draftRPM = nil
                }
                .disabled(!control.ready)
            }
        }
    }

    private func modeButton(_ title: String, _ mode: FanMode) -> some View {
        let selected = control.settings.fanMode == mode
        return Button { control.selectFan(mode) } label: {
            Text(title)
                .font(.callout.weight(selected ? .semibold : .regular))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundStyle(selected && mode != .automatic ? Color.white : Color.primary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(!selected ? Color.clear : mode == .automatic ? Color.primary.opacity(0.16) : Color.orange))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(t("Fan") + ": " + title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var fanDetail: String {
        guard let speed = control.averageRPM else { return t("Fan unavailable") }
        if control.status?.overheatBoost == true { return t("Mac is too hot, at full speed") }
        return speed == 0 ? t("Not spinning") : t("Now {0} rpm", speed)
    }

    private var rpm: Binding<Double> {
        let range = control.fanRange
        return Binding(get: {
            min(max(draftRPM ?? Double(control.settings.fanRPM), Double(range.lowerBound)), Double(range.upperBound))
        }, set: { draftRPM = ($0 / 50).rounded() * 50 })
    }

    // MARK: Pil

    private var batteryCard: some View {
        PanelCard {
            PanelRow(symbol: Formatters.batterySymbol(model.battery), active: control.limitOn,
                     title: t("Battery"), detail: batteryDetail, info: .charge, openInfo: $openInfo) {
                Toggle(t("Charge limit"), isOn: Binding(get: { control.limitOn }, set: { control.setLimitOn($0) }))
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .disabled(!control.ready)
            }
            InfoText(info: .charge, open: openInfo)
            if control.limitOn {
                PanelSlider(name: t("Charge limit"), text: t("Limit {0}", Pct(Int(limit.wrappedValue))),
                            value: limit, range: ControlModel.sliderRange) {
                    guard let value = draftLimit else { return }
                    control.setLimit(Int(value))
                    draftLimit = nil
                }
                .disabled(!control.ready)
                if ChargeAdvice.needsWarning(Int(limit.wrappedValue)) {
                    Label(ChargeAdvice.warning, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                chargeButtons
            }
        }
    }

    private var batteryDetail: String {
        let state = control.panelCharge(model.battery)
        return model.battery.map { pct($0.percent) + " · " + state } ?? state
    }

    @ViewBuilder private var chargeButtons: some View {
        let limit = control.settings.chargeLimit
        let percent = model.battery?.percent ?? 0
        let plugged = model.battery?.onAC == true
        if control.settings.chargeAction != .none {
            wideButton(t("Stop")) { control.toggle(control.settings.chargeAction) }
        } else if plugged, limit < 100 {
            HStack(spacing: 6) {
                if percent > limit {
                    wideButton(t("Drain to {0}", Pct(limit))) { control.toggle(.discharge) }
                        .help(t("Runs on battery until it reaches the limit."))
                }
                if percent < 100 {
                    wideButton(t("Charge to 100%")) { control.toggle(.topUp) }
                        .help(t("Ignores the limit once."))
                }
            }
        }
    }

    private func wideButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(title).lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: .infinity) }
            .disabled(!control.ready)
    }

    private var limit: Binding<Double> {
        Binding(get: { draftLimit ?? Double(control.settings.chargeLimit) }, set: { draftLimit = $0.rounded() })
    }

    // MARK: Kurulum ve alt satır

    private var setupCard: some View {
        PanelCard {
            PanelRow(symbol: "fanblades.fill", active: false, title: t("Fan and charging"),
                     detail: control.helper == .missing ? t("Needs a one-time setup")
                         : control.helper == .outdated ? t("Helper needs an update") : t("Helper is not responding")) {
                Button(t("Open…"), action: showWindow)
            }
        }
    }

    private var footer: some View {
        HStack {
            Button(action: showWindow) { Label(t("Settings"), systemImage: "gearshape") }
                .keyboardShortcut(",")
            Spacer()
            Button(t("Quit"), action: quit)
                .keyboardShortcut("q")
        }
        .buttonStyle(.plain)
        .font(.callout)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 6)
        .padding(.top, 2)
    }
}

private extension View {
    /// Uzun dillerde yazı küçülmez ya da kesilmez, alt satıra iner.
    func wraps() -> some View { fixedSize(horizontal: false, vertical: true) }
}

/// "i" simgelerinin açıklamaları.
enum PanelInfo {
    case awake, screen, battery, lowBattery, fan, charge

    var text: String {
        switch self {
        case .awake:
            return t("Your Mac keeps running even when you close the lid.")
        case .screen:
            return t("Closing the lid only turns off the display, the system keeps running.")
        case .battery:
            return t("Keeps the system awake and running on battery too.")
        case .lowBattery:
            return t("At this level Stay awake turns off, and your Mac sleeps if the lid is closed. We recommend 25%.")
        case .fan:
            return t("If your Mac reaches 95°C, protection sets the fan to full speed. It returns to your setting once cool.")
        case .charge:
            return t("Charging stops at the limit and your Mac runs on the adapter. We recommend {0}, or 80% if you are often on the go.", Pct(ChargeAdvice.best))
        }
    }
}

private struct InfoButton: View {
    let info: PanelInfo
    let title: String
    @Binding var open: PanelInfo?

    var body: some View {
        Button { open = open == info ? nil : info } label: {
            Image(systemName: open == info ? "info.circle.fill" : "info.circle")
                .font(.system(size: 11))
                .foregroundStyle(open == info ? Color.orange : Color.secondary)
                .padding(3)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(t("What is {0}?", title))
    }
}

private struct InfoText: View {
    let info: PanelInfo
    let open: PanelInfo?

    var body: some View {
        if open == info {
            Text(info.text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct PanelCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) { content }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.06)))
    }
}

/// Yuvarlak simge, başlık, altında durum; sağda değer ya da anahtar. Turuncu simge: macOS'un normalinden farklı.
private struct PanelRow<Trailing: View>: View {
    let symbol: String
    let active: Bool
    let title: String
    let detail: String
    var info: PanelInfo?
    var openInfo: Binding<PanelInfo?> = .constant(nil)
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(active ? Color.white : Color.secondary)
                .frame(width: 30, height: 30)
                .background(Circle().fill(active ? Color.orange : Color.primary.opacity(0.1)))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(title).font(.body.weight(.semibold)).wraps()
                    if let info { InfoButton(info: info, title: title, open: openInfo) }
                }
                Text(detail).font(.caption).foregroundStyle(.secondary).wraps()
            }
            .layoutPriority(1)
            Spacer(minLength: 4)
            trailing.fixedSize().layoutPriority(2)
        }
    }
}

/// Değeri yanında yazan kaydırıcı. Sürüklerken yazı değişir, bırakınca ayar gönderilir.
private struct PanelSlider: View {
    let name: String
    let text: String
    let value: Binding<Double>
    let range: ClosedRange<Double>
    let commit: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Slider(value: value, in: range) { editing in if !editing { commit() } }
                .controlSize(.small)
                .accessibilityLabel(name)
                .accessibilityValue(text)
            Text(text).font(.callout).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                .frame(width: 70, alignment: .trailing)
        }
    }
}
