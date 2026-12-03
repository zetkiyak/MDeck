import SwiftUI

/// Pencerenin fan ve şarj sütunu.
struct ControlColumn: View {
    @ObservedObject var control: ControlModel
    @ObservedObject private var language = LanguageSettings.shared
    let battery: BatteryInfo?
    @State private var draftRPM: Double?
    @State private var draftLimit: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if control.helper != .ready { installCard }
            if control.helper == .ready, !control.rivals.isEmpty { rivalNote }
            fanCard
            chargeCard
            helperBox
            if let text = control.message ?? control.helperError {
                Text(text)
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var installCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(control.helper == .missing ? t("Fan and charging need setup")
                 : control.helper == .outdated ? t("Helper is out of date") : t("Helper is not responding"))
                .font(.headline)
            Text(t("macOS only lets an administrator change fan and charging settings. A small helper is installed once with your password, then you won't be asked again."))
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button(control.helper == .missing ? t("Install…") : t("Reinstall…")) { control.installHelper() }
                .buttonStyle(.borderedProminent)
                .disabled(control.busy)
        }
        .card(active: false)
    }

    private var rivalNote: some View {
        Label(t("{0} also running. Quit to avoid conflicts.", control.rivals.joined(separator: ", ")),
              systemImage: "exclamationmark.triangle.fill")
            .font(.callout)
            .foregroundStyle(.orange)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Fan

    private var fanCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            heading("fanblades.fill", t("Fan"), control.settings.fanMode != .automatic && control.ready) {
                if let temperature = control.temperature {
                    Text("\(temperature.average)°C").font(.title3.monospacedDigit().weight(.medium))
                }
            }
            Text(fanDetail).font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Picker(t("Fan mode"), selection: fanMode) {
                Text(t("Auto")).tag(FanMode.automatic)
                Text(t("Manual")).tag(FanMode.manual)
                Text(t("Full")).tag(FanMode.full)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            if control.settings.fanMode == .manual {
                HStack {
                    Slider(value: rpm, in: Double(control.fanRange.lowerBound)...Double(control.fanRange.upperBound)) { editing in
                        guard !editing, let value = draftRPM else { return }
                        control.setFan(.manual, rpm: Int(value))
                        draftRPM = nil
                    }
                    .accessibilityLabel(t("Fan speed"))
                    Text(t("{0} rpm", Int(rpm.wrappedValue))).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                        .frame(width: 84, alignment: .trailing)
                }
            }
        }
        .disabled(!control.ready)
        .card(active: control.ready && control.settings.fanMode != .automatic)
    }

    private var fanDetail: String {
        let speeds = control.fans.isEmpty ? t("Fan unavailable.")
            : t("Left and right: {0} rpm.", control.fans.map { "\($0.rpm)" }.joined(separator: " / "))
        guard control.ready else { return speeds }
        if control.status?.overheatBoost == true { return speeds + t(" Mac is too hot, full speed until it cools down.") }
        return speeds
    }

    private var fanMode: Binding<FanMode> {
        Binding(get: { control.settings.fanMode }, set: { control.selectFan($0) })
    }

    private var rpm: Binding<Double> {
        Binding(get: {
            let range = control.fanRange
            let value = draftRPM ?? Double(control.settings.fanRPM)
            return min(max(value, Double(range.lowerBound)), Double(range.upperBound))
        }, set: { draftRPM = $0 })
    }

    // MARK: Şarj

    private var chargeCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            heading("battery.75percent", t("Charge limit"), control.ready && control.limitOn) {
                if control.limitOn {
                    Text(pct(Int(limit.wrappedValue))).font(.title3.monospacedDigit().weight(.medium))
                }
                Toggle(t("Charge limit"), isOn: Binding(get: { control.limitOn }, set: { control.setLimitOn($0) }))
                    .toggleStyle(.switch)
                    .labelsHidden()
            }
            Text(control.chargeSummary(battery)).font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if control.limitOn {
                Slider(value: limit, in: ControlModel.sliderRange) { editing in
                    guard !editing, let value = draftLimit else { return }
                    control.setLimit(Int(value))
                    draftLimit = nil
                }
                .accessibilityLabel(t("Charge limit"))
                if ChargeAdvice.needsWarning(Int(limit.wrappedValue)) {
                    Label(ChargeAdvice.warning, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                // Yan yana sığmayan dillerde düğmeler alt alta iner.
                ViewThatFits(in: .horizontal) {
                    HStack { actions }
                    VStack(alignment: .leading) { actions }
                }
            }
        }
        .disabled(!control.ready)
        .card(active: control.ready && control.limitOn)
    }

    @ViewBuilder private var actions: some View {
        action(t("Drain to Limit"), .discharge, possible: (battery?.percent ?? 0) > control.settings.chargeLimit)
        action(t("Charge Once to Full"), .topUp,
               possible: (battery?.percent ?? 100) < 100)
    }

    private func action(_ title: String, _ action: ChargeAction, possible: Bool) -> some View {
        let running = control.settings.chargeAction == action
        return Button(running ? t("Stop") : title) { control.toggle(action) }
            .disabled(!running && !(possible && battery?.onAC == true))
            .help(action == .discharge ? t("Runs on battery while plugged in, until it reaches the limit.")
                  : t("Ignores the limit once and charges to 100%."))
    }

    private var limit: Binding<Double> {
        Binding(get: { draftLimit ?? Double(control.settings.chargeLimit) }, set: { draftLimit = $0.rounded() })
    }

    // MARK: Yardımcı

    private var helperBox: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(t("Show temperature and fan in menu bar"))
                    Spacer()
                    Toggle(t("Show in menu bar"), isOn: $control.showInMenuBar)
                        .toggleStyle(.switch).labelsHidden().controlSize(.small)
                }
                if control.helper != .missing {
                    Divider()
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(t("Helper installed"))
                            Text(t("Keeps the fan and limit even when MDeck is closed. Removing it returns both to macOS."))
                                .font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                        Button(t("Remove")) { control.removeHelper() }.disabled(control.busy)
                    }
                }
            }
            .padding(4)
        } label: {
            Label(t("Fan and charging"), systemImage: "slider.horizontal.3")
        }
    }

    private func heading<Trailing: View>(_ symbol: String, _ title: String, _ active: Bool,
                                         @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(active ? Color.orange : Color.secondary)
                .frame(width: 26)
            Text(title).font(.headline)
            Spacer()
            trailing()
        }
    }
}

private extension View {
    func card(active: Bool) -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(active ? Color.orange.opacity(0.14) : Color.secondary.opacity(0.08)))
    }
}
