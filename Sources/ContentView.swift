import SwiftUI

struct ContentView: View {
    @ObservedObject var model: PowerModel
    let control: ControlModel
    @ObservedObject private var language = LanguageSettings.shared
    @State private var confirmInstall = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            HStack(alignment: .top, spacing: 20) {
                VStack(alignment: .leading, spacing: 14) {
                    stateCard
                    batteryRow
                    settingsBox
                    passwordBox
                    footer
                }
                .frame(width: 360)
                ControlColumn(control: control, battery: model.battery)
                    .frame(width: 340)
            }
        }
        .padding(20)
        .localizedLayout()
        .alert(t("Set up password-free use?"), isPresented: $confirmInstall) {
            Button(t("Install")) { model.installPasswordless() }
            Button(t("Cancel"), role: .cancel) {}
        } message: {
            Text(t("A small permission file, /etc/sudoers.d/uyanik, is added to your Mac. MDeck can then switch this setting without a password, and turn it off when the battery is low. It only covers these two commands; you can delete it anytime with Remove."))
        }
    }

    private var isOn: Bool { model.sleepDisabled == true }

    private var header: some View {
        HStack(spacing: 12) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text("MDeck").font(.title2.weight(.semibold))
                Text(t("Lid, fan and charging"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var stateCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 14) {
                Image(systemName: stateSymbol)
                    .font(.system(size: 28, weight: .medium))
                    .foregroundStyle(isOn ? Color.orange : Color.secondary)
                    .frame(width: 36)
                VStack(alignment: .leading, spacing: 3) {
                    Text(stateTitle).font(.headline).fixedSize(horizontal: false, vertical: true)
                    Text(stateDetail)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                if model.busy {
                    ProgressView().controlSize(.small)
                }
                Toggle(t("Stay awake with lid closed"), isOn: awakeBinding)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .controlSize(.large)
                    .disabled(model.busy || model.sleepDisabled == nil)
            }
            Divider()
            HStack(alignment: .center, spacing: 14) {
                Image(systemName: "display")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(isOn && model.screenOffOnLidClose ? Color.orange : Color.secondary)
                    .frame(width: 36)
                VStack(alignment: .leading, spacing: 3) {
                    Text(t("Turn off display")).font(.headline).fixedSize(horizontal: false, vertical: true)
                    Text(screenDetail)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Toggle(t("Turn off display when lid closes"), isOn: $model.screenOffOnLidClose)
                    .toggleStyle(.switch)
                    .labelsHidden()
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(isOn ? Color.orange.opacity(0.14) : Color.secondary.opacity(0.08))
        )
    }

    private var awakeBinding: Binding<Bool> {
        Binding(get: { model.awakeWanted }, set: { model.setAwake($0) })
    }

    private var stateSymbol: String {
        switch model.sleepDisabled {
        case true?: return "sun.max.fill"
        case false?: return "moon.zzz.fill"
        case nil: return "questionmark.circle"
        }
    }

    private var stateTitle: String {
        if model.pausedOnBattery { return t("Paused on battery") }
        switch model.sleepDisabled {
        case true?: return t("Awake with lid closed")
        case false?: return t("Sleeps when lid closes")
        case nil: return t("Status unavailable")
        }
    }

    private var stateDetail: String {
        if model.pausedOnBattery { return t("Resumes when you plug in.") }
        switch model.sleepDisabled {
        case true?: return t("Your Mac keeps running even with the lid closed.")
        case false?: return t("Normal macOS behavior. Turn on to keep running with the lid closed.")
        case nil: return t("Could not read pmset output.")
        }
    }

    private var screenDetail: String {
        var text = t("The display turns off when the lid closes, your Mac keeps running.")
        if let date = model.lastScreenOff {
            text += t(" Last turned off: {0}.", date.formatted(date: .omitted, time: .shortened))
        }
        return text
    }

    private var batteryRow: some View {
        HStack(spacing: 14) {
            Image(systemName: Formatters.batterySymbol(model.battery))
                .foregroundStyle(.secondary)
                .frame(width: 36)
            Text(model.battery.map(Formatters.battery) ?? t("No battery information"))
            Spacer()
        }
        .padding(.horizontal, 14)
    }

    private var settingsBox: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t("Open at login"))
                        Text(loginDetail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Toggle(t("Open at login"), isOn: loginBinding)
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .controlSize(.small)
                }
                Picker(t("Language"), selection: $language.choice) {
                    Text(t("System")).tag(AppLanguage?.none)
                    ForEach(AppLanguage.allCases, id: \.self) { Text(verbatim: $0.name).tag(AppLanguage?.some($0)) }
                }
                .pickerStyle(.menu)
                if model.launchNeedsApproval {
                    Button(t("Open Login Items…")) { model.openLoginItemsSettings() }
                        .controlSize(.small)
                }
                Divider()
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t("Stay awake on battery"))
                        Text(t("If off, staying awake pauses when unplugged and resumes when plugged in."))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Toggle(t("Stay awake on battery"), isOn: $model.awakeOnBattery)
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .controlSize(.small)
                        .disabled(!model.passwordless)
                }
                Divider()
                Picker(t("Sleep on low battery"), selection: $model.autoOffPercent) {
                    ForEach(PowerModel.autoOffChoices, id: \.self) { Text(PowerModel.autoOffTitle($0)).tag($0) }
                }
                .pickerStyle(.menu)
                .disabled(!model.passwordless)
                Text(model.passwordless
                     ? t("At this level Stay awake turns off, and your Mac sleeps if the lid is closed.")
                     : t("This needs password-free use, since you can't enter a password with the lid closed."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(t("Fine for short trips in a bag. Don't leave it in a closed bag for long, it can overheat."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(4)
        } label: {
            Label(t("Settings"), systemImage: "gearshape")
        }
    }

    private var loginBinding: Binding<Bool> {
        Binding(get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) })
    }

    private var loginDetail: String {
        if model.launchNeedsApproval { return t("Waiting for approval: System Settings > General > Login Items.") }
        return model.launchAtLogin
            ? t("Starts quietly in the menu bar when you log in.")
            : t("Off. You open MDeck yourself.")
    }

    private var passwordBox: some View {
        GroupBox {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(model.passwordless ? t("Password-free use is set up") : t("Asks for a password on every change"))
                    Text(model.passwordless
                         ? t("Only covers the two commands that switch this setting.")
                         : t("Set it up once to stop the password prompts."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button(model.passwordless ? t("Remove") : t("Set Up…")) {
                    if model.passwordless {
                        model.removePasswordless()
                    } else {
                        confirmInstall = true
                    }
                }
                .disabled(model.busy)
            }
            .padding(4)
        } label: {
            Label(t("Password for the lid setting"), systemImage: "key.fill")
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let message = model.message {
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Label(t("You can also use the M icon in the menu bar. Bright arc: on."),
                  systemImage: "menubar.arrow.up.rectangle")
                .fixedSize(horizontal: false, vertical: true)
            Label(t("For the widget, right-click the desktop, choose Edit Widgets and search for MDeck."),
                  systemImage: "square.grid.2x2")
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }
}
